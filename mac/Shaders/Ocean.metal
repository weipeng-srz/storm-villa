// Crossing gravity-wave trains, from long swell to wind seas.
// The last column modulates the response to local wind independently so
// that a calm interval never stops the deep-water swell.
struct waveBand {
    float2 dir;
    float k,omega,amplitude,phase,chop,response;
};
constant float2 waveTrade=float2(.902f,-.431f);
constant float waveReferenceSpeed=2.45f*.92f;
constant waveBand waveBands[11]={
    {float2(0.837004,0.547197),.16622183f,1.27696366f,0.835f,1.291f,.936f,.18f},
    {float2(0.527572,-0.849511),.24543693f,1.55168819f,0.523f,3.804f,.891f,.25f},
    {float2(0.97803,0.20846),.32724923f,1.79173519f,0.35f,5.431f,.842f,.45f},
    {float2(0.952334,-0.305059),.53702439f,2.29525799f,0.225f,.596f,.754f,.59f},
    {float2(0.490246,0.871584),.74799825f,2.70884899f,0.171f,5.642f,.713f,.63f},
    {float2(0.189641,0.981853),1.08330781f,3.25994626f,0.111f,.773f,.616f,.66f},
    {float2(0.971338,-0.237703),1.39626340f,3.70099230f,0.073f,3.262f,.492f,.73f},
    {float2(0.659983,0.75128),2.02683397f,4.45906282f,0.048f,1.185f,.48f,.74f},
    {float2(0.919102,-0.394019),.128228f,1.121564f,0.532f,2.376f,.703f,.29f},
    {float2(0.015796,0.999875),.20737f,1.42629f,0.391f,4.311f,.814f,.51f},
    {float2(-.6243,-.781182),.4435f,2.08583f,0.183f,2.226f,.711f,.63f}
};
// A sheltered residual swell survives a lull. At the reference sea state
// this is exactly one. Limit steepness at the storm end of the control.
inline float waveAmplitude(constant Frame &f){
    float sea=clamp(f.environment.y,0.f,2.f);
    return .1f+.90f*sea/(.60f+.40f*sea);
}
inline float waveAeration(float amplitude){
    // The reference sea state sits below saturation so the swell control
    // still separates calm water, wind sea and storm surf.
    return smoothstep(.14f,1.30f,amplitude)+.22f*max(0.f,amplitude-1.f);
}
inline float waveSmoothSlope(float a,float b,float x){
    float t=saturate((x-a)/(b-a));
    return 6.f*t*(1.f-t)/(b-a);
}

// The cloud slit is fixed in the sky. Integrate the unresolved reflection
// across the angular spread of a family of wind-roughened wave facets.
// Facing the opposite way must never produce a second bright path.
inline float waveSilver(float3 ray,float2 slope,constant Frame &f){
    float2 light=normalize(breakDirection.xz);
    float along=dot(light,ray.xz);
    if(along<.929f || -ray.y>.181f)return 0.f;
    // The cloud opening is narrow in azimuth. Ramp the highlight in with the
    // same slit width so the silver collects under the gap instead of running
    // as a fixed bright strip across the whole western horizon.
    float opening=smoothstep(.952f,.995f,along);
    float2 tangent=float2(-light.y,light.x);
    float depression=-ray.y;
    float mirror=depression-2.f*dot(ray.xz,slope);
    float transverse=dot(ray.xz,tangent)+2.f*depression*dot(tangent,slope);
    float2 deviation=float2(transverse/.045f,(mirror-breakDirection.y)/.066f);
    float visible=smoothstep(.001f,.014f,depression)*(1.f-smoothstep(.042f,.081f,depression));
    return exp(-dot(deviation,deviation))*visible*opening*skyBreakPower(f);
}

// At grazing angles an individual pixel spans tens of metres. Blend the
// two longest gravity waves into the subpixel average of travelling groups.
// horizonLight expects display values and linearizes the result once.
inline float3 farSea(float3 background,float3 dir,float2 coast,float2 west,
                     constant Frame &f,bool full){
    float below=-dir.y;
    if(below<=.0002f || below>=.079f || dir.x>-.02f)return background;
    float extent=smoothstep(.0002f,.009f,below)*(1.f-smoothstep(.047f,.079f,below));
    float edge=.443f-.127f*smoothstep(.61f,.722f,coast.y);
    float headland=smoothstep(.021f,.079f,edge-coast.x);
    float sector=skyMask(west,float2(.086,.05));
    sector=mix(sector,headland,smoothstep(.0f,.113f,coast.x)*smoothstep(.36f,.52f,coast.y));
    extent*=sector*smoothstep(.014f,.167f,-dir.x);
    if(extent<.001f)return background;
    float t=f.eye.w;
    float range=clamp(26.f+f.eye.y,21.f,36.f)/max(.002f,below);
    float2 p=f.eye.xz+dir.xz*range;
    float footprint=range/(max(.002f,below)*max(540.f,.94f*f.viewport.y));
    float2 phase=float2(dot(p,waveBands[0].dir),dot(p,waveBands[8].dir))*
                 float2(waveBands[0].k,waveBands[8].k)-
                 t*float2(waveBands[0].omega,waveBands[8].omega)+float2(waveBands[0].phase,waveBands[8].phase);
    // World-anchored far-field groups. An angular cell slid like a sky box
    // when the camera moved; these coordinates travel with the band 0 group
    // speed instead, so the band tracks the same crests as the mesh.
    float2 bearing=normalize(dir.xz);
    float2 along=float2(dot(p,waveBands[0].dir),dot(p,float2(-waveBands[0].dir.y,waveBands[0].dir.x)));
    float2 cell=along*float2(.031f,.049f);
    float amplitude=waveAmplitude(f);
    float windLimit=clamp(f.climate.y,0.f,1.5f);
    // Group-speed flow plus a slow cross-wind drift, in world metres per
    // second, so the noise cells travel with the same groups as the mesh.
    float2 flow=waveBands[0].dir*(.5f*waveBands[0].omega/waveBands[0].k)
               +float2(.42f,-.17f)*clamp(f.climate.y,0.f,1.5f);
    float2 flowAlong=float2(dot(flow,waveBands[0].dir),dot(flow,float2(-waveBands[0].dir.y,waveBands[0].dir.x)));
    float2 advected=cell-flowAlong*float2(.031f,.049f)*t;
    float group=noise2(advected*float2(.42f,.67f)+float2(.021f,-.004f)*f.lens.w);
    float wind=noise2(advected+float2(.71f,-.41f)*group);
    float fold=noise2(advected*float2(2.31f,1.77f)+float2(3.1f,-1.7f)+1.49f*group);
    // Share the mesh's two longest trains: same world position, phase and
    // slope. Close to the join the resolved swell drives the crest and tilt;
    // toward the horizon its subpixel pattern hands over to the average.
    float longVis=1.f-smoothstep(18.f,70.f,footprint);
    float hn=(sin(phase.x)+.57f*sin(phase.y))/1.57f;
    float2 gLong=waveBands[0].k*waveBands[0].dir*cos(phase.x)
                +.57f*waveBands[8].k*waveBands[8].dir*cos(phase.y);
    float crest=wind-.5f+.61f*(fold-.5f)*(1.f-.35f*longVis)+longVis*.38f*hn*amplitude;
    float spray=smoothstep(.400f,.850f,crest+.35f*(group-.5f))*(.49f+.51f*windLimit)*waveAeration(amplitude);
    float detail=full?noise2(advected*float2(5.62f,2.28f)+float2(1.9f,-.6f)+.84f*fold):.5f;
    float h=smoothstep(.003f,.057f,below);
    float mist=clamp(f.environment.z,0.f,2.f)-1.f;
    float contrast=(.18f+.82f*amplitude)*(1.f-.24f*mist);
    // Linear fog endpoints, fitted after the shared 1.16 gain that both this
    // layer (via horizonLight) and the mesh emission carry. At the 700-890 m
    // hand-off the far fog then matches the mesh channels; the h gradient
    // opens into the horizon glow without a brightness step.
    float3 fog=displaySRGB(mix(float3(.0877f,.1735f,.2610f),float3(.0497f,.1042f,.1604f),
                               saturate(h*(1.f-.25f*mist))));
    float3 colour=fog*(1.f+contrast*(.226f*crest+.124f*(group-.5f)+.105f*(detail-.5f)));
    colour+=float3(.119,.14,.162)*spray;
    float2 tilt=bearing*(.108f*crest+.041f*(detail-.5f)+.026f*(group-.5f))*(1.f-.55f*longVis)
              -gLong*(.315f*longVis);
    float glint=waveSilver(dir,tilt*amplitude,f)*(.292f+1.02f*fold+.478f*detail)*(1.f-.28f*mist);
    colour=displaySRGB(linearize(colour)+float3(.568,.583,.606)*glint);
    return mix(background,colour,extent);
}

