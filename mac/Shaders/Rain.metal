// Rain contacts share a clock with the last stretch of each falling drop,
// the impact cavity, rim, returning jet and the two propagating wave packets.
// Dimensions are metres and seconds. No event depends on the frame number.
inline float rainRand(uint h) {
    h=(h^(h>>16))*0x7feb352du;
    h=(h^(h>>15))*0x846ca68bu;
    return float((h^(h>>16))>>8)*(1.f/16777216.f);
}
inline float2 rainAxis(float a){return float2(cos(a),sin(a));}
struct RainEvent { float age,energy,variation,size; uint key; };
inline RainEvent rainEvent(float phase,float size,float ahead,constant Frame &f) {
    float hz=1.02f+.39f*phase+.24f*size;
    float clock=f.eye.w*hz+phase,age=fract(clock)/hz;
    uint key=as_type<uint>(phase)*178391u+as_type<uint>(int(floor(clock)));
    // Each site is born `.108*rand` seconds after its clock boundary. The
    // delay belongs to the event, so age is always measured from that birth.
    // `ahead` selects the current event (0) or the following one (1) and
    // removes one whole period; both directions then subtract the fractional
    // delay, so the incident streak, impact crown, cavity and ring share one
    // birth instant. Age is negative until the event has started; callers
    // cull negative ages exactly like ages past their visible window.
    float delay=.108f*rainRand(key^678491u);
    if(ahead>.5f && age>=delay){key+=1u;age-=1.f/hz;delay=.108f*rainRand(key^678491u);}
    age-=delay;
    // The site controls the clock, the individual drop controls the mass.
    // An independent acceptance sample prevents light showers from always
    // picking the smallest, weakest rings. Keep phase and age continuous.
    float variation=rainRand(key^5618931u);
    float mass=rainRand(key^0x7e8d5u);
    float storm=smoothstep(.38f,1.49f,f.climate.x);
    float diameter=saturate(.37f*size+.64f*mass+.152f*storm-.033f);
    float rate=(.329f+.222f*diameter)*f.climate.x;
    float gate=1.f-smoothstep(rate,rate+.073f,rainRand(key^0x2214cu));
    float impact=.61f+.47f*diameter+.31f*rainRand(key^0x419f3u);
    return {age,gate*impact*smoothstep(0.f,.092f,f.climate.x),variation,diameter,key};
}
inline float2 rainWander(uint key,float spread) {
    return rainAxis(tau*rainRand(key^0x1ad6bu))*(spread*sqrt(rainRand(key^0xb98adu)));
}
inline float rainDuration(float size,float r){return .066f+.025f*size+.009f*r;}
inline float3 rainRebound(float size,float r) {
    return float3(.69f*rainDuration(size,r),.006f+.007f*size,.59f+.41f*size+.15f*r);
}
inline float2 rainJetOffset(float t,float phase,float r,float2 wind) {
    return t*(.041f*rainAxis(tau*(phase+r))+.489f*wind*t);
}
// Interior volumes are dry regardless of camera position and door state.
// Keep water shed by gutters separate from incident rain under a roof.
inline bool rainInside(float3 p) {
    if(p.y>7.93f || p.x<.05f || p.x>23.8f || p.z< -20.5f)return false;
    return (p.x>=.16f && p.z<=-10.06f) ||
           (p.x>=14.88f && p.z<=26.02f) ||
           (p.y<7.62f && p.x<=12.67f && p.z>=17.18f && p.z<=26.7f);
}
// Trace back to the overhangs. The upper court projects farther than
// the lower one. Its rain shadow moves toward the glazing in a gust.
inline bool rainSheltered(float3 p,constant Frame &f) {
    if(rainInside(p))return true;
    if(p.y>7.84f || p.x< -3.6f || p.x>27.4f || p.z< -24.f || p.z>30.f)return false;
    float2 back=-.272f*f.climate.y*f.weather.xy;
    float2 high=p.xz+back*(7.84f-p.y);
    if(high.x>=4.06f && high.x<=16.25f && high.y>=-20.5f && high.y<=-9.59f)return true;
    if(high.x>=14.88f && high.x<=23.8f && high.y>=-20.5f && high.y<=26.24f)return true;
    float2 porch=p.xz+back*(7.55f-p.y);
    return p.y<7.55f && porch.x>=.053f && porch.x<=12.67f && porch.y>=17.18f && porch.y<=26.08f;
}
// A broad moving band affects all exposed sites. Sample it in the same
// world space on either side of a door, independent of depth and view.
inline float rainBand(float3 p,constant Frame &f) {
    float2 axis=f.weather.xy;
    float2 q=p.xz-.66f*f.door.zw;
    float layer=noise2(float2(dot(q,axis)*.146f,dot(q,float2(-axis.y,axis.x))*.066f));
    float gust=weatherGust(f.eye.w,p,f.weather.xy);
    return (.60f+.76f*smoothstep(.13f,.84f,layer))*(.81f+.33f*gust+.12f*f.weather.w);
}
inline float2 rainCorner(uint id) {
    return float2((id&1u)?1.f:-1.f,(id&2u)?1.f:-1.f);
}

