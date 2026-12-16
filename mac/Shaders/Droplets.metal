// Architectural glazing. Positions on a pane are measured in millimetres
// in its rest pose, including on the two pairs of sliding doors.
//
// Eave geometry for each glazing family (architecture.js and Gym.js):
//   sea-facing court, z = -11.352: lower 3.97 m / 1.29 m, upper 7.45 m / 1.76 m
//   wing bays, x = 15.665, z <= 18.58: 3.97 m / 7.45 m soffit, 0.785 m eave
//   gym west, x = 15.665, z > 18.58: 7.45 m soffit. Its board projects
//     0.73-0.76 m; the 0.785 m value is the eave edge at x = 14.88 that
//     Rain.metal and hydroAtlas.js already use, so drops, shelter and the
//     paneLoad integral in Sound.swift agree on the same overhang.
//   gym south, z = 26.02: 7.45 m soffit, 0.145 m eave (upper deck only)
//   lounge doors, z = 18.6: 7.19 m soffit, 1.42 m eave
inline float paneExposure(float3 w, bool side, constant Frame &f) {
    float soffit, overhang, inwardX, inwardZ;
    if (side) {
        // Every x-normal pane sits under the same 0.785 m east eave: the
        // garden bays and the gym's west window share one projecting board.
        soffit = w.y > 4.3f ? 7.45f : 3.97f;
        overhang = .785f;
        inwardX = 1.f; inwardZ = 0.f;
    } else if (w.z > 24.f) {
        // Gym south end. Its glass exists only on the upper deck, so the
        // lower 3.97 m soffit branch can never apply here.
        soffit = 7.45f; overhang = .145f;
        inwardX = 0.f; inwardZ = -1.f;
    } else if (w.z > 0.f) {
        // Sea-facing lounge doors under the 7.19 m cedar soffit.
        soffit = 7.19f; overhang = 1.42f;
        inwardX = 0.f; inwardZ = 1.f;
    } else {
        // Sea-facing court: two storeys of glazing under separate eaves.
        bool upper = w.y > 4.3f;
        soffit = upper ? 7.45f : 3.97f;
        overhang = upper ? 1.76f : 1.29f;
        inwardX = 0.f; inwardZ = -1.f;
    }
    // Rain reaches the outward face when the wind blows along the room's
    // inward normal. That side is fixed by the room, not by the viewer-facing
    // normal, so previewing or reflecting the pane never flips its exposure.
    float incidence = saturate(inwardX * f.weather.x + inwardZ * f.weather.y);
    float wind = f.climate.y;
    float gap = max(0.f, soffit - w.y);
    // Fine spray reaches below the eave before large direct drops do.
    float fine = smoothstep(.05f, 1.17f, gap * (.132f + wind * (.18f + .423f * incidence)) / overhang);
    float direct = smoothstep(.32f, 1.05f, gap * (.325f * incidence * wind) / overhang);
    return (.046f + fine * (.25f + .41f * incidence) + .47f * direct) * (.43f + .57f * wind);
}

// Integrate a soft cap across a pixel. Unresolved menisci lose slope
// faster than coverage, so a subpixel bead cannot refract a whole lamp.
inline float3 paneBead(float2 q, float radius, float stretch, float skew, float pixel) {
    float blur=.56f*pixel;
    float resolved=radius*rsqrt(radius*radius+blur*blur);
    // Keep the support inside the four-cell neighbourhood when minified.
    float r=radius/max(.79f,resolved);
    q.y/=stretch;
    q.x-=q.y*skew;
    q/=r;
    // The advancing contact line is fuller at the bottom. A small
    // pinned bead stays rounder than the head of a flowing rivulet.
    q.x*=1.f+(.095f+.19f*(stretch-1.f))*q.y;
    float edge=min(.82f,.065f+blur/r);
    float cap=(1.f-smoothstep(1.f-edge,1.f+edge,length(q)))*resolved*resolved;
    cap*=smoothstep(.19f,.6f,radius/pixel);
    float2 slope=float2(q.x,q.y/stretch)*(.37f+.36f*dot(q,q));
    return float3(slope*resolved,1.f)*cap;
}

// Old water channels. Earlier runs leave tracks that stay in the pane's rest
// coordinates: the warp and lane are pure functions of position, so moving
// the camera or sliding a door never re-seeds them. Only some lanes ever
// carried enough water to form, and they only survive where the eave lets
// rain reach the glass, so shelter and orientation still shape the pattern.
struct PaneChannel {
    float weight;    // 0..1 guide strength at this point
    float across;    // signed lateral offset from the lane centre, in half-widths
    float halfWidth; // lane half-width in millimetres
    float lane;      // lane index (integer), used as a phase seed
};

