// Validate the full bilinear footprint, including intermediate pixels for
// a strong meniscus. Compare plane distances instead of raw depth so that
// an oblique pane passes while a sliding leaf 36 mm behind it does not.
inline bool onPane(float4 other,float3 ray,float3 N,float plane,float tolerance){
    float expected=-dot(ray,N)*rsqrt(dot(ray,ray))*other.w;
    return dot(other.xyz,N)>=.8f && abs(plane-expected)<=tolerance;
}
inline bool panePath(texture2d<half,access::read> normal,int2 id,float2 shift,
                     float3 ray,float3 N,float plane,constant Frame &f){
    int2 step=int2(sign(shift)),stop=int2(ceil(abs(shift)));
    int2 last=id+stop*step;
    if(any(last<0)||any(last>=int2(f.viewport.xy)))return false;
    float3 dx=f.invViewProj[0].xyz*(2.f*f.viewport.z*float(step.x));
    float3 dy=f.invViewProj[1].xyz*(-2.f*f.viewport.w*float(step.y));
    float tolerance=.0007f*plane+.0007f;
    // The slab alone displaces the image by at most one pixel. Issue
    // all three independent reads together for the common footprint.
    if(stop.x==1 && stop.y==1){
        float4 a=float4(normal.read(uint2(last.x,id.y)));
        float4 b=float4(normal.read(uint2(id.x,last.y)));
        float4 c=float4(normal.read(uint2(last)));
        return onPane(a,ray+dx,N,plane,tolerance) && onPane(b,ray+dy,N,plane,tolerance)
            && onPane(c,ray+dx+dy,N,plane,tolerance);
    }
    for(int y=0;y<=stop.y;y++){
        for(int x=y==0?1:0;x<=stop.x;x++){
            float4 other=float4(normal.read(uint2(id+int2(x,y)*step)));
            float3 d=ray+dx*float(x)+dy*float(y);
            if(!onPane(other,d,N,plane,tolerance))return false;
        }
    }
    return true;
}

// The background depth was replaced by glass during rasterisation. Use a
// finite focus distance for the parallel slab and project in camera space,
// including roll, off-axis lenses and the perspective divide.
inline float2 paneShift(float2 uv,float3 v,float3 N,float3 slope,float ci,float ct,
                        float dist,float cover,bool outside,constant Frame &f){
    float focus=outside?3.4f:7.8f;
    float3 delta=N*(paneThickness*(ci/(glassIndex*ct)-1.f));
    delta-=slope*(.021f*focus);
    float4 clip=f.viewProj*float4(delta,0.f);
    float2 ndc=uv*float2(2,-2)+float2(-1,1);
    float z=(dist+focus)*dot(-v,f.gaze.xyz)+clip.w;
    float2 pixels=(clip.xy-ndc*clip.w)*float2(.5f,-.5f)*f.viewport.xy/max(.01f,z);
    float limit=min(1.f,.65f*f.viewport.y/1080.f)+2.f*cover;
    return pixels*min(1.f,limit*rsqrt(max(dot(pixels,pixels),1.e-9f)));
}

// An empty visible pane set permits the renderer to omit both glass G-buffer
// attachments. Keep the exact colour and nonpositive rain history encoding.
kernel void filmNoGlass(constant Frame &f [[buffer(0)]],texture2d<float> hdr [[texture(0)]],
    texture2d<float,access::write> out [[texture(1)]],uint2 id [[thread_position_in_grid]]){
    if(any(id>=uint2(f.viewport.xy)))return;
    float2 uv=(float2(id)+.5f)*f.viewport.zw;
    float4 sampleHDR=hdr.sample(clampFilter,uv,level(0));
    out.write(float4(clamp(sampleHDR.rgb,0.f,24.f),sampleHDR.a-1.f),id);
}