struct RainRing {
    float4 clip [[position]];
    float2 offset;
    float4 state [[flat]];
    float4 returnWave [[flat]];
};
vertex RainRing rainRingVertex(uint id [[vertex_id]], uint n [[instance_id]],
                             constant Frame &f [[buffer(0)]],device const float *seeds [[buffer(1)]]) {
    device const float *s=seeds+5*n;
    float phase=s[2],size=s[3];
    RainEvent ev=rainEvent(phase,size,0.f,f);
    float t=ev.age;
    if(ev.energy<.001f || t<0.f || t>=.498f)return {float4(2,2,2,1),float2(0),float4(0),float4(0)};
    size=ev.size;
    float radius=.003f+(.196f+.079f*ev.variation+.084f*size)*t;
    float3 launch=rainRebound(size,ev.variation);
    float flight=(launch.z+sqrt(launch.z*launch.z+19.62f*launch.y))/9.81f;
    float delay=t-launch.x-flight;
    float2 hit=rainJetOffset(flight,phase,ev.variation,f.climate.y*f.weather.xy);
    float extent=max(radius+.032f,length(hit)+max(delay,0.f)*.258f+.023f);
    float2 offset=rainCorner(id)*extent;
    float2 uv=float2(s[0],s[1])+(offset+rainWander(ev.key,s[4]))/9.f;
    return {float4(uv*float2(2,-2)+float2(-1,1),0,1),offset,
            float4(t,radius,ev.energy*(.17f+.83f*size*size),ev.variation),
            float4(hit,delay,smoothstep(.4f,.83f,size))};
}
// Signed slopes blend additively. The second moment survives minification;
// energy that disappears in the averaged normal becomes surface roughness.
fragment half4 rainRingFragment(RainRing i [[stage_in]],constant Frame &f [[buffer(0)]]) {
    float age=i.state.x,rad=length(i.offset);
    float2 dir=i.offset/max(.0002f,rad);
    float irregular=sin(i.offset.x*109.4f+i.state.w*27.f)*sin(i.offset.y*98.1f+age*2.81f);
    float d=rad-i.state.y+age*(.0073f*irregular+.061f*f.climate.y*dot(i.offset,f.weather.xy));
    float texel=fwidth(i.offset.x);
    // The leading capillary wave is only a few millimetres wide. Account
    // for the atlas footprint before differencing the opposing slopes.
    float width=.00181f+.0022f*age;
    float variance=.166667f*texel*texel+.00000091f;
    float w=sqrt(width*width+variance),q=d/w;
    float crest=(exp(-q*q)-.94f*exp(-(q+1.65f)*(q+1.65f)))*width/w;
    // The trailing oscillation disperses with each impact's speed. It
    // refracts the floor but does not have a second luminous leading lip.
    float phase=(d+.009f+(.038f+.042f*i.state.w)*age)*rsqrt(.000018f+.000066f*age+variance);
    float tail=cos(phase*(1.76f+i.state.w*.25f))*exp(-.221f*phase*phase);
    float uneven=.84f+.21f*dot(dir,f.weather.xy)+.41f*irregular;
    float packet=(crest+(.102f+.128f*i.state.w)*tail)*smoothstep(0.f,.004f,rad)*uneven;
    // Large impacts keep their crest longer; small drops fade at the old
    // rate so only a few heavy rings carry a long bright arc.
    float big=i.returnWave.w;
    float decayRate=3.14f+.82f*i.state.w-1.22f*big;
    float decay=exp(-decayRate*age)*(1.f-smoothstep(.36f+.06f*big,.498f,age));
    float2 slope=dir*packet*decay*.73f;
    if(age<.146f){
        float cavity=rad*rsqrt(.000073f+.000116f*smoothstep(0.f,.044f,age)+variance);
        float suction=1.f-smoothstep(.019f,.068f,age);
        float pulse=(age-.074f)/.022f;
        slope+=dir*cavity*exp(-cavity*cavity)*(.61f*exp(-pulse*pulse)-.91f*suction);
    }
    float life=i.returnWave.z;
    if(life>0.f && i.returnWave.w>.001f){
        float2 relative=i.offset-i.returnWave.xy;
        float r=length(relative),rw=sqrt(.0000085f+.000018f*life+variance);
        float x=(r-.003f-.258f*life)/rw;
        float wave=exp(-x*x)-.86f*exp(-(x+1.52f)*(x+1.52f));
        float damp=exp(-7.f*life)*(1.f-smoothstep(.37f,.497f,age));
        slope+=relative/max(.003f,r)*wave*damp*i.returnWave.w*.00112f/rw;
    }
    float impulse=i.state.z*smoothstep(0.f,.008f,age);
    slope*=impulse;
    // Integrate the narrow, sunward lip before the atlas mips average
    // opposing slopes away. Its broken arcs stay visible across the basin.
    float2 lightAxis=normalize(breakDirection.xz+(.31f*i.state.w-.15f)*f.weather.xy);
    float arc=smoothstep(.06f,.88f,irregular+.97f*dot(dir,lightAxis));
    // Wind streaks interrupt the lit side into separate arcs instead of a
    // uniform double ring.
    float2 crossWind=float2(-f.weather.y,f.weather.x);
    float streak=sin(dot(i.offset,f.weather.xy)*43.f+age*7.1f+i.state.w*17.f)
                *sin(dot(i.offset,crossWind)*31.f-age*4.3f+i.state.w*9.f);
    float broken=.78f+.22f*smoothstep(-.46f,.32f,streak);
    float glint=max(0.f,crest)*(.036f+.964f*arc*broken)*decay*impulse;
    // Concentrate the explicit lip on heavy drops and let their arc survive
    // past the old .257 s cutoff; light drops keep low contrast.
    float rimLife=1.26f-.98f*smoothstep(.049f+.085f*big,.257f+.18f*big,age);
    float rim=glint*(.30f+.70f*i.state.w)*(.40f+.60f*big)*rimLife;
    return half4(half2(slope),half(dot(slope,slope)),half(rim));
}
inline float4 rainSample(float2 xz,texture2d<float> rings) {
    // Keep lateral detail at grazing angles without unresolved glints.
    constexpr sampler rippleFilter(coord::normalized,address::repeat,filter::linear,
                                    mip_filter::linear,max_anisotropy(4));
    float4 r=rings.sample(rippleFilter,xz/9.f);
    // The averaged normal and lip cease to be resolved before the
    // packet vanishes. Retain its variance for the roughness estimate.
    float footprint=max(length(dfdx(xz)),length(dfdy(xz)));
    float resolved=1.f-smoothstep(.009f,.058f,footprint);
    r.xy*=.32f+.68f*resolved;
    // Keep the lip energy here; the receiver weights it and turns the
    // unresolved part into roughness instead of discarding it.
    return r;
}
inline float2 rainSlope(float4 field,float amplitude) {
    return waveRainSlope(field,amplitude);
}
// Broad warm fill for ring crests, lip and foam in low daylight. The warm
// sources around the court and pool are small fixtures; a ring lip integrates
// many sub-pixel facets, so a per-lamp inverse-square sum here would turn the
// arcs back into isolated gold points (081). This field is deliberately
// smooth and follows the lit front wall, the court lanterns, the underwater
// lamp row and the terrace lanterns; it only becomes dominant as daylight
// fades, so full-day rings stay sky coloured.
inline float3 rainRingWarm(float3 p,constant Frame &f) {
    float2 st=float2(p.x+.49f*p.z,p.z);
    float front=exp(-abs(p.z+11.622f)*.16f);
    float court=exp(-((p.z+5.4f)*(p.z+5.4f))/24.f);
    float2 row=st-float2(7.43f,clamp(st.y,.82f,7.98f));
    float pool=exp(-dot(row,row)*.17f);
    float terrace=exp(-((p.z-15.6f)*(p.z-15.6f))/2.4f)*(1.f-smoothstep(.5f,12.9f,p.x));
    float band=clamp(.42f+.36f*front+.28f*court+.42f*pool+.26f*terrace,0.f,1.f);
    float dim=1.f-saturate(f.climate.z);
    return warmLED*f.climate.w*(.10f+.40f*dim)*band;
}
// Apply the basin impulse before tracing the tiled floor. Both the Snell
// transmission and deferred reflection now use one and the same normal.
// The pool's otherwise unused fx carries the filtered packet to the finish.
inline void rainPoolNormal(thread VertexOut &i,constant Frame &f,texture2d<float> rings) {
    // Store the filtered ring field only. Water.metal folds the ring slope
    // into the surface normal after the cove projection filter, so a ring
    // cannot bypass the same coverage that capillary waves receive.
    if(f.climate.x<=0.f){i.fx=float4(0.f);return;}
    i.fx=rainSample(i.w.xz,rings);
}
inline void rainRipples(thread Surface &s,VertexOut i,constant Frame &f,texture2d<float> rings) {
    bool well=i.family==2u;
    if((i.family!=8u && i.family!=0u && !well) || f.climate.x<=0.f)return;
    bool pool=i.family==8u;
    // The planted light well is open to the sky: its wet slate, gravel, stone
    // and wood take the same rings as the paving. The mask matches rainFloor
    // and Light.lightWell so rings stay on the open bed and never the rooms.
    float wellMask=0.f;
    if(well){
        wellMask=smoothstep(12.72f,12.90f,i.w.x)*(1.f-smoothstep(15.44f,15.56f,i.w.x))*
                 smoothstep(18.82f,18.98f,i.w.z)*(1.f-smoothstep(25.92f,26.06f,i.w.z));
        if(wellMask<.35f || i.n.y<.72f || rainSheltered(i.w,f))return;
    }
    float4 r=pool?i.fx:rainSample(i.w.xz,rings);
    if(!pool && !well && (i.n.y<.72f || rainSheltered(i.w,f)))return;
    float footprint=max(length(dfdx(i.w.xz)),length(dfdy(i.w.xz)));
    float resolved=1.f-smoothstep(.009f,.058f,footprint);
    // The 9 m atlas has no surface type, so a ring packet centred on the deck
    // can reach the water and one centred in the pool can reach the coping.
    // Fade the receiver at the pool boundary instead of the source: the pool
    // uses its own rim (water side), paving its distance outside the basin.
    float2 ringSt=waveBasin(i.w.xz);
    float edge;
    if(pool){
        float pside=min((8.25f-ringSt.x)*wavePaneN.x,min(ringSt.y,8.76f-ringSt.y));
        edge=smoothstep(.02f,.26f,min(pside,ringSt.x*wavePaneN.x));
    }else if(well){
        edge=smoothstep(.35f,.85f,wellMask);
    }else{
        edge=smoothstep(.02f,.26f,max(0.f,-waveSide(ringSt)));
    }
    // A drain slot empties the basin field while run-off still flows through
    // it. Paving already fills the gutter basin; keep the wetting front as a
    // fallback so the channels, where impacts are most visible, cannot lose
    // their rings if the receiver film is ever low again.
    float film=max(s.coat,pavingDrain(i.w.xz)*smoothstep(.12f,.55f,rainOnStone(i.w,f)));
    // The well's retained wetness comes from House; mirror it from weather.z
    // so rings survive even before the receiver film reaches full.
    if(well)film=max(film,wellMask*.72f*smoothstep(.15f,.74f,f.weather.z));
    float strength=pool?edge:smoothstep(.08f,.72f,film)*.72f*edge;
    float2 slope=rainSlope(r,strength*(pool?.48f:.28f));
    if(!pool)s.normal=safeUnit(s.normal+float3(slope.x,0,slope.y));
    // Unresolved slope and lip energy do not vanish at distance; they turn
    // into roughness and a fainter, broader lip.
    float unresolved=sqrt(max(r.z-dot(r.xy,r.xy),0.f))*strength;
    float lostGlint=max(0.f,r.w)*(1.f-resolved)*strength;
    s.rough=min(.88f,s.rough+.31f*unresolved+.14f*lostGlint);
    // Foam is confined to the young, steep cavities. Older packets only
    // catch the sky on their facing side, avoiding uniformly outlined rings.
    float3 view=safeUnit(f.eye.xyz-i.w);
    float3 sky=reflect(-view,s.normal);
    float side=.09f+.91f*saturate(.36f+1.32f*dot(sky,breakDirection));
    float grazing=1.f-saturate(dot(s.normal,view));
    float2 source=.78f*view.xz+.27f*f.weather.xy;
    float facing=max(0.f,-dot(slope,source));
    float foam=smoothstep(.09f,.36f,r.z)*strength;
    float glints=side*(.012f*unresolved+.34f*facing+.009f*foam);
    glints+=r.w*(.75f+.25f*resolved)*strength*(pool?.52f:.19f)*(.12f+.88f*side);
    glints*=.43f+.81f*grazing;
    // Low daylight leaves the sky term almost black; the same arcs and foam
    // are lit by the lamps instead, through one broad warm fill shared with
    // the deferred lip in Light.group 8.
    float3 ringLight=coldSun*(f.skyTint.rgb*f.climate.z+1.21f*f.air.x)+rainRingWarm(i.w,f);
    if(pool){
        // Keep a smaller refracted share for top-down views and hand the
        // grazing share to the deferred reflection (properties.w), where
        // Fresnel weights it instead of extinguishing it with (1-Fresnel).
        s.emission+=ringLight*glints*1.02f;
        s.coat=saturate(glints);
    }else{
        s.emission+=ringLight*glints*.54f;
    }
}