inline PaneChannel paneChannel(float2 p, float exposure) {
    // Two warps keep the spacing irregular enough that the lanes never read
    // as a ruled grid when the pane is minified.
    float warp = 58.f * (noise2(float2(p.y * .0017f, 17.3f)) - .5f)
               + 19.f * (noise2(float2(p.y * .0081f, 4.7f)) - .5f);
    float x = p.x + warp;
    float lane = floor(x / 173.f);
    float2 h = hash22(float2(lane, 91.7f));
    float centre = (lane + .5f) * 173.f + (h.x - .5f) * 76.f;
    float halfWidth = 30.f + 24.f * h.y;
    float across = (x - centre) / halfWidth;
    float formed = smoothstep(.22f, .60f, h.y);
    float reach = smoothstep(.07f, .42f, exposure);
    PaneChannel c;
    c.weight = formed * reach * exp(-across * across * 1.55f);
    c.across = across;
    c.halfWidth = halfWidth;
    c.lane = lane;
    return c;
}

// Test all four cells that can contribute. A nucleus may be anywhere in
// its cell, even next to another across a boundary. No bands of clear
// glass separate neighbouring rows, and only a fraction of sites wet.
inline float3 paneSites(float2 p, float pitch, float wet, float t, float pixel) {
    float2 uv=p/pitch;
    float2 cell=floor(uv-.5f);
    float3 drops=0.f;
    for(int j=0;j<4;j++){
        float2 id=cell+float2(j&1,j>>1);
        float2 q=(uv-id-hash22(id))*pitch;
        float2 seed=hash22(id+float2(43.71f,9.351f));
        float amount=smoothstep(seed.x,seed.x+.073f,wet);
        if(amount<=0.f || dot(q,q)>.25f*pitch*pitch)continue;
        float2 birth=hash22(id+float2(31.704f,82.95f));
        float age=fract(birth.x+t*(.027f+.037f*birth.y));
        float pin=smoothstep(0.f,.014f,age)*(1.f-smoothstep(.929f,1.f,age));
        float mass=seed.y*seed.y;
        float radius=pitch*(.031f+.118f*mass)*(.77f+.23f*smoothstep(.01f,.6f,age));
        float stretch=.95f+.15f*birth.x+.24f*mass;
        drops+=paneBead(q,radius,stretch,.23f*(birth.y-.5f),pixel)*(pin*amount);
    }
    return drops*(1.f-smoothstep(.32f,.5f,pixel/pitch));
}

// A rare depinned bead collects a smaller one on a fixed, irregular path.
// Leave a narrow broken film and a temporarily depleted strip behind it.
inline float3 paneRun(float2 p, float load, float crosswind, float t, float pixel, thread float &swept) {
    float col=floor(p.x/113.f);
    float2 offset=hash22(float2(col,217.83f));
    float period=704.f+486.f*offset.x;
    float row=p.y/period+offset.y;
    float2 id=float2(col,floor(row));
    float2 cycle=hash22(id+42.612f);
    float clock=cycle.x+t*(.054f+.077f*cycle.y);
    float2 key=id+floor(clock)*float2(13.171f,97.83f);
    float2 site=hash22(key);
    float age=fract(clock);
    float feed=smoothstep(site.y-.062f,site.y+.062f,.88f*load);
    feed*=smoothstep(0.f,.085f,age)*(1.f-smoothstep(.82f,1.f,age));
    float x=p.x-(col*113.f+22.f+69.f*site.x);
    if(feed<=0.f || abs(x)>21.f)return 0.f;
    float2 shape=hash22(key+91.41f);
    float start=.63f+.26f*shape.x;
    float span=start-.10f-.29f*shape.y;
    float stop=.19f+.39f*cycle.x;
    // Gather first, slide only after the two beads have coalesced. The head
    // creeps from the row start to the pinned bead (age .10-.38), meets it,
    // then travels down the glass (age .42-.78). The old single smoothstep
    // let the head drift before contact.
    float progress=stop*smoothstep(.10f,.38f,age)
                 +(1.f-stop)*smoothstep(.42f,.78f,age);
    float y=(fract(row)-start)*period;
    float lead=y+span*progress*period;
    float meet=span*period*(stop+.026f);
    if((lead< -22.f && abs(y+meet)>12.f) || y>22.f)return 0.f;
    float2 bends=float2(y*.013f,col+site.x*145.12f);
    // Gravity wins over the wind once a head grows. Bends and a smaller
    // pinned droplet stay in pane space, even on the moving doors.
    float drift=clamp(-y*.008f*crosswind,-9.f,9.f);
    x-=drift+7.3f*(noise2(bends)-.5f)+1.8f*(noise2(bends*3.74f)-.5f);
    float merge=smoothstep(-4.f,3.f,span*period*progress-meet);
    // A moving head narrows when it starts to run, then rounds out as
    // the second bead joins it. The footprint changes continuously.
    float moving=progress*(1.f-progress);
    float radius=1.94f+.88f*shape.x+.67f*merge;
    float3 head=paneBead(float2(x,lead),radius,1.26f+1.29f*moving,.027f*crosswind,pixel);
    head+=paneBead(float2(x+1.74f,y+meet),1.65f,1.11f,.05f,pixel)*(1.f-merge);
    float behind=smoothstep(-1.f,3.f,lead)*(1.f-smoothstep(-4.f,0.f,y));
    float drain=behind*(1.f-smoothstep(.64f,.96f,age));
    swept=drain*feed*(1.f-smoothstep(.7f,4.3f,abs(x)));
    float grain=noise2(bends*7.47f);
    float width=(.49f+1.08f*grain)*(1.f-.51f*smoothstep(5.f,219.f,lead));
    float aa=.54f*pixel;
    float across=x/sqrt(width*width+aa*aa);
    float line=(1.f-smoothstep(.21f,1.55f,abs(across)))*width/(width+aa);
    float detail=1.f-smoothstep(.8f,2.4f,pixel);
    float volume=.26f+.46f*grain+detail*(.06f+.13f*shape.x);
    line*=drain*volume*(1.f-smoothstep(88.f,412.f,lead));
    return feed*(head+float3((.46f+.39f*detail)*across,.07f*(grain-.5f),1.f)*line);
}

