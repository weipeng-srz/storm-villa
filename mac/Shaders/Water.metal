// Water geometry uses metres and seconds throughout. Material output is
// linear transmitted/scattered light. The deferred pass adds the Fresnel
// reflection, using the same normal as the refraction below.
inline float2 waveBasin(float2 xz) { return float2(xz.x+.49f*xz.y,xz.y); }
inline float waveSide(float2 p) { return min(8.25f-p.x,min(p.y,8.76f-p.y)); }

constant float3 wavePaneN=float3(.8979903,0,.44001525);
struct waveMode { float2 axis; float omega, amplitude, phase, coupling; };
// omega^2 = g k tanh(k h) for the 1.14 metre deep basin.
// Coupling = .24 / k. A change in wind direction redistributes energy
// among the basin modes without rotating the existing wave crests.
constant waveMode wavePoolModes[6]={
    {float2(1.82,-.85),4.3937792f,.00330f,.17f,.1194799f},
    {float2(1.56,3.74),6.3043967f,.00231f,1.57f,.0592255f},
    {float2(2.89,-5.62),7.8736619f,.00161f,2.62f,.0379775f},
    {float2(-4.87,-7.83),9.5109125f,.00124f,4.14f,.0260277f},
    {float2(-10.8,5.39),10.8816187f,.00068f,.73f,.0198835f},
    {float2(8.1,15.7),13.1646084f,.00044f,3.68f,.0135851f}
};

struct wavePoolSample {
    float h;
    float2 slope; // -dh/d(x,z)
    float aeration, strain;
};

// The three stepped walls reflect part of the incident gravity waves.
// Their underwater shelves dissipate most of that return within a metre.
// Evaluate the mirrored phase and the gradient of its decaying envelope.
inline void waveBankReturn(thread wavePoolSample &s,float2 outward,float distance,
                           float2 k,float phase,float amplitude) {
    float incidence=dot(k,outward);
    if(distance>=1.f || incidence<=0.f)return;
    float side=2.f*incidence;
    float u=1.f-distance;
    float a=.20f*amplitude*u;
    float angle=phase+side*distance;
    float v=a*sin(angle);
    s.h+=u*v;
    s.slope-=(k-side*outward)*(u*a*cos(angle))+outward*(2.f*v);
}