// One compute thread per site, rather than recomputing wave height and lighting
// for each crown vertex. Compaction feeds two indirect draws without a CPU read.
struct RainTrace {
    float4 lo,hi;       // clip positions at both ends of the shutter interval
    float4 beam;        // screen-space normal, radius, 0 = streak, 1...2 = droplet resolution
    float4 light;
};
struct RainSheet {
    float4 anchor;      // x,y,z,age
    float4 event;       // size, phase, variation, type (0 film,1 basin,2 wake)
    float4 motion;      // drive * heading, strength, 1 = collapse jet
    float4 light;
};
struct RainBatch {
    device const float4 *lamps;
    device const ushort *grid;
    device atomic_uint *args;
    device RainTrace *traces;
    device RainSheet *sheets;
    uint capacity;
    // Upper bound for `sheets` for this dispatch (2 per surviving contact,
    // 1 per surviving eave, 2 per wake). Keeps an emitter that grows later
    // from writing past the allocation or inflating the indirect count.
    uint sheetCapacity;
};
inline float3 rainLight(float3 p,constant Frame &f,thread const RainBatch &b) {
    float power=0.f;
    float3 ray=safeUnit(p-f.eye.xyz);
    if(p.x> -3.f && p.x<26.f && p.y> -1.2f && p.y<9.7f && p.z> -22.f && p.z<27.f) {
        int3 cell=clamp(int3((p+float3(9,3,27))/1.5f),int3(0),int3(26,9,35));
        uint base=uint((cell.z*270+cell.y*27+cell.x)*16);
        for(uint j=0;j<6;j++){
            uint index=b.grid[base+j];
            if(index>=f.stats.y)break;
            float4 lamp=b.lamps[2*index];
            float3 d=lamp.xyz-p;
            float r2=dot(d,d);
            float inv=rsqrt(.04f+r2);
            float cone=b.lamps[2*index+1].x==1.f?saturate(d.y*inv):1.f;
            // The most visible drops lie between the lamp and the eye.
            float rim=saturate(dot(ray,d)*inv);
            float scatter=.83f+2.37f*rim*rim*rim*rim;
            power+=lamp.w*scatter*cone*cone*(1.f-smoothstep(4.f,20.f,r2))/(.19f+r2);
        }
    }
    float warm=1.f-exp(-.93f*power*f.climate.w);
    float skyWindow=smoothstep(.46f,.97f,dot(ray,breakDirection));
    float3 sky=coldSun*((.57f+.19f*skyWindow)*f.skyTint.rgb*f.climate.z*(1.f-.37f*warm)+1.54f*f.air.x);
    return sky+warmLED*(1.06f*warm+.41f*min(1.4f,power*f.climate.w));
}
inline float rainFocal(constant Frame &f) {
    float3 vertical=float3(f.viewProj[0].y,f.viewProj[1].y,f.viewProj[2].y);
    // Remove the off-centre lens shift (including temporal camera jitter).
    return .5f*f.viewport.y*length(cross(vertical,f.gaze.xyz));
}
inline bool rainVisible(float4 clip,float margin) {
    return clip.w>.071f && clip.w<46.f && all(abs(clip.xy)<clip.w+margin);
}
inline void rainTrace(float3 p,float3 v,float radius,float exposure,float energy,
                      bool bead,constant Frame &f,thread const RainBatch &b) {
    if(energy<.001f || rainInside(p))return;
    float4 a=f.viewProj*float4(p,1);
    if(!rainVisible(a,bead?.053f:.75f))return;
    float depth=a.w;
    float gate=bead ? smoothstep(.098f,.34f,depth)*(1.f-smoothstep(6.8f,16.f,depth)):
                      smoothstep(.24f,.87f,depth)*(1.f-smoothstep(16.f,38.f,depth));
    if(gate<.001f)return;
    float3 end=p-v*exposure;
    if(rainInside(end))return;
    float4 z=f.viewProj*float4(end,1);
    if(z.w<.044f)return;
    float2 lengthPx=(a.xy/a.w-z.xy/z.w)*(.5f*f.viewport.xy);
    float span=length(lengthPx);
    float2 dir=span>.0001f?lengthPx/span:float2(0,1);
    float focal=rainFocal(f);
    float actual=radius*focal/depth;
    float support=clamp(.82f+.00019f*f.viewport.y,.95f,1.61f);
    if(bead) {
        // Integrate a short arc with a finite spherical head and tail.
        float2 cap=dir*max(support,actual)*2.f*f.viewport.zw;
        a.xy+=cap*a.w; z.xy-=cap*z.w;
        gate*=min(1.f,(actual+.19f)/support);
    } else {
        float defocus=1.f-smoothstep(.31f,1.13f,depth);
        actual+=.0012f*defocus*focal/depth;
        gate*=smoothstep(.51f,2.98f,span)*min(1.f,(actual+.33f)/support);
        gate*=1.f-.67f*defocus;
    }
    if(gate*energy<.0004f)return;
    float4 beam=float4(-dir.y,dir.x,max(support,actual),bead?1.f+smoothstep(.86f,2.7f,actual):0.f);
    float4 light=float4(rainLight(p,f,b),saturate(gate*energy));
    uint id=atomic_fetch_add_explicit(b.args+1,1u,memory_order_relaxed);
    // A single site can now search several strata of the atmospheric
    // volume. Clamp both the writes and the indirect instance count to
    // the fixed allocation made by Rain.swift, including contact spray.
    if(id>=b.capacity){
        atomic_store_explicit(b.args+1,b.capacity,memory_order_relaxed);
        return;
    }
    b.traces[id]={a,z,beam,light};
}
inline void rainStreak(float3 p,float3 v,float size,float gate,float touch,float layer,
                      constant Frame &f,thread const RainBatch &b) {
    float range=distance(p,f.eye.xyz);
    // A tall sensor resolves more than one trace per distant pixel.
    // Spread each distant contribution along the true velocity instead
    // of adding another row of equally bright dash-shaped highlights.
    // 095: keep the far curtain at every capture height. The tall-viewport
    // term only adds the extra sub-pixel rows a high sensor can resolve, so
    // far drops below pixel size still lengthen and dim into a local veil at
    // 720p/1080p instead of staying identical to the near streaks.
    float tall=.78f+.22f*smoothstep(816.f,1490.f,f.viewport.y);
    float above=smoothstep(-.17f,.19f,(p.y-f.eye.y)/max(.05f,range));
    // 095: close drops against the sky read as short, sparse near streaks;
    // the same range seen low over the pool keeps its near response. The
    // far curtain turns into a longer, dimmer local veil (stronger at 4K
    // where the sensor resolves the extra rows).
    float near=1.f-smoothstep(2.0f,7.0f,range);
    float skyNear=layer*near*smoothstep(.05f,.42f,above);
    float farLayer=tall*smoothstep(2.4f,11.5f,range)*(.37f+.63f*above);
    float storm=smoothstep(.53f,1.44f,f.climate.x);
    float shutter=(.0105f+.0134f*size)*mix(.43f,1.f,smoothstep(.7f,5.f,range));
    shutter*=1.f+.18f*storm;
    // Keep the far shutter within the room-bounds envelope (far<=1 uses
    // the tested .21+.226*size); tall only raises the far layer at 720p
    // where it used to be .34 of the envelope.
    shutter*=1.f+farLayer*(.21f+.226f*size);
    shutter*=1.f-.22f*skyNear;
    float exposure=shutter-touch;
    if(exposure<.00025f)return;
    float strength=gate*(.116f+.235f*size*size)*smoothstep(0.f,.003f,exposure);
    strength*=.87f+.40f*storm;
    // Thin, distant traces need enough integrated energy to survive the
    // temporal pass. Close drops keep their own finite projected diameter.
    strength*=(.84f+.47f*smoothstep(2.4f,12.f,range))*(1.f-.52f*farLayer);
    strength*=(1.f-.34f*skyNear);
    rainTrace(p,v,.00054f+.00097f*size,exposure,strength,false,f,b);
}
// Height of the real surface below a falling drop. Mirrors estate.js and
// layout.ground for the two flights and the viewing terrace, but keeps the
// east beds, the stairs' cheek walls and the planters at their own low levels.
// The old single ramp treated every x east of the stairs as the 3.7 m terrace,
// so rain vanished 1-4 m above the east beds and palm drops were cut in air.
inline float rainFloor(float3 p) {
    float x=p.x,z=p.z;
    // Gym light well (097): planted bed 4.62, trim gutter 4.44, gravel 4.54.
    // It opens to the sky between the lounge and gym, so rain and leaf drops
    // must stop on its bed instead of falling to the lower ground.
    float well=smoothstep(12.72f,12.90f,x)*(1.f-smoothstep(15.44f,15.56f,x))*
               smoothstep(18.82f,18.98f,z)*(1.f-smoothstep(25.92f,26.06f,z));
    if(well>.001f){
        float bed=x<14.60f?4.62f:(x<14.84f?4.44f:4.54f);
        float base=z<=13.5f?.197f:(x<.24f?0.f:(x<=12.6f?3.7f:.197f));
        return mix(base,bed,well);
    }
    if(z<=-4.98f)return x<.15f?0.f:.96f;          // rain court
    if(z<=-2.92f){                                 // lower flight and its two beds
        if(x>=4.03f && x<=7.06f)return .96f*saturate((-z-2.92f)/2.06f);
        return x<4.03f?1.18f:1.01f;
    }
    if(z<=8.96f)return (x>13.2f && z>0.f)?.52f:0.f; // pool deck, east bed at .52
    if(z<=13.5f){                                  // upper flight and cheek walls
        float stair=3.7f*saturate((z-8.96f)/4.54f);
        if(x<.02f)return 0.f;
        if(x<=.95f || (x>9.64f && x<=10.58f))return stair+.17f;
        if(x<=9.64f)return stair;
        if(x<=12.9f)return .127f;
        return .197f;
    }
    if(x<.24f)return 0.f;                          // west cliff / garden
    if(x<=12.6f)return 3.7f;                       // viewing terrace
    return .197f;                                  // east beds
}
// Camera-relative wrapping changes which periodic copy is drawn, never the
// trajectory of a visible drop. Wind displacement is integrated by Player.
inline void rainVolume(uint id,uint stratum,constant Frame &f,thread const RainBatch &b) {
    uint h=id*133771u+51249u;
    float rain=f.climate.x,rate=.60f*rain;
    float gate=1.f-smoothstep(rate,rate+.078f,rainRand(h+4));
    if(gate<.005f)return;
    float3 seed=float3(rainRand(h),rainRand(h+1),rainRand(h+2));
    float size=rainRand(h+3);
    float layer=rainRand(h+5);
    bool fine=stratum>0u;
    float3 extent=!fine && layer<.12f?float3(18,16,18):(layer<.78f?float3(41,27,41):float3(69,45,69));
    if(fine)size*=.83f;
    float t=f.eye.w,speed=8.12f+3.82f*size;
    float slope=.78f+.41f*rainRand(h+6);
    float flutter=t*1.32f+seed.y*37.14f;
    float2 crossflow=float2(-f.weather.y,f.weather.x)*(.227f*f.climate.y);
    float2 path=f.door.zw*(slope/.902f)+crossflow*sin(flutter);
    float3 travel=float3(path.x,-speed*t,path.y);
    float3 local=fract(seed+(travel-f.eye.xyz)/extent+.5f)-.5f;
    float3 p=f.eye.xyz+local*extent;
    if(!rainVisible(f.viewProj*float4(p,1.f),.92f) || rainSheltered(p,f))return;
    float3 limit=.5f-abs(local);
    gate*=smoothstep(0.f,.083f,min(limit.x,min(limit.y,limit.z)));
    if(p.x>-.49f*clamp(p.z,0.f,8.76f) && p.x<15.7f && p.z<20.f && p.z>-11.5f){
        // Near hard surfaces the final 1–3 m are drawn by rainContact.
        gate*=smoothstep(.72f,2.63f,p.y-rainFloor(p));
    }
    if(gate<.002f)return;
    float band=rainBand(p,f);
    float2 wind=f.weather.xy*(2.716f*f.climate.y*slope)+crossflow*(1.32f*cos(flutter));
    float3 velocity=float3(wind.x,-speed,wind.y);
    // Keep the broad curtain uneven. Sparse fine drops become visible
    // through the body of a squall, while the large drops remain distinct.
    float range=length(p-f.eye.xyz);
    float veil=smoothstep(14.f,34.f,range);
    float weight=fine?.63f*band*band:.98f*band;
    weight*=(1.f-.31f*veil*saturate(f.environment.z))*(.82f+.28f*smoothstep(.8f,4.6f,range));
    rainStreak(p,velocity,size,gate*sqrt(rain)*weight,0.f,1.f,f,b);
}