inline float2 waveBayUV(float3 d);
inline float waveShoreGap(float2 uv);
// Bathymetry is attached to the actual fan, never to the live camera.
// The cove is registered once in metres against the beach bearing. Curved
// contours slow and turn incoming crests on the shallow inner shelf.
inline float waveCoastDistance(float2 p) {
    float2 ref=p-float2(5.59,14.03);
    float along=dot(ref,float2(-.37,-.92903175));
    float2 uv=waveBayUV(float3(ref.x,-31.4f,ref.y));
    float bay=saturate(waveShoreGap(uv))*max(0.f,along)*1.63f;
    float west=max(0.f,-p.x-25.f);
    return mix(west,bay,smoothstep(34.f,90.f,along));
}
// Compact submerged shoulders in world metres, registered to the basalt
// visible at each side of the cape. Return the gradient and height of the
// same smooth shoal so normals, wave fronts and curling foam stay together.
inline float3 waveReef(float2 p,float2 centre,float radius){
    float2 q=(p-centre)/radius;
    float w=saturate(1.f-dot(q,q));
    return float3((-4.f/radius)*q*w,w*w);
}
inline float3 waveReefs(float2 p){
    if(p.x < -65.f || p.x > -21.f || p.y < -56.f || p.y > 37.f)return 0.f;
    float3 reef=waveReef(p,float2(-51.1f,-36.4f),6.1f)
               +waveReef(p,float2(-52.8f,-43.3f),5.8f)
               +waveReef(p,float2(-56.3f,-47.4f),5.3f);
    reef+=waveReef(p,float2(-47.9f,-23.8f),5.9f)
         +waveReef(p,float2(-44.0f,-1.1f),7.2f)
         +waveReef(p,float2(-40.3f,-4.4f),5.1f)
         +waveReef(p,float2(-29.1f,27.9f),7.6f);
    return reef;
}
inline void waveSwell(thread VertexOut &i,constant Frame &f) {
    float2 p=i.local.xz;
    float t=f.eye.w, wind=clamp(f.climate.y,0.f,1.5f);
    float depth=waveCoastDistance(p);
    // Bathymetry gradient, shared by every band. A 7 cm central difference
    // keeps the analytic normal consistent with the displaced surface at
    // the shelf steps and the bay fold where the depth function has kinks.
    float probe=.035f;
    float2 depthGrad=float2(waveCoastDistance(p+float2(probe,0.f))-waveCoastDistance(p-float2(probe,0.f)),
                            waveCoastDistance(p+float2(0.f,probe))-waveCoastDistance(p-float2(0.f,probe)))/(2.f*probe);
    float shelf=1.f-smoothstep(12.f,128.f,depth);
    float beach=1.f-smoothstep(0.f,44.f,depth);
    float slope=smoothstep(1.f,19.f,depth);
    float shoaling=1.f-smoothstep(14.f,47.f,depth);
    float2 dShelf=-waveSmoothSlope(12.f,128.f,depth)*depthGrad;
    float2 dShoaling=-waveSmoothSlope(14.f,47.f,depth)*depthGrad;
    float2 dSlope=waveSmoothSlope(1.f,19.f,depth)*depthGrad;
    float depthGain=(.916f+.113f*shelf+.174f*shoaling)*(.319f+.681f*slope);
    float2 dDepthGain=(.113f*dShelf+.174f*dShoaling)*(.319f+.681f*slope)
                      +(.916f+.113f*shelf+.174f*shoaling)*(.681f*dSlope);
    // Gusts cross the short wind waves and spray first. A coherent patch
    // of long-period swell passes through them without changing heading.
    float2 air=f.weather.xy;
    float amplitude=waveAmplitude(f);
    float gust=mix(weatherGust(t-2.09f,i.local,air),weatherGust(t-.81f,i.local,air),.69f);
    float2 gustGrad=mix(weatherGustGrad(t-2.09f,i.local,air),weatherGustGrad(t-.81f,i.local,air),.69f);
    float3 reef=waveReefs(p);
    // Only the short trains are carried by changes in wind travel. An
    // integrated vector keeps their phase continuous when the wind turns.
    float2 windShift=(f.door.zw-waveTrade*(waveReferenceSpeed*t))*.147f;
    float off=1.f-smoothstep(174.f,485.f,length(p));
    float2 offGrad=-waveSmoothSlope(174.f,485.f,length(p))*p/max(.032f,length(p));
    // A smooth phase advance instead of translating the surface texture.
    float bend=12.6f*exp(-depth*.025f);
    float2 bendGradient=reef.xy-bend*.025f*depthGrad;
    bend+=reef.z;
    float4 ridge=0.f;
    // A spatially varying current disperses otherwise parallel wave trains.
    // Differentiate the cubic interpolation once, then carry its Jacobian
    // through every wavelength so bent crests retain their specular slope.
    float2 advect=p-float2(2.86f,-.49f)*t;
    float2 cell=advect*float2(.043f,.051f);
    float2 base=floor(cell),local=fract(cell);
    float2 ease=local*local*(3.f-2.f*local);
    float2 tangent=6.f*local*(1.f-local)*float2(.043f,.051f);
    float2 a=hash22(base),b=hash22(base+float2(1,0));
    float2 c=hash22(base+float2(0,1)),d=hash22(base+1.f);
    float2 current=mix(mix(a,b,ease.x),mix(c,d,ease.x),ease.y)-.5f;
    float2 slopeX=mix(b-a,d-c,ease.y)*tangent.x;
    float2 slopeZ=mix(c-a,d-b,ease.x)*tangent.y;
    // A second, slower random field at a tighter cell size. It bends and
    // resizes the long-wave groups so the fixed sidebands never repeat as
    // parallel rows; its analytic gradient keeps normals consistent.
    float2 advectPatch=p-float2(1.9f,.7f)*t;
    float2 cellPatch=advectPatch*float2(.027f,.031f);
    float2 basePatch=floor(cellPatch),localPatch=fract(cellPatch);
    float2 easePatch=localPatch*localPatch*(3.f-2.f*localPatch);
    float2 tangentPatch=6.f*localPatch*(1.f-localPatch)*float2(.027f,.031f);
    float2 pa=hash22(basePatch),pb=hash22(basePatch+float2(1,0));
    float2 pc=hash22(basePatch+float2(0,1)),pd=hash22(basePatch+1.f);
    float2 patchVec=mix(mix(pa,pb,easePatch.x),mix(pc,pd,easePatch.x),easePatch.y)-.5f;
    float2 patchSlopeX=mix(pb-pa,pd-pc,easePatch.y)*tangentPatch.x;
    float2 patchSlopeZ=mix(pc-pa,pd-pb,easePatch.x)*tangentPatch.y;
    float patch=patchVec.x+.61f*patchVec.y;
    // patchSlopeX=(dvx/dx,dvz/dx), patchSlopeZ=(dvx/dz,dvz/dz): the scalar
    // patch=vx+.61*vz differentiates to (vx_x+.61*vz_x, vx_z+.61*vz_z), and
    // dot(warp,v) differentiates to (dot(warp,patchSlopeX),dot(warp,patchSlopeZ)).
    float2 patchGrad=float2(patchSlopeX.x+.61f*patchSlopeX.y,patchSlopeZ.x+.61f*patchSlopeZ.y);
    float2 driftP=float2(.041f,-.052f)*p.x+float2(.083f,.039f)*p.y+float2(-.157f,.113f)*t;
    float2 currentSlope;
    float2 currentWarp=sincos(driftP,currentSlope)*float2(2.81,3.29);
    currentSlope*=float2(2.81,3.29);
    float3 dx=float3(1,0,0), dz=float3(0,0,1), movement=0.f;
    float4 previous=0.f;
    float upSpeed=0.f, lip=0.f;
    // Suppress the shortest geometry waves toward the wide end of the fan.
    // Shelf.js samples radius exponentially. Its larger radial spacing
    // bounds the significant frequencies at the outer rings.
    float spacing=.098f+.00808f*length(p-float2(1,7));
    float2 spacingGrad=.00808f*(p-float2(1.f,7.f))/max(.032f,length(p-float2(1.f,7.f)));
    float detail=f.lens.y>.5f?1.f:.68f;
    float qDen=1.f+.67f*max(0.f,amplitude-1.f);
    #pragma clang loop unroll(full)
    for(int j=0;j<11;j++) {
        waveBand b=waveBands[j];
        float visible=1.f-smoothstep(1.13f,3.18f,spacing*b.k/detail);
        if(visible<=0.f)continue;
        float2 d=b.dir, crossDir=float2(-d.y,d.x);
        float along=dot(b.k>.5f?p-windShift:p,d);
        float turn=b.k<.35f?1.f:.69f;
        float2 warp=float2(.28f+.72f*d.y,.67f-.59f*d.y)*turn;
        float2 skew=warp*currentSlope;
        float2 refraction=(d+crossDir*.34f)*(b.k<.35f?7.38f:3.65f);
        // The envelope patch moves the long crests apart in irregular groups.
        // Warp the phase as well, and carry the same derivative into grad.
        float pm=b.k<.35f?1.f:.25f;
        float2 phaseGrad=float2(dot(warp,patchSlopeX),dot(warp,patchSlopeZ));
        float angle=b.k*(along+turn*bend+dot(warp,currentWarp)+dot(refraction,current))
                   +4.0f*pm*dot(warp,patchVec)
                   -b.omega*t+b.phase;
        float2 grad=(d+turn*bendGradient)*b.k;
        // driftP = (.041,-.052)*x + (.083,.039)*y, so d/dx and d/dy are the
        // column combinations below (verified against finite differences).
        grad+=b.k*float2(dot(skew,float2(.041,-.052))+dot(refraction,slopeX),
                         dot(skew,float2(.083,.039))+dot(refraction,slopeZ));
        grad+=4.0f*pm*phaseGrad;
        // Both sidebands move at the group speed. Their oblique interference
        // lets separate, short sections of a front curl and then subside.
        float2 axisA=(crossDir*.851f+d*.327f)*b.k;
        float2 axisB=(crossDir*-.416f+d*.465f)*b.k;
        float2 group=float2(dot(p,axisA),dot(p,axisB))-
                     float2(.1635,.2325)*b.omega*t+b.phase*float2(1,2.31)
                     +float2(2.8f,2.2f)*pm*patch;
        float breadth=b.k<.35f?.427f:.332f;
        float2 strength;
        float2 derivativeAmp=-sincos(group,strength)*float2(breadth,.249f);
        float patchMod=1.f+.12f*pm*patch;
        float baseEnvelope=.81f+breadth*strength.x+.249f*strength.y;
        float envelope=baseEnvelope*patchMod;
        // Differentiate the amplitude too: gust patches, the radial wind
        // fade, the visibility roll-off and the depth weights all move the
        // envelope. Without these terms the analytic normal is 0.6-1.6 deg
        // off on average and up to ~15 deg at individual crests.
        float base=b.amplitude*(1.f+b.response*(wind-1.f))*amplitude;
        float2 dVisible=-waveSmoothSlope(1.13f,3.18f,spacing*b.k/detail)*(b.k/detail)*spacingGrad;
        float scale=base*visible*depthGain;
        float2 dScale=base*(depthGain*dVisible+visible*dDepthGain);
        if(b.k>.5f){
            float gm=1.058f+.208f*off+.22f*wind*(gust-.55f);
            float2 dgm=.208f*offGrad+.22f*wind*gustGrad;
            dScale=dScale*gm+scale*dgm;
            scale*=gm;
            float wf=1.f-.103f*saturate(wind)*max(0.f,dot(d,waveTrade-air));
            dScale*=wf; scale*=wf;
        }
        if(d.x<0.f){
            float sf=.49f+.79f*shelf;
            dScale=dScale*sf+scale*.79f*dShelf;
            scale*=sf;
        }
        float amp=scale*envelope;
        float2 dAmp=scale*(derivativeAmp.x*(axisA+2.8f*pm*patchGrad)+derivativeAmp.y*(axisB+2.2f*pm*patchGrad))*patchMod
                   +scale*baseEnvelope*(.12f*pm)*patchGrad+envelope*dScale;
        float q=b.chop*(.921f+.102f*shelf+.083f*shoaling)/qDen;
        float2 dQ=b.chop/qDen*(.102f*dShelf+.083f*dShoaling);
        float u;
        float h=sincos(angle,u);
        if(j==0)ridge.xy=float2(h,u);
        if(j==1)ridge.zw=float2(h,u);
        // A long shoulder can fold before its neighbours reach their
        // highest points. Preserve the narrow front of each travelling
        // packet rather than whitening the entire superimposed summit.
        float crest=.908f*h-.419f*u;
        float pinch=smoothstep(.031f,.172f,b.k*amp);
        lip=max(lip,crest*(.684f+.316f*pinch));
        float sharpening=.124f+.074f*shoaling;
        float3 orbit=float3(d.x*q*u,h+sharpening*(h*h-.5f),d.y*q*u);
        float3 derivative=float3(-d.x*q*h,u*(1.f+2.f*sharpening*h),-d.y*q*h);
        // The orbit also follows q and sharpening (depth weights), so their
        // gradients join the Jacobian with the angle derivative above.
        float3 orbitQ=float3(d.x*u,0.f,d.y*u);
        float3 orbitSharp=float3(0.f,h*h-.5f,0.f);
        float2 dSharp=.074f*dShoaling;
        movement+=orbit*amp;
        dx+=(derivative*grad.x+orbitQ*dQ.x+orbitSharp*dSharp.x)*amp+orbit*dAmp.x;
        dz+=(derivative*grad.y+orbitQ*dQ.y+orbitSharp*dSharp.y)*amp+orbit*dAmp.y;
        upSpeed-=amp*u*b.omega;
        // At a material point, reconstruct four previous compression
        // samples from phase delays. Old froth travels with the water.
        float4 delay=b.omega*float4(.20,.604,1.183,2.09);
        previous+=(h*cos(delay)+u*sin(delay))*(b.k*amp*q*(j<4?1.f:.67f));
    }
    float3 n=cross(dz,dx);
    i.aux=float4(1.f-n.y,movement.y,shelf,upSpeed);
    i.fx=previous;
    i.dye=ridge;
    i.gloss=lip;
    i.uv=float2(depth,beach);
    // A thin tongue of blown spray rises ahead of a compressing crest.
    // Geometric breakup survives silhouetting against the trough behind.
    float white=smoothstep(.183f,.57f,1.f-n.y)*smoothstep(-.19f,1.45f,upSpeed);
    float spray=white*(.47f+.53f*wind)*(.31f+.69f*off)*(.61f+.71f*gust);
    spray*=waveAeration(amplitude)*(1.f+.25f*saturate(reef.z));
    // Blown spray belongs to the near-shore breakers; offshore it dissolves
    // into the sea mist instead of dotting the far water.
    spray*=.34f+.66f*shelf;
    float turbulent=noise2((p-.63f*f.door.zw)*float2(.54f,.937f));
    i.w+=movement+float3(.426f*air.x,.44f,.426f*air.y)*(spray*turbulent);
    i.aux.w+=spray*turbulent*1.42f;
    n.y=max(.082f,n.y);
    i.n=safeUnit(n);
}