inline void waveWakeReturn(thread wavePoolSample &s,float2 relative,float2 outward,
                           float distance,float age,float power) {
    float front=1.13f*age;
    if(power<=0.f || distance>=front+.05f)return;
    float2 echo=relative-outward*(2.f*distance);
    float reach=length(echo), shift=reach-front;
    float weight=power*.37f*exp(-abs(shift)*6.4f-age*1.24f)*smoothstep(distance-.05f,distance+.11f,front);
    float h=-weight*sin(31.f*shift)/31.f;
    s.h+=h;
    s.slope+=echo/max(.025f,reach)*(weight*cos(31.f*shift)+sign(shift)*6.4f*h);
}
inline wavePoolSample wavePoolAt(float2 p,constant Frame &f) {
    float t=f.eye.w;
    float2 st=waveBasin(p);
    float2 bank=wavePaneN.xz, end=float2(0,sign(st.y-4.38f));
    float across=max(0.f,(8.25f-st.x)*bank.x);
    float along=max(0.f,min(st.y,8.76f-st.y));
    wavePoolSample field={0.f,float2(0),0.f,0.f};
    for(int k=0;k<6;k++){
        waveMode m=wavePoolModes[k];
        float a=dot(p,m.axis)-t*m.omega+m.phase;
        float drive=dot(m.axis,f.weather.xy)*m.coupling;
        float amplitude=m.amplitude*saturate(.76f+drive);
        field.h+=amplitude*sin(a);
        field.slope-=m.axis*(amplitude*cos(a));
        if(k<2){
            waveBankReturn(field,bank,across,m.axis,a,amplitude);
            waveBankReturn(field,end,along,m.axis,a,amplitude);
        }
    }
    // Local gusts reach the basin after the palms. Long waves retain
    // most of their energy between gusts.
    float gust=weatherGust(t-.41f,float3(p.x,0,p.y),f.weather.xy);
    float wind=max(0.f,f.climate.y);
    float response=wind*1.35f/(1.f+.35f*wind);
    // StillView reserves 20 mm for the wind field and the weir.
    float strength=min(1.53f,.10f+.12f*f.climate.x+response*(.55f+.28f*gust));
    field.h*=strength;
    field.slope*=strength;

    // A click is circular. Two recent footfalls reveal a stride, so the
    // disturbance can alternate feet and push an oval of water forward.
    for(int k=0;k<12;k++){
        float4 mark=f.wakes[k];
        // Wakes age on the real-time wake clock; t still drives the basin and
        // gust phases, so a paused pond keeps its base waves frozen while the
        // click/footfall ring still spreads and then settles.
        float age=f.optics.x-mark.z;
        if(mark.w<=0.f || age<=0.f || age>=2.7f)continue;
        float4 prev=f.wakes[(k+11)%12];
        float2 stepVec=mark.xy-prev.xy;
        float dt=mark.z-prev.z, stride=length(stepVec);
        float drive=0.f;
        if(mark.w<.255f && prev.w>0.f && prev.w<.255f &&
           dt>.035f && dt<1.12f && stride<1.18f)
            drive=smoothstep(.04f,.34f,stride)*(1.f-smoothstep(.69f,1.12f,dt));
        float2 heading=stepVec/max(.01f,stride);
        float2 foot=mark.xy+float2(-heading.y,heading.x)*drive*((k&1) ? .046f:-.046f);
        float2 delta=p-foot-heading*(drive*.117f*(1.f-exp(-age*5.72f)));
        float stretch=.423f*drive*exp(-3.43f*age);
        float2 diff=delta-heading*(stretch*dot(delta,heading));
        float r=length(diff);
        if(r>1.13f*age+1.08f)continue;
        float power=mark.w*smoothstep(0.f,.048f,age)*(1.f-smoothstep(2.28f,2.7f,age));
        float2 offset=r-float2(1.13,.695)*age;
        float2 rate=float2(31,47), damping=float2(5,7.1);
        float2 env=float2(1,.38)*exp(-abs(offset)*damping-age*float2(.99,1.73));
        float2 phase=rate*offset;
        float2 disp=env*float2(-sin(phase.x),cos(phase.y))/rate;
        float crater=-.075f*exp(-r*r/.011f-age*9.f)*sin(26.f*age);
        field.h+=power*(disp.x+disp.y+crater);
        float2 grad=env*float2(cos(phase.x),sin(phase.y))+sign(offset)*damping*disp;
        float2 direction=(diff-heading*(stretch*dot(diff,heading)))/max(.015f,r);
        field.slope+=direction*(power*(grad.x+grad.y+2.f*r/.011f*crater));
        field.strain+=power*(abs(grad.x)+abs(grad.y));
        field.aeration+=power*exp(-age*5.4f-abs(r-.56f*age)*14.f);

        // Cross-fade both image sources in a corner. The western weir
        // remains open. The sum of their amplitudes stays below .37.
        float endDist=min(foot.y,8.76f-foot.y);
        float bankDist=(8.25f-foot.x-.49f*foot.y)*bank.x;
        float share=smoothstep(-.31f,.31f,endDist-bankDist);
        waveWakeReturn(field,p-foot,bank,max(0.f,bankDist),age,power*share);
        waveWakeReturn(field,p-foot,float2(0,sign(foot.y-4.38f)),
                       max(0.f,endDist),age,power*(1.f-share));
    }
    // Taper against paving, including the derivative of the taper itself.
    float lane=max(0.f,st.x*bank.x);
    float3 rate=float3(4.5f,7.5f,7.5f);
    float3 u=saturate(float3(lane,across,along)*rate);
    float3 v=u*u*(3.f-2.f*u);
    float3 dv=6.f*rate*u*(1.f-u);
    float rim=v.x*v.y*v.z;
    float2 grad=bank*((dv.x*v.y-v.x*dv.y)*v.z)-end*(v.x*v.y*dv.z);
    field.slope=field.slope*rim-field.h*grad;
    // Capillary rise responds to each incoming crest, but stays below
    // the coping. The meniscus vanishes where the stone meets the weir.
    float climb=.00075f+clamp(field.h*.093f,-.00050f,.00055f);
    field.h*=rim;
    float2 meniscus=max(float2(0),1.f-float2(across,along)*22.f);
    float2 wet=meniscus*meniscus;
    float line=wet.x+wet.y-wet.x*wet.y;
    field.h+=climb*v.x*line;
    field.slope-=climb*(bank*(dv.x*line+44.f*v.x*meniscus.x*(1.f-wet.y))+
                        end*(44.f*v.x*meniscus.y*(1.f-wet.x)));
    // A shallow sheet falls over the glass. Roll the last few centimetres
    // down to its lip and include that derivative in both optical paths.
    // lane is negative west of the overflow edge; clamp the exponent so the
    // sheet depth cannot grow without bound for crown vertices over the lip.
    float sheet=exp(-max(0.f,lane)*25.6f);
    float drop=.00086f*sheet*(.83f+.23f*saturate(gust));
    field.h-=drop;
    field.slope-=bank*(25.6f*drop);
    return field;
}
// Shared by the mesh and ballistic crown particles, including reflected
// wake packets. The compiler removes slopes on the height-only path.
inline float poolLocalHeight(float2 xz,constant Frame &f) { return wavePoolAt(xz,f).h; }