inline float rainTeeth(float r,float size){return 4.f+floor(7.f*fract(7.73f*r+.31f*size));}
inline float rainFirst(float phase,float r){return tau*fract(11.326f*phase+.731f*r);}
inline float rainLobe(float angle,float phase,float r,float size) {
    float stepAngle=(angle-rainFirst(phase,r))*rainTeeth(r,size);
    float a=.5f+.5f*cos(stepAngle);
    // Differentiate the ejecta without moving the attachment points of
    // the ballistically simulated beads away from the rim.
    float fracture=sin(angle*3.f+tau*r)*cos(angle*2.f+phase*13.7f);
    return a*a*a*(.66f+.34f*fracture);
}
inline float3 rainRimPoint(float angle,float v,float age,float size,float phase,float r,float2 wind) {
    float2 axis=rainAxis(angle);
    float gust=dot(axis,wind);
    float lobe=rainLobe(angle,phase,r,size);
    float tilt=sin(angle+phase*tau);
    float asym=.84f+.21f*tilt+.12f*sin(3.f*angle+r*tau)+.11f*gust;
    float swell=sin(pi*age)*(.81f+.37f*fract(4.13f*r));
    float radius=.0024f+(.011f+.006f*size)*sqrt(age)+.0065f*age;
    float lip=(.0025f+.0055f*lobe)*v*v-.0019f*sin(v*pi);
    float h=(.008f+.017f*size)*swell*(.36f+.64f*lobe)*asym;
    float2 xz=axis*(radius+lip*swell)*(.87f+.112f*gust+.09f*asym+.093f*tilt);
    xz+=.005f*age*wind;
    return float3(xz.x,h*v-.0008f*(1.f-v),xz.y);
}
inline void rainSheet(float3 p,float age,float4 event,float3 motion,float energy,bool jet,
                      constant Frame &f,thread const RainBatch &b) {
    if(energy<.003f)return;
    float4 clip=f.viewProj*float4(p,1);
    if(!rainVisible(clip,.39f))return;
    float range=event.w<.5f?7.9f:(event.w>1.5f?29.f:11.7f);
    energy*=smoothstep(.082f,.22f,clip.w)*(1.f-smoothstep(.6f*range,range,clip.w));
    if(energy<.002f)return;
    float4 light=float4(rainLight(p,f,b),energy);
    uint id=atomic_fetch_add_explicit(b.args+5,1u,memory_order_relaxed);
    if(id>=b.sheetCapacity){
        atomic_store_explicit(b.args+5,b.sheetCapacity,memory_order_relaxed);
        return;
    }
    b.sheets[id]={float4(p,age),event,float4(motion,jet?1.f:0.f),light};
}
inline void rainContact(device const float *s,constant Frame &f,thread const RainBatch &b) {
    float3 base=float3(s[0],s[1],s[2]);
    float phase=s[3],size=s[4],spread=s[5];
    bool pool=s[6]==1.f;
    if(!rainVisible(f.viewProj*float4(base,1),7.6f) || rainSheltered(base,f))return;
    float2 wind=f.weather.xy*f.climate.y;
    RainEvent ev=rainEvent(phase,size,0.f,f);
    RainEvent coming=ev.age<.025f?ev:rainEvent(phase,size,1.f,f);
    if(coming.age>-.288f && coming.energy>.002f){
        float2 drive=wind*(2.716f*(.88f+.24f*coming.variation));
        float3 v=float3(drive.x,-8.f-3.71f*coming.size,drive.y);
        float3 target=base;
        target.xz+=rainWander(coming.key,spread);
        if(pool)target.y+=poolLocalHeight(target.xz,f);
        float3 p=target+min(0.f,coming.age)*v;
        float gate=coming.energy*(1.f-smoothstep(.12f,.286f,-coming.age));
        gate*=(.84f+.32f*smoothstep(-.041f,0.f,coming.age))*rainBand(target,f);
        rainStreak(p,v,coming.size,gate,max(0.f,coming.age),0.f,f,b);
    }
    float age=ev.age;
    size=ev.size;
    if(ev.energy<.005f || age<0.f || age>.357f || size<.39f)return;
    float r=ev.variation,life=rainDuration(size,r);
    base.xz+=rainWander(ev.key,spread);
    if(!rainVisible(f.viewProj*float4(base,1),.64f) || rainSheltered(base,f))return;
    if(pool && size>.61f && age<.14f){
        float4 attrs=float4(size,phase,r,1);
        float aeration=.19f+.56f*rainRand(ev.key^0x711dfu);
        if(age<life)rainSheet(base,age,attrs,float3(0),ev.energy*aeration,false,f,b);
        float elapsed=age-.69f*life;
        if(elapsed>-.029f && elapsed<.061f)rainSheet(base,age,attrs,float3(0),ev.energy*(.74f+.58f*aeration),true,f,b);
    }else if(!pool && size>.83f && age<.82f*life){
        float wet=rainOnStone(base,f);
        float film=wet*(.16f+.81f*pavingBasin(base.xz,wet));
        rainSheet(base,age,float4(size,phase,r,0),float3(0,0,film),ev.energy*film*.74f,false,f,b);
    }
    uint count=pool?(size>.72f?5u:2u):(size>.77f?3u:(size>.55f?1u:0u));
    for(uint k=0;k<count;k++){
        uint key=ev.key+48131u*(1u+k);
        float a=rainRand(key),z=rainRand(key+1);
        float sec=age-.007f,angle=tau*(a+.37f*r);
        float speed=(.54f+z*.68f)*(k==0?1.f:.69f)*(pool?1.f:.71f);
        float3 origin=base;
        float2 radial=rainAxis(angle)*(.16f+.42f*r);
        float2 accel=.53f*wind;
        if(pool && k==0){
            float3 launch=rainRebound(size,r);
            sec=age-launch.x; origin.y+=launch.y;speed=launch.z;
            radial=.041f*rainAxis(tau*(phase+r)); accel=.489f*wind;
        }else if(pool && size>.61f){
            float when=.31f+.26f*z;
            sec=age-when*life;
            float teeth=rainTeeth(r,size);
            angle=rainFirst(phase,r)+tau*floor(float(k-1)*teeth*.25f)/teeth;
            origin+=rainRimPoint(angle,1.f,when,size,phase,r,wind);
            radial=rainAxis(angle)*(.117f+.218f*a);speed=.21f+.32f*z;
        }
        float rise=origin.y-base.y+sec*(speed-4.905f*sec);
        if(sec<=0.f || rise<=0.f)continue;
        float2 xz=origin.xz+sec*(radial+sec*accel);
        float y=base.y+rise;
        if(pool)y+=poolLocalHeight(xz,f);
        float3 p=float3(xz.x,y,xz.y);
        float2 horizontal=radial+2.f*accel*sec;
        float3 v=float3(horizontal.x,speed-9.81f*sec,horizontal.y);
        float radius=(.00138f+.00119f*z)*clamp(.81f+.109f*distance(p,f.eye.xyz),1.f,1.64f);
        float energy=ev.energy*smoothstep(0.f,.012f,sec)*smoothstep(0.f,.0045f,rise)*(.27f+.48f*z);
        if(pool && k>0u){radius*=.68f;energy*=.28f+.41f*a;}
        if(!pool)energy*=.67f;
        rainTrace(p,v,radius,.0037f,energy,true,f,b);
    }
}