kernel void film(constant Frame &f [[buffer(0)]],constant Rig *rigs [[buffer(1)]],
   device const MeshVertex *pts [[buffer(2)]],device const uint *indices [[buffer(3)]],
   device const Light *lights [[buffer(4)]],instance_acceleration_structure tree [[buffer(5)]],
   device const ushort *cells [[buffer(6)]],device const WindPoint *wind [[buffer(7)]],
   texture2d<float> hdr [[texture(0)]],texture2d<half,access::read> normal [[texture(1)]],
   texture2d<half,access::read> wet [[texture(2)]],depth2d<float,access::read> depth [[texture(3)]],
   texture2d<float,access::write> out [[texture(4)]],
   texture2d<float> pano [[texture(6)]],texture2d<float> shore [[texture(7)]],texture2d<float> sea [[texture(8)]],
   texture3d<float> sky [[texture(11)]],
   texture2d<float> boards [[texture(13)]],texture2d<float> slate [[texture(14)]],
   texture2d<float> foliage [[texture(15)]],texture2d<float> gallery [[texture(16)]],
   uint2 id [[thread_position_in_grid]]) {
    if(any(id>=uint2(f.viewport.xy)))return;
    float2 uv=(float2(id)+.5f)*f.viewport.zw;
    float4 sampleHDR=hdr.sample(clampFilter,uv,level(0));
    float3 c=sampleHDR.rgb;
    float4 g=float4(normal.read(id));
    if(g.w>.0f){
       float3 w=reconstruct(uv,depth.read(id),f.invViewProj);
       float3 v=safeUnit(f.eye.xyz-w);
       float3 drop=float3(wet.read(id).xyz);
       // All architectural panes are vertical. Recover their geometric
       // face separately from the water slope encoded in the normal.
       bool side=abs(g.x)>abs(g.z);
       float3 N=side?float3(sign(g.x),0,0):float3(0,0,sign(g.z));
       bool lounge=w.z>0.f && w.z<24.f;
       bool outside=side?N.x<0.f:(lounge?N.z<0.f:N.z>0.f);
       float ci=saturate(dot(N,v));
       float damp=saturate(paneExposure(w,side,f)*f.weather.z);
       float cover=saturate(drop.z);
       PaneOptics sheet=paneOptics(ci,mix(.12f*damp,1.f,cover),outside);
       float3 slope=side?float3(0,drop.y,drop.x):float3(drop.xy,0);
       float2 shift=paneShift(uv,v,N,slope,ci,sheet.cosGlass,g.w,cover,outside,f);
       float3 ray=-v/max(.01f,dot(-v,f.gaze.xyz));
       if(dot(shift,shift)>.0001f && panePath(normal,int2(id),shift,ray,N,dot(f.eye.xyz-w,N),f))
           c=hdr.sample(clampFilter,uv+shift*f.viewport.zw,level(0)).rgb;
       float lip=max(0.f,outside?drop.y:-drop.y);
       c=c*sheet.transmission+coldSun*(.072f*lip+.012f*cover)*(f.skyTint.rgb*f.climate.z+f.air.x);

       // Smooth roller wave, anchored in the rest coordinates of the two
       // sliding banks. The outdoor meniscus is seen in reverse from inside.
       float2 p=faceUV(N,w);
       if(!side && (abs(w.z-18.636f)<.008f || abs(w.z+11.316f)<.008f)){
           float centre=lounge?6.2f:9.075f;
           p.x-=sign(w.x-centre)*(lounge?1.25f*f.door.x:1.025f*f.door.y);
       }
       float2 ripple=float2(noise2(p*float2(1.7f,.69f)),noise2(p.yx*float2(3.1f,.73f)+13.f))-.5f;
       float3 bend=side?float3(0,ripple.y,ripple.x):float3(ripple,0);
       float3 tilt=(outside?1.f:-1.f)*(bend*(.00046f+.00053f*damp)+slope*(outside?.46f:.18f));
       // At grazing angles a visible facet cannot reflect behind the wall.
       tilt*=min(1.f,.39f*ci*rsqrt(max(1e-14f,dot(tilt,tilt))));
       float3 R=reflect(-v,safeUnit(N+tilt));
        float3 exitPoint=w+(ci*N-v)*(2.f*paneThickness*sheet.rearFraction/(glassIndex*sheet.cosGlass));
        Horizon env={pano,shore,sea,sky,boards,slate,foliage,gallery};
        Geometry scene={pts,indices,rigs,lights,cells,wind};
        float3 ref=secondary(exitPoint+N*.002f,R,tree,scene,f,env,true);
        // An exterior pane facing the garden mirrors the low sky behind
        // the reflected trees. The horizon integration fades its sky ramp
        // below a few degrees, so restore only the unoccluded part of that
        // low cloud deck: foliage and walls stay dark and read as separate
        // crowns, the fill follows the reflected ray as the viewer moves,
        // and an already bright reflected sea/sky is left alone.
        if(outside && R.y>-.01f && R.y<.30f){
            float lift=smoothstep(0.f,.075f,R.y)*(1.f-smoothstep(.12f,.30f,R.y));
            if(lift>.001f && dot(ref,float3(.2126f,.7152f,.0722f))<.10f){
                float clear=visibility(tree,exitPoint+N*.002f,R,120.f);
                if(clear>.0f){
                    float3 high=normalize(float3(R.x,max(R.y,.18f),R.z));
                    ref+=horizonLight(high,f,env,.37f,false)*(lift*clear*1.55f);
                }
            }
        }
        c+=paneReflection(ref,ci,damp,outside)*sheet.reflection;
    }
    out.write(float4(clamp(c,0.f,24.f),g.w>0.f?g.w:sampleHDR.a-1.f),id);
}