inline float2 waveWestUV(float3 d) {
    float v=.596f+asin(clamp(d.y,-1.f,1.f))*.914f;
    return float2(.49f+atan2(-d.z,-d.x)*.485f,v);
}
inline float waveMargin(float2 uv,float2 band){
    float2 m=smoothstep(0.f,band,min(uv,1.f-uv));
    return m.x*m.y;
}

// Trace inside the actual sheared pool footprint. Each of the six depth
// intervals has three inward steps and one common glass wall. The first
// intersection is a tread, a riser, or the transparent return at the weir.
// xy = material position, z = depth, w = tread 1 / riser 0 / glass -1.
inline float4 waveBasinHit(float3 origin,float3 ray) {
    float2 slope=waveBasin(ray.xz)/max(.01f,-ray.y);
    float2 start=waveBasin(origin.xz)+origin.y*slope;
    float2 positive=step(0.f,slope);
    float2 inverse=(2.f*positive-1.f)/max(1.e-6f,abs(slope));
    float2 st=start;
    float depth=0.f,face=1.f;
    for(int levelIndex=0;levelIndex<6;levelIndex++){
        depth=.19f*float(levelIndex+1);
        if(depth < -origin.y)continue; // reflected ray starting below a tread
        float inset=.325f*float(levelIndex);
        float2 limit=mix(float2(0,inset),float2(8.25f,8.76f)-inset,positive);
        float2 wall=(limit-start)*inverse;
        float nearWall=min(wall.x,wall.y);
        if(nearWall<depth){
            depth=max(max(0.f,-origin.y),nearWall);
            st=start+slope*depth;
            face=0.f;
            if(wall.x<wall.y){
                st=float2(st.y,depth);
                if(slope.x<0.f)face=-1.f;
            }else st.y=depth;
            break;
        }
        st=start+slope*depth;
        if(waveSide(st)<inset+.325f)break;
    }
    return float4(st,depth,face);
}
// Gravity-capillary waves share a phase field between the surface normal
// and the light arriving on the treads. Their axes stay in world space
// when the wind turns. Drift bends wavefronts and transports the fine film.
// Wavelengths 7.3 to 19.7 cm, with omega² = g k + (sigma / rho) k³.
constant float4 waveRippleX=float4(18.2,-11.8,-36.74,3.65);
constant float4 waveRippleZ=float4(-26.1,-39.4,-50.85,-86.1);
inline float4 waveRipplePhase(float2 p,float2 warp,constant Frame &f) {
    float2 q=p-.116f*f.door.zw;
    float2 turn=float2(noise2(q*1.17f),noise2(q*2.36f+float2(3.5,-1.6)))-.5f;
    p+=float2(.096,.158)*turn+float2(.008,.013)*warp;
    return p.x*waveRippleX+p.y*waveRippleZ-float4(17.734,20.212,25.167,29.866)*f.eye.w;
}
inline float4 waveRippleAmplitude(float energy,float2 wind) {
    float4 alignment=(waveRippleX*wind.x+waveRippleZ*wind.y)*float4(.03143,.02431,.01594,.01160);
    return float4(.000302,.000357,.000217,.000118)*energy*(.959f+.182f*alignment);
}
// Ring and capillary slopes use the same saturation when they reach the
// reflection or the refraction below.
inline float2 waveRainSlope(float4 field,float amplitude) {
    return field.xy*(amplitude/(1.f+.91f*length(field.xy)));
}
// The wave field is shared with the reflection above: warp, phase, the
// actual refracted slope and the footprint all come from the same samples,
// so caustics and highlights on one ripple stay registered as the view
// lowers.
inline float waveFocus(float2 receiver,float depth,float4 amplitude,float2 warp,
                       float3 ray,constant Frame &f) {
    if(f.lens.y<.5f)return 1.f;
    // Back-project through the water at the refracted angle of the sky
    // opening. Estimate flux from the area change of this bundle of rays.
    float2 sink=ray.xz/max(.28f,-ray.y);
    float2 source=receiver+sink*(1.125f*depth);
    float4 phase=waveRipplePhase(source,warp,f);
    float4 resolved=1.f-smoothstep(.56f,2.16f,fwidth(phase));
    float4 curvature=sin(phase)*resolved*amplitude*(depth*.9f);
    float xx=1.f+dot(curvature,waveRippleX*waveRippleX);
    float zz=1.f+dot(curvature,waveRippleZ*waveRippleZ);
    float xz=dot(curvature,waveRippleX*waveRippleZ);
    float area=xx*zz-xz*xz;
    // Integrate over a finite light source. Dense cloud and heavy rain
    // soften the focus; a clear sky keeps both the contrast and the sharp
    // caustic network.
    float clear=1.f-saturate(.74f*f.environment.x+.24f*f.climate.x);
    float density=clamp(1.03923f*rsqrt(area*area+mix(.19f,.075f,clear))-1.f,-.62f,1.5f);
    float direct=.10f+.34f*clear;
    return 1.f+direct*density;
}
// Effective RGB extinction in inverse metres for the filtered basin.
// Red falls faster than blue while the warm tread lights still carry
// through the 57 cm of water above their lenses.
constant float3 waveAbsorption=float3(.602,.196,.157);