// Evaluate the broad blade at the instant its terminal bead detached.
// Match animateBotany's tip pose and floraTipBead's individual release
// clock. After release gravity acts on the drop, not on the moving leaf.
inline void rainLeaf(MeshVertex blade,constant Frame &f,thread const RainBatch &b) {
    float3 origin=float3(blade.p);
    float range=distance(origin,f.eye.xyz);
    if(range>10.f || !rainVisible(f.viewProj*float4(origin,1.f),3.4f))return;
    float2 id=hash22(float2(blade.dye.yz)+float(blade.code));
    float hz=.217f+.176f*id.x;
    float clock=f.eye.w*hz+id.y+.019f*f.weather.w;
    float t=fract(clock+.028f)/hz;
    float up=smoothstep(.05f,.53f,float(blade.norm.y));
    float supply=mix(saturate(f.weather.z),saturate(f.climate.x),.34f)*up;
    float gate=smoothstep(.06f,.48f,supply)*smoothstep(0.f,.16f,f.climate.x);
    gate*=1.f-smoothstep(4.7f,10.f,range);
    if(gate<.01f)return;
    float release=f.eye.w-t;
    float flex=float(blade.fx.z),seed=float(blade.dye.y)/255.f;
    float2 axis=f.weather.xy,across=float2(-axis.y,axis.x);
    float turn=dot(origin.xz,weatherPhaseAxis(axis)-float2(.74f,-.395f));
    // 067: leaf drips share the canopy's gust sway (ridge leads, lee lags).
    float gust=weatherGustSway(release,(float(blade.fx.x)-.5f)*188.f+turn,origin.xz,axis);
    float pulse=release*4.9f+dot(origin.xz,float2(1.91f,2.42f))+23.f*seed;
    float wind=clamp(f.climate.y,0.f,1.5f);
    float bend=float(blade.fx.y)*1.25f*wind*gust;
    float flutter=flex*.25f*wind*(.41f+.65f*gust);
    float side=(sin(pulse)+.27f*cos(2.2f*pulse+.9f))*flutter;
    float sag=f.climate.x*(.19f+.084f*sin(1.824f*release+seed*153.f))*flex;
    origin.xz+=axis*bend+(.035f*axis+.648f*across)*side;
    origin.y+=-.155f*bend+.55f*side-sag;
    if(rainInside(origin))return;
    // Tall canopy leaves need ~1.3 s to reach the bed; the old .59 s window
    // cut their drops in mid-air. Keep the drop until it passes the surface
    // below it (rainFloor) instead, fading over the last 11 cm so landing
    // does not pop. A free fall to y=0 bounds the longest possible window.
    float fall=(-.074f+sqrt(.074f*.074f+19.62f*max(0.f,origin.y-.002f)))/9.81f;
    if(t>fall+.10f)return;
    float2 launch=across*(3.17f*flutter*(cos(pulse)-.594f*sin(2.2f*pulse+.9f)));
    float2 accel=axis*f.climate.y*(.72f+.32f*id.x);
    for(uint k=0;k<2;k++){
        float age=t-(k==0?0.f:.044f);
        if(age<=0.f || (k>0 && id.x<.68f))continue;
        float3 p=origin;
        p.xz+=age*(launch+.5f*age*accel);
        p.y-=.002f+age*(.074f+4.905f*age);
        float fy=rainFloor(p);
        if(p.y<fy)continue;
        float2 drive=launch+age*accel;
        float3 velocity=float3(drive.x,-.074f-9.81f*age,drive.y);
        float radius=(.00187f+.00134f*id.y)*(k==0?1.f:.53f);
        float energy=gate*smoothstep(0.f,.11f,p.y-fy)*(k==0?.68f:.39f);
        rainTrace(p,velocity,radius,min(age,.0074f),energy,true,f,b);
    }
}