// Repeated trickles coalesce along a few persistent paths to the sill.
// Only the water front travels. The meanders are the old channels fixed in
// pane space; they remain when the camera moves or a sliding door is opened.
inline float3 paneDrain(float2 p,float feed,float crosswind,float t,float pixel,
                        PaneChannel ch,thread float &swept) {
    if(ch.weight<.05f)return 0.f;
    float flow=smoothstep(.21f,.52f,feed)*smoothstep(.28f,.66f,ch.weight);
    if(flow<.003f)return 0.f;
    float laneSeed=hash21(float2(ch.lane,37.4f));
    // Lateral offset from the old channel in millimetres, with the pane's
    // own grain wobble so the tread edge is not a perfect line.
    float x=ch.across*ch.halfWidth;
    float2 grain=float2(p.y*.0061f,ch.lane*13.9f);
    float rough=noise2(grain*4.13f);
    x-=13.f*(noise2(grain)-.5f)+3.2f*(rough-.5f)+crosswind*2.7f;
    if(abs(x)>24.f)return 0.f;
    float pitch=327.f+301.f*laneSeed;
    float progress=fract(p.y/pitch+t*(.17f+.32f*laneSeed)+laneSeed);
    float head=(progress-.5f)*pitch;
    // A thicker, convex head leaves a narrowing transparent film. At
    // the wrap point both ends of the trail have the same thickness.
    float trail=smoothstep(-4.f,9.f,head)*(1.f-smoothstep(.08f,.49f,head/pitch));
    float width=(.63f+.71f*rough)*(.66f+.61f*trail);
    float u=x*rsqrt(width*width+.32f*pixel*pixel);
    float line=(1.f-smoothstep(.31f,1.61f,abs(u)))*width/(width+.64f*pixel);
    line*=.17f+.25f*trail+.14f*rough;
    float3 crest=paneBead(float2(x,head),2.37f+.64f*laneSeed,1.74f,.01f*crosswind,pixel);
    // The passing head flushes the film and the beads on the lane.
    swept=max(swept,flow*(.33f+.67f*trail)*(1.f-smoothstep(1.f,4.6f,abs(x))));
    return flow*(crest+float3(.58f*u,.045f*(rough-.5f),1.f)*line);
}