inline float3 waveBasinRadiance(float3 entry,float3 ray,float4 amplitude,float2 warp,float3 daylight,
                               constant Frame &f,texture2d<float> ocean) {
    float4 first=waveBasinHit(entry,ray),hit=first;
    float secant=1.f/max(.4f,-ray.y);
    float glassPath=max(0.f,entry.y+first.z)*secant;
    if(first.w<0.f){
        // Below the critical angle the underwater pane shows the adjoining
        // tread through total internal reflection, with its full light path.
        float3 contact=entry+ray*glassPath+wavePaneN*.00017f;
        hit=waveBasinHit(contact,reflect(ray,wavePaneN));
    }
    float2 st=hit.xy;
    float depth=hit.z,top=saturate(hit.w);
    float path=max(0.f,depth+entry.y)*secant;
    // Two-millimetre joints and shallow bevels disappear gradually as
    // ripples refract many neighbouring tiles into one screen sample.
    float2 grid=st/float2(.109,.095);
    float2 width=min(fwidth(grid),1.f);
    float2 joint=.5f-abs(fract(grid)-.5f);
    float2 mortar=(1.f-smoothstep(0.f,.012f+width,joint))*.012f/(.012f+.56f*width);
    float grout=max(mortar.x,mortar.y);
    float detail=1.f-smoothstep(.27f,1.f,max(width.x,width.y));
    float back=fract(max(0.f,waveSide(st))/.325f);
    float seam=.325f*(.5f-abs(back-.5f));
    float stair=1.f-smoothstep(.951f,1.14f,depth);
    float bevel=(1.f-smoothstep(.002f,.026f,seam))*stair*top;
    // Forward scattering lowers contrast between adjacent tiles at depth.
    float tile=mix(.5f,hash21(floor(grid)),detail/(1.f+.29f*path*path));
    // The mineral mottling is a sub-tile signal. Fade it toward its mean with
    // the same path blur that averages the tile hash, so deep treads do not
    // alias while the shallow pattern keeps its contrast.
    float mottle=detail/(1.f+.29f*path*path);
    float mineral=mix(.5f,noise2(st*6.9f+.13f*tile),mottle);
    float2 receiver=float2(st.x-.49f*st.y,st.y);
    float focus=mix(1.f,waveFocus(receiver,depth,amplitude,warp,ray,f),top);
    float3 ceramic=mix(float3(.077,.219,.235),float3(.156,.317,.342),tile);
    ceramic*=(.852f+.296f*mineral)*(.542f+.458f*top)*(1.f-.39f*grout+.112f*bevel);

    // Flush bronze luminaires illuminate the entry treads. Direct lamp
    // emission crosses the water once, while daylight attenuates both ways.
    // Project onto the line of fixtures and undo the tile shear, so the
    // aperture is circular in metres even on the diagonal staircase.
    float projected=st.y-(.49f/(1.f+.49f*.49f))*(st.x-7.43f);
    float row=clamp(floor((projected+.075f)/1.79f),0.f,4.f);
    float2 toLamp=st-float2(7.43f,.82f+row*1.79f);
    toLamp.x-=.49f*toLamp.y;
    // Per-lamp variation keeps the five fixtures on their installed line
    // while their lenses, halos and brightness stop reading as copies.
    float lampSeed=hash21(float2(row*1.37f+2.41f,7.43f));
    float lampVar=lampSeed*2.f-1.f;
    float lampPower=.87f+.27f*hash21(float2(row*.71f+5.13f,1.93f));
    float lampSize=1.f+.15f*lampVar;
    float r2=dot(toLamp,toLamp);
    float ledWidth=clamp(.44f*length(fwidth(toLamp))+.007f,.008f,.036f);
    float lamp=0.f;
    if(top>0.f){
        // Fade the fringe where the tread meets a riser. The row sits 0.15 m
        // inside the step band; the halo now softens into the step instead of
        // being clipped by the binary tread flag.
        float levelIdx=clamp(floor(depth/.19f+.001f)-1.f,0.f,5.f);
        float sideDist=waveSide(st);
        float bandLo=.325f*levelIdx;
        float bandHi=levelIdx>=5.f?1.e3f:bandLo+.325f;
        float edgeFade=smoothstep(0.f,.065f,min(sideDist-bandLo,bandHi-sideDist));
        // Outside this radius the halos contribute less than 2e-9.
        if(r2<4.f){
            // The apparent glow edge is displaced by the same ripples that
            // move the refracted ray; the fixture itself stays on its line.
            float2 toLampGlow=toLamp+ray.xz*.012f+float2(.0016f,.0011f)*
                float2(sin(st.y*29.f+f.eye.w*2.3f+row*1.9f),
                       cos(st.x*33.f-f.eye.w*1.9f+row*2.7f));
            float glowR2=dot(toLampGlow,toLampGlow);
            float radius=sqrt(r2);
            float lensRadius=radius/lampSize;
            float trim=1.f-smoothstep(.057f-ledWidth,.057f+ledWidth,lensRadius);
            float glass=1.f-smoothstep(.033f-ledWidth,.033f+ledWidth,lensRadius);
            float bevelLight=1.f-smoothstep(.002f,.006f+ledWidth,abs(lensRadius-.048f));
            float glint=bevelLight*saturate(.5f+20.f*dot(toLamp,ray.xz));
            ceramic=mix(ceramic,float3(.24,.146,.052)*(1.f+.71f*glint),trim);
            float lens=1.f-smoothstep(.006f,.036f+ledWidth,lensRadius);
            float halo=(.025f*exp(-(4.55f+.55f*lampVar)*glowR2)
                       +.116f*exp(-(48.f+6.f*lampVar)*glowR2))*(.85f+.30f*lampSeed);
            lamp=(halo+(.47f+.75f*lens)*glass*lampPower)*edgeFade;
        }
        // No fixture exists at the shallow entry corner. The entry treads are
        // lit by the row's own halos (the first lamp is 0.63 m away), so the
        // former endLight hotspot is gone rather than replaced by another
        // free-floating warm patch.
    }
    // Cosine-weighted sky rays refract into a cone with mean secant
    // 2 / (1 + sqrt(1 - eta²)) = 1.20. The view uses its actual length.
    float3 viewT=exp(-waveAbsorption*path);
    float3 skyT=exp(-waveAbsorption*(1.20f*depth));
    // In-scattered body light grows with the optical path. Slightly stronger
    // green/blue scatter keeps the deep end teal instead of black while the
    // shallow treads stay dominated by the tile pattern.
    float3 scatter=float3(.007,.052,.062);
    // Diffuse light falls into the corner between the riser and tread.
    float relief=1.f-.48f*stair*top*(1.f-smoothstep(.0f,.47f,back));
    // The uphill flight starts at z=8.96. Approximate its planted edge
    // as a low wall in the diffuse sky integral above the receiver.
    float run=8.96f-entry.z, rise=.70f+depth;
    float openSky=.5f+.5f*run*rsqrt(run*run+rise*rise);
    float3 light=(viewT*skyT*linearize(ceramic)*(relief*focus)+(1.f-viewT)*scatter)*(openSky*daylight);
    // Caustics also modulate the warm underwater light, so the glowing
    // edges breathe with the waves instead of staying perfectly even.
    light+=warmLED*(lamp*f.climate.w*(.74f+.26f*focus))*viewT;
    if(first.w<0.f){
        float cosine=-dot(ray,wavePaneN);
        float pass=smoothstep(.6615f,.726f,cosine);
        float3 outside=float3(.049,.154,.177);
        if(pass>0.f){
            float3 escaped=refract(ray,wavePaneN,1.333f);
            float2 west=waveWestUV(escaped);
            float ripple=noise2(first.xy*float2(9,27)+float2(-.64,.82)*f.eye.w);
            float2 offset=float2(.006,-.013)*(ripple-.5f);
            float3 breakers=ocean.sample(clampFilter,west+offset,level(.7f)).rgb;
            outside=mix(outside,breakers,waveMargin(west,float2(.095,.079))*.87f);
        }
        float3 transmitted=linearize(outside)*exp(-waveAbsorption*glassPath)*daylight;
        float lap=abs(fract(first.x*(7.f/8.76f)+.5f)-.5f)*(8.76f/7.f);
        float seal=(1.f-smoothstep(.002f,.005f,lap))*.33f;
        float edge=1.f-smoothstep(.003f,.012f,abs(first.y-.041f));
        light=mix(light*float3(.69,.89,.95),transmitted,pass*.95f);
        light+=float3(.002,.014,.018)*(.67f+.33f*pass)*daylight;
        light=light*(1.f-seal)+float3(.011,.027,.032)*edge*daylight;
    }
    return light;
}