// Each group in the baked outlet list shares an edge position and phase.
// Its first member draws the attached runnel. The followers fall under
// gravity and break up on a sill or the paving at the baked level.
inline void rainEave(device const float *s,constant Frame &f,thread const RainBatch &b) {
    float3 outlet=float3(s[0],s[1],s[2]);
    float phase=s[3],level=s[4],delay=s[5],size=s[6],scatter=s[7];
    bool side=outlet.x>14.8f && outlet.z<26.05f,street=outlet.z<0.f || outlet.z>20.f;
    float2 outward=side?float2(-1,0):float2(0,street?1.f:-1.f);
    outlet.xz+=outward*.012f;
    float2 accel=.81f*f.climate.y*f.weather.xy;
    // The drip edge diverts the stream away from the face even when
    // the wind presses the rain directly into that side of the building.
    accel+=outward*max(.052f-dot(accel,outward),0.f);
    float2 launch=outward*(.105f+.047f*scatter)+float2(outward.y,-outward.x)*(.09f*(scatter-.5f));
    float3 v=float3(launch.x,-.19f-.28f*scatter,launch.y);
    float3 g=float3(accel.x,-9.81f,accel.y);
    float gust=weatherGust(f.eye.w-.42f,outlet,f.weather.xy);
    float load=f.climate.x*(.72f+.28f*saturate(f.weather.z));
    if(delay==0.f && load>.33f){
        float catchment=rainRand(as_type<uint>(phase)^0xade9bu);
        float stream=smoothstep(.35f,.94f,load)*smoothstep(.92f-.21f*load,1.12f-.21f*load,catchment);
        if(stream>.001f){
            float pulse=.49f+.23f*sin(f.eye.w*6.22f+phase*83.f)+.28f*gust;
            float duration=.057f+stream*(.053f+.137f*pulse);
            float3 chord=duration*(v+.5f*duration*g);
            rainTrace(outlet+chord,chord,.0016f+.0012f*stream,1.f,
                      stream*(.18f+.24f*pulse),false,f,b);
        }
    }
    float hz=.51f+.19f*phase,clock=f.eye.w*hz+phase;
    float t=fract(clock)/hz-delay;
    if(t<=0.f || t>1.54f)return;
    uint k=as_type<uint>(phase)+uint(floor(clock));
    float rate=.55f*load;
    float gate=smoothstep(.09f,.67f,load)*(1.f-smoothstep(rate,rate+.09f,rainRand(k)));
    if(gate<.005f)return;
    float hit=(v.y+sqrt(v.y*v.y+19.62f*max(.001f,outlet.y-level)))/9.81f;
    float dt=t-hit;
    if(dt>.19f)return;
    float tauDrop=min(t,hit);
    float3 p=outlet+tauDrop*(v+.5f*tauDrop*g);
    if(dt<.024f){
        float start=smoothstep(0.f,.04f,t);
        float3 velocity=v+tauDrop*g;
        if(t<.19f)rainTrace(p,velocity,.0027f*size,min(t,.009f),
            gate*start*.60f*(1.f-smoothstep(.05f,.19f,t)),true,f,b);
        rainStreak(p,velocity,size,gate*1.20f*start,max(0.f,dt),0.f,f,b);
    }
    if(dt<=0.f || rainInside(p))return;
    if(dt<.074f)
        rainSheet(p,dt,float4(size,phase,scatter,0),float3(0,0,1),gate*.77f,false,f,b);
    for(uint n=0;n<3;n++){
        float a=rainRand(k+n*721u+3221u);
        float speed=.32f+.49f*a;
        float rise=dt*(speed-4.905f*dt);
        if(rise<=0.f)continue;
        float2 az=rainAxis(tau*(scatter+float(n)/3.f))*(.29f+.31f*a);
        float3 velocity=float3(az.x,speed-9.81f*dt,az.y);
        float3 pos=p+float3(az.x*dt,rise,az.y*dt);
        rainTrace(pos,velocity,size*.0023f,.0042f,gate*.61f*smoothstep(0.f,.005f,rise),true,f,b);
    }
}
// The centre of a walking splash follows the alternating foot offset used
// by wavePoolAt. Releasing the rain slider does not suppress player wakes.
inline void rainKick(uint k,uint n,constant Frame &f,thread const RainBatch &b) {
    float4 mark=f.wakes[k];
    // Wakes age on the real-time wake clock so a paused pond still spreads
    // the ring; the base waves above stay on the frozen world clock.
    float age=f.optics.x-mark.z;
    if(mark.w<=0.f || age<=0.f || age>.63f)return;
    float4 prev=f.wakes[(k+11)%12];
    float2 stepVec=mark.xy-prev.xy;
    float dt=mark.z-prev.z,stride=length(stepVec),drive=0.f;
    if(mark.w<.255f && prev.w>0.f && prev.w<.255f && dt>.035f && dt<1.12f && stride<1.18f)
        drive=smoothstep(.04f,.34f,stride)*(1.f-smoothstep(.69f,1.12f,dt));
    float2 heading=stepVec/max(.01f,stride);
    float2 foot=mark.xy+float2(-heading.y,heading.x)*drive*((k&1)? .046f:-.046f);
    float force=clamp(mark.w/.36f,.12f,1.32f);
    if(n==0 && age<.254f){
        float3 base=float3(foot.x,0,foot.y);
        float4 event=float4(force,mark.z,mark.x+mark.y,2);
        float3 motion=float3(heading*drive,force);
        if(age<.135f+.081f*force)rainSheet(base,age,event,motion,1.f,false,f,b);
        if(drive<.5f && age>.053f && age<.242f)rainSheet(base,age,event,motion,.83f,true,f,b);
    }
    uint key=as_type<uint>(mark.z)^((n+341u)*49331u);
    float size=rainRand(key),delay=rainRand(key+1),sec=age-delay*.047f;
    float speed=(.67f+1.63f*size)*sqrt(force);
    float rise=sec*(speed-4.905f*sec);
    if(sec<=0.f || rise<=0.f)return;
    float2 radial=rainAxis(tau*rainRand(key+2));
    float2 kick=radial*sqrt(force)*(.23f+.89f*delay)+heading*drive*(.35f+.25f*delay);
    float2 bend=.53f*f.weather.xy*f.climate.y*sec;
    float2 xz=foot+radial*.014f+sec*(kick+bend);
    float2 st=waveBasin(xz);
    if(min(st.x,waveSide(st))<.003f)return;
    float3 p=float3(xz.x,rise+poolLocalHeight(xz,f),xz.y);
    float2 horizontal=kick+2.f*bend;
    float3 velocity=float3(horizontal.x,speed-9.81f*sec,horizontal.y);
    float radius=(.00142f+.00299f*delay*delay)*clamp(.81f+.17f*distance(p,f.eye.xyz),1.f,2.72f);
    rainTrace(p,velocity,radius,.0042f,saturate(rise*132.f)*(.38f+.51f*delay),true,f,b);
}

