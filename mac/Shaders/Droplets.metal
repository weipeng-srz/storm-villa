// Architectural glazing. Positions on a pane are measured in millimetres
// in its rest pose, including on the two pairs of sliding doors.
inline float paneExposure(float3 w, bool side, constant Frame &f) {
    bool gymEnd=!side && w.z>24.f;
    bool lounge=!side && !gymEnd && w.z>0.f;
    bool upper=w.y>4.3f;
    float soffit=lounge?7.19f:(upper?7.45f:3.97f);
    float overhang=side?(w.z>18.58f?.29f:.785f):(gymEnd?.145f:(lounge?1.42f:(upper?1.76f:1.29f)));
    // Use the physical outward face, independent of viewer-facing normals.
    // Fine spray reaches below an eave before large incident beads do.
    float2 inward=side?float2(1,0):float2(0,lounge?1.f:-1.f);
    float incidence=saturate(dot(inward,f.weather.xy));
    float wind=f.climate.y;
    float gap=max(0.f,soffit-w.y);
    float fine=smoothstep(.05f,1.17f,gap*(.132f+wind*(.18f+.423f*incidence))/overhang);
    float direct=smoothstep(.32f,1.05f,gap*(.325f*incidence*wind)/overhang);
    return (.046f+fine*(.25f+.41f*incidence)+.47f*direct)*(.43f+.57f*wind);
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
    float progress=mix(smoothstep(.13f,.77f,age),
        stop*smoothstep(.14f,.36f,age)+(1.f-stop)*smoothstep(.42f,.76f,age),.78f);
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
// Only the water front travels. The meanders remain on the glass when
// the camera moves or a sliding door is opened.
inline float3 paneDrain(float2 p,float feed,float crosswind,float t,float pixel,thread float &swept) {
    float column=floor(p.x/184.f);
    float2 seed=hash22(float2(column,-181.21f));
    float flow=smoothstep(.19f+.72f*seed.y,.49f+.72f*seed.y,feed);
    float x=p.x-184.f*column-25.f-134.f*seed.x;
    if(flow<.003f || abs(x)>24.f)return 0.f;
    float2 grain=float2(p.y*.0061f,column*13.9f);
    float rough=noise2(grain*4.13f);
    x-=13.f*(noise2(grain)-.5f)+3.2f*(rough-.5f)+crosswind*2.7f;
    float pitch=327.f+301.f*seed.y;
    float progress=fract(p.y/pitch+t*(.17f+.32f*seed.x)+seed.y);
    float head=(progress-.5f)*pitch;
    // A thicker, convex head leaves a narrowing transparent film. At
    // the wrap point both ends of the trail have the same thickness.
    float trail=smoothstep(-4.f,9.f,head)*(1.f-smoothstep(.08f,.49f,head/pitch));
    float width=(.63f+.71f*rough)*(.66f+.61f*trail);
    float u=x*rsqrt(width*width+.32f*pixel*pixel);
    float line=(1.f-smoothstep(.31f,1.61f,abs(u)))*width/(width+.64f*pixel);
    line*=.17f+.25f*trail+.14f*rough;
    float3 crest=paneBead(float2(x,head),2.37f+.64f*seed.x,1.74f,.01f*crosswind,pixel);
    swept=max(swept,flow*(.33f+.67f*trail)*(1.f-smoothstep(1.f,4.6f,abs(x))));
    return flow*(crest+float3(.58f*u,.045f*(rough-.5f),1.f)*line);
}

inline float3 paneFilm(float2 uv,float3 world,bool side,float pixel,constant Frame &f) {
    float rain=f.climate.x,wetness=f.weather.z;
    if(max(rain,wetness)<=0.f || pixel>=12.f)return 0.f;
    float exposure=paneExposure(world,side,f);
    // Offset parallel banks so two panes passing each other never share
    // a pattern. The sign of the viewer-facing normal is immaterial.
    uv+=side?float2(5.715f,9.11f):(world.z>0.f?float2(0):float2(8.37f,-4.15f));
    float2 p=uv*1000.f;
    float swept=0.f;
    float crosswind=(side?f.weather.y:f.weather.x)*f.climate.y;
    float3 flow=0.f;
    float supply=exposure*(.78f*rain+.22f*wetness);
    if(supply>.004f){
        flow=paneRun(p,supply,crosswind,f.eye.w,pixel,swept)*smoothstep(.004f,.11f,supply);
        if(supply>.19f && pixel<7.7f)
            flow+=paneDrain(p,supply,crosswind,f.eye.w,pixel,swept)*(1.f-smoothstep(4.f,7.7f,pixel));
    }
    float3 still=0.f;
    if(pixel<7.7f){
        float patches=.67f*noise2(uv*float2(3.2f,2.1f))+.33f*noise2(uv*11.9f);
        float wet=exposure*(.62f*rain+.38f*wetness)*(.056f+.85f*smoothstep(.22f,.79f,patches));
        still=.85f*paneSites(p,15.4f,wet,f.eye.w,pixel);
        if(pixel<2.89f)still+=.62f*paneSites(p+float2(973.f,-253.f),5.78f,.77f*wet,f.eye.w,pixel);
    }
    float3 cap=flow+still*(1.f-swept);
    cap/=max(1.f,cap.z);
    return cap*(smoothstep(0.f,.09f,max(rain,wetness))*(1.f-smoothstep(7.f,12.f,pixel)));
}

inline float3 paneRain(VertexOut i,float3 N,constant Frame &f) {
    float2 uv=faceUV(N,i.local);
    float pixel=max(.015f,1000.f*max(length(dfdx(uv)),length(dfdy(uv))));
    return paneFilm(uv,i.w,abs(N.x)>.58f,pixel,f);
}