// The two front coves in residence.js have 29 x 34 mm diffusers. One
// reflected ray per pixel can skip right over a diffuser even when the
// underlying wave is resolved. Filter the slope component normal to the
// strip for capillary waves and for the much steeper rain rings. The traced
// ray still determines visibility, while the lobe coverage in the deferred
// pass carries the energy of the sub-pixel reflection.
inline float2 waveCapillaries(float3 world,float3 view,float4 amplitude,float2 warp,
                              float2 tail,float2 rain,constant Frame &f) {
    float4 phase=waveRipplePhase(world.xz,warp,f);
    float4 width=fwidth(phase);
    float4 slope=cos(phase)*amplitude*(1.f-smoothstep(.74f,2.54f,width));
    float2 ripple=tail+rain+float2(dot(slope,waveRippleX),dot(slope,waveRippleZ));
    if(view.z<=.16f || f.climate.w<=0.f)return ripple;

    // Project the mean mirror ray to the cove plane, in angular units.
    // A soft envelope includes the excursions of the large waves without
    // opening or closing the filter on each individual capillary crest.
    float reach=world.z+11.622f;
    float inv=view.z/reach;
    float x=world.x*inv-view.x;
    float y=world.y*inv+view.y;
    float lower=max(abs(y-3.933f*inv),.77f*inv-x);
    float upper=max(abs(y-7.413f*inv),6.52f*inv-x);
    float miss=max(min(lower,upper),x-15.29f*inv);
    // Rain rings sweep several times farther up the wall than the capillary
    // field, so the envelope is widened. Outside it the ring slopes pass
    // through untouched and keep their full distortion.
    if(miss>=.200f)return ripple;

    // Linearise the reflected height at the diffuser with respect to
    // slope, then compare each wave's angular sweep to its projected size.
    float2 axis=float2(view.x,view.z+view.y*view.y/view.z);
    float size=.029f*view.z+.034f*abs(view.y);
    float4 projected=waveRippleX*axis.x+waveRippleZ*axis.y;
    // Twice the normal rotation, averaged over a pixel and a sinusoidal
    // crest, in units of the lamp's half-width: 4 / sqrt(12 * 2).
    float4 ratio=projected*amplitude*width*(.81649658f*reach/size);
    float4 keep=rsqrt(1.f+ratio*ratio);
    float tailLoss=.83f*(1.f-dot(keep,float4(.25f)));
    float lost=dot(slope*(1.f-keep),projected)+tailLoss*dot(tail,axis);
    // A ring slope is several times the capillary amplitude. Hold its
    // cross-strip component within half a diffuser width so a single mirror
    // sample cannot be swept onto or off the strip; the interleaved ring
    // energy is integrated by the rough coverage instead.
    float rainAlong=dot(rain,axis);
    float rainRatio=rainAlong*(2.f*reach/size);
    // b12 plan: let the ring axial slope keep ~2x more of the strip width
    // (residual ~0.5 -> ~1.1 widths) so ring arcs still modulate the cove
    // mirror; coverage .07 keeps the narrow warm emitters integrated.
    float rainKeep=max(rsqrt(1.f+rainRatio*rainRatio),.18f);
    float rainLost=rainAlong*(1.f-rainKeep);
    // Split the envelopes: capillary waves and the drifting tail keep their
    // original .128 band so the mirror's centre stripe is not flattened; the
    // much wider ring band (.200) only filters the ring slope it was added
    // for. Both fade with lamplight and carry the same .054/.070 onset.
    float blendCap=(1.f-smoothstep(.054f,.128f,miss))*smoothstep(0.f,.22f,f.climate.w);
    float blendRing=(1.f-smoothstep(.070f,.160f,miss))*smoothstep(0.f,.22f,f.climate.w);
    return ripple-axis*((lost*blendCap+rainLost*blendRing)/dot(axis,axis));
}
inline void waveFinishPool(thread Surface &s,VertexOut i,constant Frame &f,
                            texture2d<float> ocean,texture2d<float> micro) {
    float2 p=i.w.xz, st=waveBasin(p);
    float t=f.eye.w, wind=f.climate.y, rain=f.climate.x;
    float footprint=length(fwidth(p));
    float side=min((8.25f-st.x)*wavePaneN.x,min(st.y,8.76f-st.y));
    float lane=st.x*wavePaneN.x;
    float rim=smoothstep(0.f,.16f,min(side,lane));
    float gust=weatherGust(t-.14f,i.w,f.weather.xy);
    float energy=min(1.55f,.055f+.162f*rain+wind*(.75f+.46f*gust));
    float4 amplitude=waveRippleAmplitude(energy,f.weather.xy);
    float4 fine=micro.sample(repeatFilter,p*.192f-f.door.zw*.039f);
    float2 warp=fine.xy-.5f;
    float2 tail=micro.sample(repeatFilter,p*.113f-f.door.zw*.027f,bias(.95f)).yx-.5f;
    float3 V=safeUnit(f.eye.xyz-i.w);
    float2 base=i.n.xz/max(.2f,i.n.y);
    float4 ringField=f.climate.x>0.f?i.fx:float4(0.f);
    // The atlas carries no surface type, so a ring centred on the deck can
    // bleed onto the pool. Fade the ring slope and its variance over the same
    // 26 cm band the paving receiver uses, leaving capillary waves untouched.
    float ringEdge=smoothstep(.02f,.26f,min(side,lane));
    float2 ringSlope=waveRainSlope(ringField,.48f)*ringEdge;
    float2 shortWaves=waveCapillaries(i.w,V,amplitude,warp,.015f*tail*wind,ringSlope,f);
    float2 slope=base+shortWaves*rim;
    // Only the lip and the three wet contact lines need the two noise
    // fields shared with the exterior pane. The return channels remain
    // attached to the coping while the sheet runs towards the drop.
    float edge=0.f;
    if(lane<.07f || side<.031f){
        float along=(p.y-.49f*p.x)*wavePaneN.x;
        float stream=noise2(float2(along*28.f,lane*5.7f+t*.91f));
        float blur=min(.014f,footprint);
        if(lane<.07f){
            float spill=1.f-smoothstep(0.f,.07f,lane);
            slope-=wavePaneN.xz*spill*(.012f+.031f*stream);
            float run=noise2(float2(along*103.f,lane*17.f+t*2.71f));
            float bead=(1.f-smoothstep(.007f,.026f+blur,lane))*.016f/(.016f+.27f*footprint);
            float contrast=1.f-smoothstep(.004f,.016f,footprint);
            edge=spill*(.14f+.37f*stream+.31f*fine.b)+bead*(.90f+1.12f*(run-.5f)*contrast);
        }
        // Conserve coverage when the climbing line is subpixel.
        float width=.004f+.007f*saturate(i.w.y*574.f+.21f*(stream-.5f));
        edge+=.27f*(1.f-smoothstep(width,width+.005f+blur,side))*width/(width+.27f*footprint);
    }

    // The normal carries the basin waves, the filtered capillary field and
    // the filtered rain rings. Both the traced reflection and the basin
    // refraction use it, so the two paths stay on the same wave.
    float3 N=safeUnit(float3(slope.x,1,slope.y));
    N=safeUnit(N+V*max(0.f,.002f-dot(N,V)));
    float3 bend=refract(-V,N,1.f/1.333f);
    float3 daylight=f.climate.z*f.skyTint.rgb+coldSun*(1.65f*f.air.x);
    float3 c=waveBasinRadiance(i.w,bend,amplitude,warp,daylight,f,ocean);
    c*=.68f+.32f*smoothstep(0.f,.234f,side);
    float bubbles=saturate(i.aux.x*(.65f+1.54f*fine.a)+.023f*i.aux.y);
    c=mix(c,float3(.42,.63,.71)*daylight,bubbles);
    c+=float3(.072,.116,.142)*edge*daylight;
    // Pre-integrate the narrow warm emitters (cove diffusers and lamp
    // bulbs) over the rough reflection lobe. The pixel footprint of the
    // reflected ray -- resolved ring and capillary gradients plus residual
    // roughness -- is compared with the projected diffuser width. The
    // deferred pass weights the emitter radiance by this coverage, turning
    // single-pixel hits into soft, intermittent arcs.
    float unresolved=sqrt(max(ringField.z-dot(ringField.xy,ringField.xy),0.f))*smoothstep(0.f,.5f,rain)*ringEdge;
    float rough=clamp(.033f+.017f*wind+.014f*rain+.036f*smoothstep(.005f,.048f,footprint)
                      +.17f*bubbles+.039f*i.aux.y,.033f,.41f);
    float roughLobe=min(.88f,rough+.31f*unresolved);
    float reach=max(2.f,i.w.z+11.622f);
    float emitterSize=max(.045f,.029f*max(0.f,V.z)+.034f*abs(V.y));
    float fineStep=length(fwidth(base+shortWaves*rim))+length(fwidth(ringSlope))*rim;
    float sweep=2.f*reach/emitterSize*(fineStep+roughLobe*roughLobe);
    float coverage=clamp(1.f/(1.f+.16f*sweep),.07f,1.f);
    s.normal=N;
    s.rough=rough;
    s.emission=c;
    s.ao=1.f-.68f*bubbles;
    // Pool properties: emission alpha is freed from the glass coat and
    // carries the ring-lip glint to the deferred reflection; transmission
    // carries the covered fraction of narrow emitters. Both are consumed by
    // the group 8 branch in Light.metal.
    s.coat=0.f;
    s.transmission=coverage;
}