kernel void rainEmit(constant Frame &f [[buffer(0)]],
                     device const float *contacts [[buffer(1)]],
                     device const float *eaves [[buffer(2)]],
                     device const float4 *lamps [[buffer(3)]],
                     device const ushort *grid [[buffer(4)]],
                     device atomic_uint *args [[buffer(5)]],
                     device RainTrace *traces [[buffer(6)]],
                     device RainSheet *sheets [[buffer(7)]],
                     constant uint4 &counts [[buffer(8)]],
                     device const uint *tips [[buffer(9)]],
                     device const MeshVertex *vertices [[buffer(10)]],
                     constant uint2 &limits [[buffer(11)]],
                     uint id [[thread_position_in_grid]]) {
    // The sheet budget follows this dispatch: one contact can emit a film
    // and a collapse jet, one eave one film, and the 12 wakes two each.
    RainBatch b={lamps,grid,args,traces,sheets,limits.y,2u*counts.y+counts.z+24u};
    if(id<counts.x+counts.y+counts.z && f.climate.x<=.0001f)return;
    if(id<counts.x){
        // Dither the final stratum so resizing the window never adds
        // an entire new sheet of rain in a single frame.
        uint layers=clamp(uint(.39f+f.viewport.y*.00191f+rainRand(id)),1u,4u);
        for(uint k=0u;k<layers;k++)rainVolume(id+0x9e3779b9u*k,k,f,b);
        return;
    }
    id-=counts.x;
    if(id<counts.y){rainContact(contacts+7*id,f,b);return;}
    id-=counts.y;
    if(id<counts.z){rainEave(eaves+8*id,f,b);return;}
    id-=counts.z;
    if(id<limits.x){rainLeaf(vertices[tips[id]],f,b);return;}
    id-=limits.x;
    rainKick(id/counts.w,id%counts.w,f,b);
}