// Unresolved wet film for panes beyond a few metres. Beads and trickles that
// fall below a pixel become a soft retained sheet plus broken old-channel
// streaks instead of vanishing; the same exposure, supply and sweep drive
// them, and octaves are dropped with the pixel footprint so the far pane
// neither shimmers nor resolves into a periodic bead grid.
inline float3 paneFar(float2 p,float supply,float t,float pixel,PaneChannel ch,float swept){
    float strength=smoothstep(.03f,.58f,supply);
    if(strength<=0.f)return 0.f;
    float small=1.f-smoothstep(10.f,26.f,pixel);
    // Broken old channel: the lane is fixed, the breaks drift slowly down.
    float along=p.y*.0044f+ch.lane*7.31f+t*.011f;
    float breaks=.58f*noise2(float2(along,ch.lane*3.17f+2.1f))
                +.42f*noise2(float2(along*2.63f+5.7f,ch.lane*5.11f+1.9f));
    breaks=mix(.5f,breaks,small);
    float channel=ch.weight*smoothstep(.24f,.68f,breaks);
    // Retained sheet between the lanes, drifting slowly down the pane.
    float2 q=p*float2(.0029f,.0023f)+float2(t*.0041f,-t*.0059f);
    float base=noise2(q+float2(4.3f,17.1f));
    float sheet=.62f*base+.38f*noise2(q*2.31f+float2(9.7f,2.2f));
    sheet=mix(.5f,sheet,small);
    float patch=smoothstep(.34f,.72f,sheet);
    // Bead clusters about a pixel across at mid distance; below that they
    // melt into the sheet.
    float2 cq=p*float2(.0155f,.0125f)+float2(2.7f+t*.0041f,6.9f);
    float cluster=smoothstep(.55f,.86f,noise2(cq))*small;
    // Slopes: a ridge across each old channel, a soft lens from the sheet
    // gradient and the slow gravity sag of the film.
    float2 dq=float2(.14f,0.f);
    float gx=noise2(q+dq+float2(4.3f,17.1f))-base;
    float gy=noise2(q+float2(0.f,.14f)+float2(4.3f,17.1f))-base;
    // A film that is only a few millimetres thick still bends the view: keep
    // the lateral ridge and the sheet lens strong enough to read through the
    // pane's reflection and refraction at 8-20 m.
    float ridge=-ch.across*ch.weight*(1.00f+.65f*breaks);
    float2 slope=float2(gx,gy)*(1.25f+.85f*patch);
    slope.x+=ridge;
    slope.y+=(breaks-.5f)*.42f+(.12f-.20f*patch);
    float coverage=strength*(.06f*patch+.28f*channel+.14f*cluster);
    // A cleared strip narrower than a pixel averages into the film; fade
    // its influence with the footprint so it cannot alias into a dotted line.
    coverage*=1.f-.85f*swept*saturate(7.f/pixel);
    return float3(slope*coverage,coverage);
}

inline float3 paneFilm(float2 uv,float3 world,bool side,float pixel,constant Frame &f) {
    float rain=f.climate.x,wetness=f.weather.z;
    if(max(rain,wetness)<=0.f)return 0.f;
    float exposure=paneExposure(world,side,f);
    // Offset parallel banks so two panes passing each other never share
    // a pattern. The sign of the viewer-facing normal is immaterial.
    uv+=side?float2(5.715f,9.11f):(world.z>0.f?float2(0):float2(8.37f,-4.15f));
    float2 p=uv*1000.f;
    float swept=0.f;
    float crosswind=(side?f.weather.y:f.weather.x)*f.climate.y;
    // Old channels are fixed in pane space; they guide beads, trickles and
    // the unresolved film, and are flushed clear by a passing head.
    PaneChannel ch=paneChannel(p,exposure);
    float3 flow=0.f;
    float supply=exposure*(.78f*rain+.22f*wetness);
    if(supply>.004f){
        // Moving heads and their trails resolve further than single beads.
        float flowDetail=1.f-smoothstep(10.f,18.f,pixel);
        if(flowDetail>0.f){
            flow=paneRun(p,supply,crosswind,f.eye.w,pixel,swept)*smoothstep(.004f,.11f,supply)*flowDetail;
            flow+=paneDrain(p,supply,crosswind,f.eye.w,pixel,ch,swept)*flowDetail;
        }
    }
    float3 still=0.f;
    if(pixel<9.2f){
        float patches=.67f*noise2(uv*float2(3.2f,2.1f))+.33f*noise2(uv*11.9f);
        // Channels gather beads; dry patches stay blank even on a wet pane.
        float gather=smoothstep(.16f,.74f,patches*(.78f+.42f*ch.weight)+.20f*ch.weight);
        float wet=exposure*(.62f*rain+.38f*wetness)*(.05f+.88f*gather);
        still=.85f*paneSites(p,15.4f,wet,f.eye.w,pixel);
        if(pixel<2.89f)still+=.62f*paneSites(p+float2(973.f,-253.f),5.78f,.77f*wet,f.eye.w,pixel);
        still*=1.f-smoothstep(7.2f,9.2f,pixel);
    }
    float3 cap=flow+still*(1.f-swept);
    // Once beads fall below a pixel, hand their film to the far field.
    // It resolves old channels and retained water out to ~45 m at 1080p
    // (pixel 45 mm) before the pane itself becomes too small to matter.
    float far=smoothstep(4.6f,9.8f,pixel)*(1.f-smoothstep(46.f,82.f,pixel));
    if(far>0.f)cap+=paneFar(p,supply,f.eye.w,pixel,ch,swept)*far;
    cap/=max(1.f,cap.z);
    return cap*(smoothstep(0.f,.09f,max(rain,wetness))*(1.f-smoothstep(56.f,88.f,pixel)));
}

inline float3 paneRain(VertexOut i,float3 N,constant Frame &f) {
    float2 uv=faceUV(N,i.local);
    float pixel=max(.015f,1000.f*max(length(dfdx(uv)),length(dfdy(uv))));
    return paneFilm(uv,i.w,abs(N.x)>.58f,pixel,f);
}