// Keep these bearings aligned with shoreUV and openWaterUV in Clouds.
// The isolated rain-field test compiles only Shared, Water and Rain.
inline float2 waveBayUV(float3 d){
    if(d.z>max(0.f,-.69f*d.x))return float2(.575,.696)+float2(.53828,.95643)*d.xy/max(.001f,d.z);
    float facing=max(.001f,dot(d.xz,float2(-.37,-.92903175)));
    return float2(.5,.696)+float2(.53828,.95643)*float2(dot(d.xz,float2(.92903175,-.37)),d.y)/facing;
}
inline float waveShoreGap(float2 uv) {
    float y=max(0.f,.61f-uv.y);
    return .443f-.36f*y-.49f*y*y-.127f*smoothstep(.61f,.722f,uv.y)-uv.x;
}
inline float waveOpen(float2 shore,float2 sea) {
    float kelp=smoothstep(-.009f,.065f,shore.y);
    float cove=smoothstep(.001f,.043f,waveShoreGap(shore))*kelp;
    float sector=smoothstep(-.091f,.137f,shore.x);
    float rocks=smoothstep(.114f,.202f,sea.y)*smoothstep(.002f,.059f,sea.x);
    float blend=smoothstep(.01f,.13f,shore.x)*smoothstep(.085f,.185f,shore.y);
    return mix(rocks,cove,blend)*mix(1.f,kelp,sector);
}
inline void waveFinishSea(thread Surface &s,VertexOut i,constant Frame &f,
        texture2d<float> ocean,texture2d<float> bay,texture2d<float> micro) {
    float t=f.eye.w,rain=f.climate.x,wind=clamp(f.climate.y,0.f,1.5f);
    float amplitude=waveAmplitude(f);
    float aeration=waveAeration(amplitude);
    float ripple=.29f+.71f*amplitude;
    float2 drift=f.door.zw;
    float d=length(i.w-f.eye.xyz);
    float3 ray=safeUnit(i.w-f.eye.xyz);
    float3 calibration=safeUnit(i.local-float3(5.59,5.4,14.03));
    float2 shore=waveBayUV(ray),sea=waveWestUV(ray);
    float2 originalShore=waveBayUV(calibration),originalSea=waveWestUV(calibration);
    // Intersect the static beach footprint and the actual view ray. This
    // keeps both silhouettes fixed as the visitor moves along the cliff.
    float shoreW=waveMargin(shore,float2(.122,.105));
    float westW=waveMargin(sea,float2(.095,.079));
    float seaMask=min(waveOpen(shore,sea),waveOpen(originalShore,originalSea));
    // Static shoreline mask: the displaced x would make the cliff edge
    // breathe with each passing crest.
    float cliff=smoothstep(12.f,25.f,-i.local.x);
    float coverage=seaMask*cliff*(1.f-smoothstep(512.f,888.f,d));
    float gap=waveShoreGap(shore);
    float cove=smoothstep(-.039f,.018f,gap)*(1.f-smoothstep(.067f,.225f,gap));
    float tide=max(shoreW*cove*(1.f-smoothstep(.477f,.601f,shore.y)),
        westW*(1.f-shoreW)*(1.f-smoothstep(.162f,.274f,sea.y)));
    tide*=cliff*(1.f-smoothstep(347.f,567.f,d));
    if(max(coverage,tide)<.005f)discard_fragment();

    float3 seaPlate=ocean.sample(clampFilter,sea,level(0)).rgb;
    float3 shorePlate=bay.sample(clampFilter,shore,level(0)).rgb;
    float3 coast=mix(seaPlate,shorePlate*float3(.90,.90,.938),shoreW);
    // Only blue or already aerated surf receives swash near the rocks.
    float blue=smoothstep(.272f,.544f,coast.b)*smoothstep(.038f,.158f,coast.b-coast.r);
    tide*=blue;
    if(max(coverage,tide)<.005f)discard_fragment();

    float2 point=i.local.xz;
    float2 dir=waveBands[0].dir,air=f.weather.xy;
    float2 p=float2(dot(point,dir),dot(point,float2(-dir.y,dir.x)));
    float2 shift=i.w.xz-point;
    // Same position basis and time taps as the vertex short-wave gust, so
    // foam thresholds and whitecaps share one travelling pattern.
    float gust=.77f+.421f*mix(weatherGust(t-2.09f,i.local,air),weatherGust(t-.81f,i.local,air),.69f);
    // Surface current advects short waves at a different speed from the
    // orbital displacement. The three slope bands have independent axes.
    float2 current=.147f*drift+float2(.064,-.023)*t;
    float2 u=point-.33f*shift-current;
    float4 chopBand=micro.sample(repeatFilter,(u-.57f*shift-.227f*drift)*float2(.036,.029));
    float4 fine=micro.sample(repeatFilter,u*float2(.111,.105));
    float4 finer=micro.sample(repeatFilter,p*float2(.249,.292)-float2(.131,.034)*f.lens.w);
    float4 grain=micro.sample(repeatFilter,(u*.558f+.041f*drift).yx);
    float2 small=.87f*(chopBand.xy-.5f)+(fine.xy-.5f)+.63f*(finer.xy-.5f)+.48f*(grain.yx-.5f);
    float chop=((.106f+.216f*wind)*ripple+.061f*rain)*gust;
    // Crossing wind chop on the faces of longer waves. The analytical
    // footprint damps subpixel waves without extinguishing foam packets.
    float4 kx=float4(1.73f,2.84f,.51f,4.81f);
    float4 kz=float4(-.86f,1.43f,3.79f,-3.11f);
    float4 phase=kx*u.x+kz*u.y-float4(4.35f,5.58f,6.12f,7.49f)*t+2.27f*fine.r;
    float4 attenuation=1.f-smoothstep(1.65f,4.37f,abs(dfdx(phase))+abs(dfdy(phase)));
    float4 detail=cos(phase)*attenuation*float4(.037,.022,.015,.009)*ripple;
    float2 wavelets=float2(dot(detail,kx),dot(detail,kz));
    float resolved=1.f-smoothstep(126.f,497.f,d);
    // Subpixel wind chop fades earlier offshore and its variance moves into
    // the reflection roughness instead of shimmering as resolved slope.
    float2 chopSlope=(small*chop+wavelets*(.49f+.57f*wind)*gust)*(.27f+.73f*resolved);
    float3 meanN=safeUnit(i.n);
    float3 n=safeUnit(meanN+float3(chopSlope.x,0,chopSlope.y));
    float compression=i.aux.x, height=i.aux.y, shelf=i.aux.z, rising=i.aux.w;
    // Near-shore foam stays at full aeration so the swell control mainly
    // thins the offshore whitecaps and the surf keeps its white water.
    float shoreAeration=mix(aeration,1.f,shelf);
    float wall=saturate(dot(n.xz,dir));
    float steep=smoothstep(.1f,.53f,compression);
    // Breaker patches outlive a single crest. The dominant group advances
    // at half phase speed while the wind-driven skin runs across it.
    float groupSpeed=.5f*waveBands[0].omega/waveBands[0].k;
    // Smooth world-anchored warp of the 38x23 m sector cells: the fixed
    // cell lattice was still readable as row-periodic foam/gloss; a slow
    // sinusoidal patch breaks that lattice without adding a noise fetch.
    float2 sectorWarp=float2(sin(.021f*point.x+.7f*point.y),cos(.017f*point.x-.6f*point.y));
    float sector=noise2((point-dir*(groupSpeed*t))*float2(.026,.043)+.55f*sectorWarp);
    float scatter=saturate(.29f+.164f*height+.35f*compression+.33f*(sector-.5f));
    float back=saturate(dot(-ray,normalize(float3(.83,.198,.523))));
    float beach=i.uv.y;
    float4 ridge=i.dye;
    float3 body=mix(float3(.069,.146,.211),float3(.091,.227,.30),scatter);
    body+=float3(.041,.071,.091)*shelf+float3(.0,.061,.08)*(scatter*back*back);
    body*=1.f-wall*(.128f+.30f*steep);
    body*=.794f+.293f*smoothstep(-.32f,.25f,n.z-.77f*n.x)+.074f*scatter;

    // A crest breaks as the horizontal area of a patch collapses. Test
    // successive compression samples on the same material parcel. Once
    // detached, the light froth stretches downwind faster than the raft
    // of old bubbles that the orbital motion draws back offshore.
    float2 stream=point-.131f*drift-dir*(.103f*t);
    float group=noise2(stream*float2(.097,.127));
    // Keep the noise basis fixed in world space. A turn of the wind only
    // shears the small eddies and changes subsequent advection.
    float2 eddy=air*dot(air,chopBand.xy-.5f);
    float2 jet=float2(dot(stream,waveTrade),dot(stream,float2(-waveTrade.y,waveTrade.x)))+.53f*eddy;
    float ragged=noise2(jet*float2(.181,.493)+.59f*(chopBand.rg-.5f));
    float grains=.61f*fine.b+.29f*finer.a+.24f*grain.a;
    float turbulence=.56f*group+.44f*ragged-.5f;
    float breakup=.216f*turbulence+.314f*(grains-.26f)+.115f*(chopBand.r-.5f);
    float peak=saturate(.27f*height-.075f*ridge.y+.06f*rising);
    float shelfBar=1.f-smoothstep(13.f,33.f,i.uv.x);
    float offshore=1.f-shelf;
    // The residual foam threshold stays anchored to the local sea state; the
    // fresh whitecap threshold rises offshore and with unresolved pixels so
    // only a genuinely steep crest breaks out there.
    float threshold=.307f-.041f*shelf-.025f*wind;
    threshold+=.263f*(sector-.5f)+.072f*(1.f-gust);
    float fresh=threshold+.075f*offshore*(.55f+.45f*(1.f-resolved))+.030f*(1.f-resolved);
    // Aeration begins on the narrow advancing shoulder, before the crest.
    float face=dot(meanN.xz,air);
    float shoulder=smoothstep(-.116f,.212f,face)*smoothstep(-.45f,.74f,rising);
    float fold=.661f*compression+.063f*peak+.117f*wall+.051f*saturate(rising*.54f);
    float spray=smoothstep(fresh-.025f,fresh+.139f,fold+breakup)*
                (.093f+.907f*shoulder);
    float4 wake=smoothstep(threshold-.098f,threshold+.103f,i.fx+.85f*breakup);
    float aged=max(max(.89f*wake.x,.79f*wake.y),max(.63f*wake.z,.41f*wake.w));
    // Old froth is carried back over the shelf; offshore it thins out sooner.
    aged*=.60f+.40f*shelf;
    float leak=.68f*chopBand.b+.34f*chopBand.a+.37f*fine.b;
    float2 tracer=p-.58f*shift-float2(.29f,.081f)*t-.183f*drift;
    float4 lace=micro.sample(repeatFilter,tracer*float2(.046,.026)+.027f*chopBand.xy);
    float2 returnFlow=p+float2(.34f,-.083f)*t+.73f*shift+1.31f*(chopBand.xy-.5f);
    float4 raft=micro.sample(repeatFilter,returnFlow*float2(.023,.012)+.031f*lace.xy);
    float web=saturate(.56f*leak+.51f*lace.a+.34f*grains);
    float filament=smoothstep(.197f,.936f,max(raft.b,.84f*raft.a)+.41f*lace.b);
    float mesh=smoothstep(.035f,.849f,.77f*filament+.51f*lace.a+.33f*web);
    float residual=(.041f+.111f*shelf+.137f*shelfBar)*(.21f+.72f*wind);
    float backwash=smoothstep(.2f,.63f,.81f*i.fx.x+.46f*i.fx.y+breakup);
    float streak=(.491f*aged+residual)*(.008f+.109f*web+.534f*mesh);
    streak+=backwash*(.051f+.135f*shelf+.173f*shelfBar)*(.157f+web+.29f*mesh);
    float2 spumeUV=point-.59f*drift-.49f*shift;
    float2 crossfront=float2(dot(spumeUV,dir),dot(spumeUV,float2(-dir.y,dir.x)));
    float streakMask=noise2(crossfront*float2(.326f,.073f)+.36f*(chopBand.xy-.5f));
    // Narrow ropes of foam stretch along the oblique fronts. At a
    // distance integrate their projected width across a pixel.
    float traceDistance=streakMask-.451f+.17f*(fine.g-.5f);
    float width=clamp(.53f*fwidth(traceDistance),.013f,.24f);
    float trace=(1.f-smoothstep(.008f,.061f+width,abs(traceDistance)))*(.072f/(.064f+width));
    float shear=.129f*(streakMask-.5f)+.163f*turbulence+.047f*(web-.42f);
    float wrinkle=.183f*dot(wavelets,float2(.83f,.51f))+.029f*(fine.b-.24f);
    float foldLine=smoothstep(.879f,.982f,i.gloss+shear+wrinkle);
    float ripLine=smoothstep(.05f,.36f,.427f*compression+.13f*wall+.16f*mesh+breakup);
    float streamers=foldLine*(.102f+.602f*ripLine)*(.391f+.53f*streakMask+.273f*shoulder);
    float crossChop=dot(wavelets,float2(.479f,.877f));
    float broken=smoothstep(.016f,.127f,crossChop+.098f*(ragged-.5f)+.16f*breakup);
    streamers*=.674f+.48f*broken;
    float lip=spray*(.04f+.157f*web+.159f*mesh+.091f*group)+.9f*streamers;
    float newBreak=saturate(1.37f*compression+.68f*face+.21f*height-.036f);
    float roping=trace*(.18f+.78f*newBreak)*(.18f+.66f*broken+.39f*filament);
    lip+=roping*(.57f+.29f*gust);
    float froth=saturate(streak+lip)*(.746f+.254f*saturate(.5f+.5f*dot(n.xz,dir)));
    froth+=filament*(.026f+.079f*shelf+.105f*aged)*(.37f+.68f*ragged);
    froth*=.43f+.57f*resolved;

    // Wind tears streamers off the steep front. Packets of spray have a
    // shorter response time than the wind waves which lift them.
    float2 blow=point-.97f*drift-.46f*shift;
    float2 streakUV=float2(dot(blow,waveTrade),dot(blow,float2(-waveTrade.y,waveTrade.x)))+.71f*eddy;
    float tear=noise2(streakUV*float2(.294,1.133));
    float mist=smoothstep(.237f,.561f,compression)*smoothstep(-.41f,.93f,rising);
    mist*=smoothstep(.31f,.84f,tear)*wind*gust*resolved;
    froth=saturate(froth+.218f*mist*(1.f-froth));
    float bright=.612f+.140f*group+.180f*grains+.105f*saturate(n.y)+.062f*ragged;
    float3 white=float3(.860f,.925f,.985f)*bright;
    float mottling=saturate(.52f+.64f*(chopBand.r-.5f)+.31f*(fine.g-.5f)+.17f*turbulence);
    float3 deep=linearize(body)+float3(.005,.014,.021)*(aged+.41f*steep);
    // A wind ripple tilts the face through the reflected cloud bank. Limit
    // the highlight as the surface becomes too small to resolve that tilt.
    float line=smoothstep(.26f,.49f,.23f*compression+.52f*foldLine+.23f*gust*broken);
    deep+=float3(.013f,.019f,.026f)*(line*aeration);
    float skyLine=smoothstep(.07f,.45f,abs(dot(ray.xz,n.xz)));
    float translucent=smoothstep(.26f,.85f,scatter)*(.52f+.48f*group);
    deep+=float3(.009,.024,.036)*(translucent+.28f*skyLine);
    deep*=.68f+.589f*mottling;
    float faceDetail=saturate(.43f+.91f*(fine.r-.5f)+.54f*(grain.g-.5f)+.58f*(chopBand.g-.5f));
    deep*=.73f+.39f*faceDetail+.174f*sector;
    deep+=float3(.012,.019,.029)*smoothstep(.043f,.142f,dot(wavelets,float2(.72,.56)));
    deep+=float3(.041,.06,.073)*mist;
    deep+=float3(.006,.013,.019)*smoothstep(.64f,.96f,faceDetail)*(.36f+.79f*scatter);
    float windEdge=smoothstep(.136f,.437f,compression+.54f*breakup)*
                   smoothstep(.07f,.28f,dot(n.xz,air))*saturate(.29f+wall);
    deep+=float3(.021,.038,.051)*windEdge*gust*(1.f-spray);
    float shortFace=dot(wavelets,float2(.876f,-.48f));
    float scud=smoothstep(.078f,.272f,shortFace+.31f*compression+.33f*breakup);
    float silverCap=scud*(.058f+.312f*mesh+.298f*web)*(.36f+.64f*shoulder);
    froth=saturate((froth+silverCap*resolved)*shoreAeration);
    // The reference storm keeps its white water on the shelf; offshore the
    // same pattern reads as scattered caps. Weight the froth toward the
    // shore without touching the near-surf density.
    froth*=.66f+.34f*shelf;
    // build22 overshot foam coverage (pure-sea white 22.8% vs target 12.9%,
    // surf 2.1x). Pull the boost back and weight it off the shore so mid/far
    // keep their caps while near/surf return to target.
    froth=saturate(froth*(1.28f-.34f*shelf));
    // Troughs: deep water still darker than b22 (p5 71 vs 48) while the foam
    // plateau is held near Y~180 by the lower white/bright values.
    deep*=.71f;
    float3 open=mix(deep,linearize(white),froth*(.54f+.46f*froth));
    float foam=froth,opacity=coverage;
    if(tide>0.f || beach>.01f){
        // Run-up and return flow share the phase of the displaced lip.
        // The sandbar breaks first. A tongue of swash reaches dry sand
        // later and stretches the older bubbles back across retreating water.
        float arrival=.57f*ridge.x+.32f*ridge.z-.36f*ridge.y+.178f*height;
        float push=smoothstep(-.71f,1.02f,arrival+.36f*turbulence);
        float velocity=.69f*ridge.y+.35f*ridge.w;
        // Sample the same two incoming waves at the ages of the second
        // and third compression taps. The first parcel piles up behind
        // the lip. The older one drains seaward as the crest recedes.
        float2 omega=float2(waveBands[0].omega,waveBands[1].omega);
        float2 delayed=ridge.xz*cos(.604f*omega)+ridge.yw*sin(.604f*omega);
        float2 older=ridge.xz*cos(1.183f*omega)+ridge.yw*sin(1.183f*omega);
        float spill=smoothstep(-.35f,.84f,dot(delayed,float2(.67f,.33f))+.18f*aged);
        float ebb=smoothstep(-.29f,.81f,dot(older,float2(.67f,.33f))+.26f*wake.z)*(1.f-.77f*push);
        float edge=mix(i.uv.x,gap*max(6.f,d)*1.55f,shoreW);
        float breakupEdge=3.17f*turbulence+2.26f*(chopBand.g-.5f);
        float waterline=edge+amplitude*((push-.42f)*8.4f+breakupEdge);
        float tongue=1.f-smoothstep(.39f,3.71f,abs(waterline-1.2f));
        float inner=1.f-smoothstep(6.f,29.f,edge);
        float front=smoothstep(-1.7f,.82f,waterline);
        float reach=max(tide,shelfBar*coverage);
        // Split the incoming sheet around both shoulders. Overlapping
        // eddies add smoothly, even between neighbouring boulders.
        float3 reef=waveReefs(point);
        float impact=saturate(reef.z);
        float2 shoreward=mix(float2(1.f,0.f),float2(.836f,-.548f),shoreW);
        // The reef gradient points at the rock centre, so its shoreward
        // component is positive on the wave-facing side and negative in the
        // lee. Breaking foam piles up on the face; the lee stays briefly calm.
        float2 rockN=reef.xy/max(.001f,length(reef.xy));
        float face=dot(rockN,shoreward);
        float lee=smoothstep(.12f,.72f,-face)*impact;
        float2 split=reef.xy-shoreward*dot(reef.xy,shoreward);
        float2 curl=float2(reef.y,-reef.x)*(.94f+2.7f*velocity)+split*(3.1f*spill-2.4f*ebb);
        float2 flow=point-shoreward*(amplitude*(1.71f*arrival-.89f*ebb)+.26f*t)
                    +amplitude*curl-.64f*shift+.93f*(chopBand.xy-.5f);
        float4 rip=micro.sample(repeatFilter,flow*float2(.047,.034)+.036f*raft.rg);
        float bubble=saturate(.107f*web+.271f*rip.a+.522f*rip.b+.683f*mesh);
        bubble=smoothstep(.04f,.831f,bubble);
        float apron=.096f+.247f*tongue+.077f*push+.141f*aged+.794f*bubble;
        float surge=smoothstep(-.098f,.824f,fold+.393f*spill+.371f*breakup);
        float bar=(1.f-smoothstep(19.f,38.f,edge+breakupEdge))*smoothstep(1.2f,10.f,edge);
        float undertow=bar*(.46f*(1.f-spill)+.72f*ebb)*(.47f+.53f*saturate(.86f*mesh+.61f*rip.b));
        float breaker=bar*surge*(.44f+.43f*spill+.672f*mesh)+.44f*undertow;
        float collision=impact*(.57f*surge+.63f*spill+.21f*ebb)*(.27f+.73f*bubble);
        collision*=.62f+1.05f*max(0.f,face);
        float swash=saturate(apron+.12f*breaker+.28f*undertow+.52f*collision);
        swash*=1.f-.42f*lee;
        swash*=.71f+.29f*saturate(.39f*ragged+.41f*rip.a+.37f*filament+.58f*grains);
        swash*=saturate(.055f+.945f*shoreAeration)*(.74f+.26f*saturate(.57f*push+.47f*spill+.69f*mesh+.18f*ebb));
        // Replace the pre-existing bright line with dark wet sand when
        // backwash exposes a patch. Dark rock remains as an occluder.
        // The previous crest leaves a wet band that drains slower than the
        // current waterline: it reaches to the lagged run-up and is exposed
        // whenever the swash has not yet covered it again.
        float waterlineOld=edge+amplitude*((spill-.42f)*8.4f+breakupEdge);
        float soak=smoothstep(-10.f,-3.f,edge)*(1.f-smoothstep(1.8f,5.5f,edge))
                  *smoothstep(-1.5f,1.3f,waterlineOld);
        float strand=smoothstep(-8.f,-1.8f,edge)*(1.f-smoothstep(1.5f,5.f,edge));
        float wet=strand*shoreW*blue*(1.f-front);
        wet=max(wet,soak*shoreW*blue*(1.f-.45f*front));
        float weight=reach*(1.f-opacity)*saturate(.08f+.92f*front+.86f*wet);
        float3 shallow=float3(.159,.306,.423)+float3(.001f,.044f,.039f)*(ebb+.48f*impact);
        float3 wash=mix(shallow,white,swash);
        float3 sand=float3(.260f,.272f,.300f)*(.80f+.30f*ragged+.12f*grains);
        // A sheen of broken sky light stays on the wet film between grains.
        sand+=float3(.024f,.031f,.038f)*wet*(.35f+.65f*saturate(.7f*ragged+.5f*grains));
        wash=mix(wash,sand,wet);
        opacity+=weight;
        float cover=front*inner*(.49f+.27f*push+.33f*aged+.24f*impact);
        float share=saturate(weight/max(.001f,opacity)+reach*max(cover,breaker+.39f*collision));
        open=mix(open,linearize(wash),share);
        foam=mix(foam,swash*(1.f-wet),share);
    }
    // Integrate the low cloud slit over unresolved facet slopes. The
    // deferred Fresnel sample still supplies the resolved reflection.
    float haze=.026f+.032f*rain+(.171f+.072f*rain)*smoothstep(78.f,395.f,d)
                 +.439f*smoothstep(286.f,863.f,d);
    float seaMist=clamp(f.environment.z,0.f,2.f)-1.f;
    haze=saturate(haze*(1.f+.62f*seaMist));
    float3 color=mix(open,float3(.085,.166,.25),haze);
    float2 tilt=meanN.xz*.315f+chopSlope*.584f;
    float silver=waveSilver(ray,tilt,f)*(.47f+.751f*mottling)*(1.f-.79f*foam);
    color+=float3(.762f,.776f,.815f)*silver*(1.f-.28f*seaMist);
    // Same 1.16 gain as horizonLight so the mesh, its Fresnel reflection and
    // the far-sea band behind it share one calibration.
    color*=f.climate.z*f.skyTint.rgb*1.16f;
    float3 reflected=reflect(ray,n);
    if(f.air.x>.0001f){
        // The cloud's pulse also scatters in entrained bubbles at night.
        // Resolved Fresnel rays are handled by the lighting pass.
        float aperture=stormCore(reflected,f)*smoothstep(.018f,.16f,reflected.y);
        float flash=.18f+.29f*foam+.11f*scatter+.68f*aperture*(1.f-.71f*foam);
        color+=float3(.56f,.675f,.8f)*f.air.x*flash;
    }
    s.normal=faceViewer(n,-ray);
    s.emission=color;
    s.rough=clamp(.078f+.065f*wind*gust+.031f*rain+.37f*foam+.11f*(1.f-resolved),.071f,.64f);
    // Below the local horizon the adjacent swell occludes the sky. This
    // soft visibility cone also removes the thin bright outline otherwise
    // produced by a grazing Fresnel ray seeing a second distant whitecap.
    float visibility=smoothstep(.036f,.24f,reflected.y);
    visibility*=1.f-.77f*smoothstep(122.f,396.f,d);
    s.ao=saturate((.83f-.78f*foam)*visibility*(1.f-.37f*haze));
    s.transmission=saturate(opacity);
}

inline void animateWater(thread VertexOut &i,constant Frame &f) {
    if(i.family==8){
        wavePoolSample field=wavePoolAt(i.w.xz,f);
        i.w.y+=field.h;
        i.n=safeUnit(float3(field.slope.x,1,field.slope.y));
        i.aux=float4(field.aeration,field.strain,0,0);
    }else if(i.family==9)waveSwell(i,f);
}


inline void finishWater(thread Surface &s,VertexOut i,constant Frame &f,
        texture2d<float> ocean,texture2d<float> bay,texture2d<float> micro) {
    s.albedo=float3(0);
    s.metal=0.f;
    s.coat=1.f;
    s.transmission=0.f;
    if(i.family==8)waveFinishPool(s,i,f,ocean,micro);
    else if(i.family==9)waveFinishSea(s,i,f,ocean,bay,micro);
}