struct RainExposure {
    float4 clip [[position]];
    float2 uv [[center_no_perspective]];
    float4 light [[flat]];
    float bead [[flat]];
};
vertex RainExposure rainTraceVertex(uint id [[vertex_id]],uint n [[instance_id]],
                                   constant Frame &f [[buffer(0)]],device const RainTrace *traces [[buffer(1)]]) {
    RainTrace point=traces[n];
    float4 clip=(id&2u)?point.hi:point.lo;
    float2 corner=rainCorner(id);
    clip.xy+=point.beam.xy*(corner.x*point.beam.z*2.f)*f.viewport.zw*clip.w;
    return {clip,corner,point.light,point.beam.w};
}
fragment half4 rainTraceFragment(RainExposure i [[stage_in]]) {
    float a=0.f;
    if(i.bead<.5f){
        float u=i.uv.x,v=.5f+.5f*i.uv.y;
        float crossSection=exp2(-4.21f*u*u)*(1.f-smoothstep(.78f,1.f,abs(u)));
        float ends=smoothstep(0.f,.14f,v)*(1.f-smoothstep(.4f,1.f,v));
        float head=1.f-smoothstep(.06f,.32f,v);
        a=crossSection*ends*(.81f+.96f*head);
    }else{
        float d=dot(i.uv,i.uv);
        float2 highlight=i.uv-float2(-.25,-.29);
        float glint=exp(-7.1f*dot(highlight,highlight));
        // Resolved drops transmit through their centre and concentrate
        // the opposite edge of the sky in a narrow crescent. Keep the
        // average brightness of a subpixel droplet stable at a distance.
        float resolved=i.bead-1.f;
        float rim=smoothstep(.16f,.81f,d);
        float gradient=.31f+.21f*rim+.96f*glint-.084f*i.uv.y;
        gradient+=resolved*(rim*(.54f+.32f*i.uv.y)+.39f*glint-.218f);
        a=(1.f-smoothstep(.53f,1.f,d))*gradient;
    }
    a=saturate(a*i.light.w);
    return half4(half3(i.light.rgb*a),half(a));
}

struct RainFlare {
    float4 clip [[position]];
    float4 light;
    float3 detail;
};
vertex RainFlare rainSheetVertex(uint id [[vertex_id]],uint n [[instance_id]],
                                 constant Frame &f [[buffer(0)]],device const RainSheet *sheets [[buffer(1)]]) {
    RainSheet sh=sheets[n];
    // Duplicate first and last vertices to stitch all four bands into a
    // single triangle strip, without connecting opposite sides of the rim.
    uint pair=clamp(id%100u,1u,98u)-1u;
    float angle=tau*float(pair/2u)/48.f;
    float v=.25f*float(id/100u+pair%2u);
    float2 axis=rainAxis(angle);
    float age=sh.anchor.w,size=sh.event.x,phase=sh.event.y,r=sh.event.z;
    bool jet=sh.motion.w>.5f, wake=sh.event.w>1.5f, pool=sh.event.w>.5f;
    float energy=1.f,tooth=rainLobe(angle,phase,r,size),taper=.54f-v*(.83f+.38f*tooth);
    float3 pos=sh.anchor.xyz;
    if(wake) {
        float broken=.46f+.19f*sin(11.f*angle+phase)+.17f*cos(5.f*angle-r)+.15f*sin(19.f*angle)
                     +.17f*cos(3.f*angle+r+age*11.f)+.085f*sin(31.f*angle+phase);
        tooth=smoothstep(.19f,.88f,broken);
        float radius,rise;
        if(jet){
            float life=(age-.053f)/.189f;
            float pinch=sin(life*pi);
            radius=(.0025f+.039f*pow(1.f-v,2.5f)+.0031f*smoothstep(.78f,.9f,v))*
                   (1.f-smoothstep(.90f,1.f,v))*(.76f+.36f*tooth)*sqrt(size);
            rise=.078f*v*size*pinch*pinch;
            energy=pinch*.76f;
            taper=1.63f-1.37f*v+smoothstep(.84f,1.f,v);
        }else{
            float life=age/(.135f+.081f*size);
            float surge=sin(pi*life);
            float pressure=1.f+.45f*dot(sh.motion.xy,axis)+.26f*abs(dot(sh.motion.xy,float2(-axis.y,axis.x)));
            radius=(.028f+.113f*pow(life,.63f))*sqrt(size)*(.91f+.17f*broken);
            radius+=surge*v*(.019f*tooth+.025f*v-.018f*(1.f-v));
            rise=v*surge*size*(.007f+.056f*tooth)*pressure;
            energy=smoothstep(0.f,.16f,life)*(1.f-smoothstep(.47f,1.f,life));
            energy*=smoothstep(.09f,.5f,broken-.19f*life)*(.59f+.33f*tooth);
        }
        pos.xz+=axis*radius;
        pos.y=rise-.0015f*(1.f-v);
    }else if(jet){
        float3 launch=rainRebound(size,r);
        float dt=age-launch.x,sec=max(0.f,dt);
        float forming=smoothstep(-.029f,0.f,dt),pinch=1.f-smoothstep(.012f,.061f,dt);
        float height=(forming*launch.y+sec*(launch.z-4.905f*sec))*pinch;
        float bead=(v-.86f)/.16f;
        float radius=(.0011f+.0088f*(1.f-v)*(1.f-v)+.0018f*exp(-bead*bead))*size;
        radius*=mix(.55f,1.f,forming)*(1.f-smoothstep(.91f,1.f,v));
        pos.xz+=axis*radius+rainJetOffset(sec,phase,r,f.climate.y*f.weather.xy)*v;
        pos.y+=v*height-.00056f*(1.f-v);
        taper=1.25f-1.18f*v+smoothstep(.84f,1.f,v);
        energy=forming*pinch*.93f;
        tooth=.87f;
    }else{
        float life=age/rainDuration(size,r);
        float3 rim=rainRimPoint(angle,v,life,size,phase,r,f.climate.y*f.weather.xy);
        energy=smoothstep(0.f,.118f,life)*(1.f-smoothstep(.49f,1.f,life));
        if(!pool){
            rim*=float3(.63f,.29f+.13f*sh.motion.z,.63f);
            rim.y+=.001f;
            energy*=1.f-smoothstep(.46f,.83f,life);
        }
        pos+=rim;
    }
    if(pool){
        float2 st=waveBasin(pos.xz);
        energy*=smoothstep(0.f,.018f,min(st.x,waveSide(st)));
        pos.y+=poolLocalHeight(pos.xz,f);
    }
    float3 normal=safeUnit(float3(axis.x,taper,axis.y));
    float3 view=safeUnit(f.eye.xyz-pos);
    float edge=1.f-abs(dot(normal,view));
    float3 bounced=reflect(-view,normal);
    float sky=.48f+.52f*smoothstep(-.13f,.8f,bounced.y);
    float fleck=pow(saturate(dot(bounced,float3(.31,.87,-.383))),11.f);
    float4 light=sh.light;
    light.rgb*=sky+.71f*fleck;
    light.w*=energy;
    return {f.viewProj*float4(pos,1),light,float3(edge,tooth,v)};
}
fragment half4 rainSheetFragment(RainFlare i [[stage_in]]) {
    float edge=i.detail.x,lobe=i.detail.y,v=i.detail.z;
    float rim=smoothstep(.72f,.95f,v)*(.43f+.57f*lobe);
    float a=saturate(i.light.w*smoothstep(.01f,.27f,v)*(.116f+.43f*edge*edge+.34f*rim+.13f*lobe));
    float3 incoming=i.light.xyz*(.62f+rim*.77f+.27f*edge);
    return half4(half3(incoming*a),half(a));
}
