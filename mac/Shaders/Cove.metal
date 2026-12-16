// Room bounds from plan.js and residence.js makeCourt / makeRoom. Only the
// three court rooms and the eight garden bays use the suspended trim profile.
inline bool coveRoom(float2 p,bool upper,thread float2 &lo,thread float2 &hi){
    if(p.y< -11.352f){
        lo=float2(upper?6.28f:(p.x<6.215f?.53f:6.39f),-20.12f);
        hi=float2(!upper&&p.x<6.215f?6.04f:15.53f,-11.352f);
    }else{
        float2 bay=p.y< -3.87f?float2(-11.352f,-3.87f):
                  (p.y<3.61f?float2(-3.87f,3.61f):
                  (p.y<11.09f?float2(3.61f,11.09f):float2(11.09f,18.58f)));
        lo=float2(15.665f,bay.x+.083f);
        hi=float2(21.645f,bay.y-.083f);
    }
    return all(p>=lo-.0002f)&&all(p<=hi+.0002f);
}

// The X coordinate here is perpendicular to the run and Z follows it.
// Return the fraction of the pixel covered and the weight of this filter.
inline float2 coveRun(float3 eye,float3 ray,float2 dx,float2 dy,float2 bounds,
                      float2 along,float h,float across,bool lamp,float2 header){
    float side=across<.5f*(bounds.x+bounds.y)?-1.f:1.f;
    float wall=side<0.f?bounds.x:bounds.y;
    float inset=side*(wall-across);
    if(inset>1.2f || (lamp&&abs(inset-.27f)>.0172f))return 0.f;

    // Project both upper edges of the physical 34 x 29 mm diffuser onto
    // the plane of its underside. On the inside, the plaster lip clips
    // the visible face to an 8 mm slot. A view through the window sees
    // the outer face instead, so its width varies with incidence angle.
    float eyeInset=side*(wall-eye.x);
    float scale=.029f/(h+.029f);
    float outer=.253f+min((eyeInset-.253f)*scale,0.f);
    float inner=.287f+clamp((eyeInset-.287f)*scale,0.f,.008f);
    // The horizontal window frame can hide most of an otherwise wide
    // diffuser. Intersect the ray through its inner lower corner with
    // the same plane, before deciding whether the visible part resolves.
    if(header.y>0.f && eyeInset<0.f){
        if(h<=header.y)return 0.f;
        outer=max(outer,header.x+(header.x-eyeInset)*header.y/(h-header.y));
        if(outer>=inner)return 0.f;
    }
    float2 delta=float2(wall-side*.5f*(outer+inner)-eye.x,h);
    float reach=dot(delta,ray.xy)/max(.000001f,dot(ray.xy,ray.xy));
    float z=eye.z+reach*ray.z;
    if(reach<=0.f || z<along.x+.25f || z>along.y-.25f)return 0.f;

    // The camera and the light define a plane. Its equation is affine
    // on view rays, even when neighbouring pixels fall on different faces.
    float2 plane=float2(-delta.y,delta.x);
    float unit=1.f/max(.000001f,length(float2(dot(plane,dx),dot(plane,dy))));
    float d=abs(dot(plane,ray.xy))*unit;
    float width=(inner-outer)*abs(ray.y)*unit;
    if(width>=1.6f || d>=.75f+.5f*width)return 0.f;

    // Integrate a unit-area parabolic filter between the projected edges,
    // then return to the original geometry as the strip resolves.
    float coverage=smoothstep(-.75f,.75f,d+.5f*width)-smoothstep(-.75f,.75f,d-.5f*width);
    return float2(coverage,1.f-smoothstep(.83f,1.6f,width));
}

inline void finishCove(thread Surface &s,VertexOut i,constant Frame &f){
    const float3 p=i.w,eye=f.eye.xyz;
    bool upper=p.y>5.f;
    float ceiling=upper?7.3985f:3.9185f;
    float y=p.y-ceiling,h=ceiling-eye.y;
    // Fixed-tripod / photo captures (present==nil && sync && dt==0) jitter the
    // camera and accumulate several samples, so the 34 x 29 mm diffuser and
    // its 8 mm slot resolve through supersampling. The coverage and the
    // albedo/emission mix below are an analytic stand-in for that unresolved
    // strip on live single-sample frames; running it under jittered
    // accumulation would count the strip twice. Review P3-2: retained as
    // design intent; re-check live/photo parity before removing this guard.
    if(f.optics.w>.5f || h<=0.f || y<-.18f || y>.0517f)return;
    bool lamp=i.code==6u && abs(i.fx.x-.98f)<.001f && y>=-.0002f && y<=.0292f;
    if(!lamp && i.code!=0u && i.code!=3u)return;
    float2 lo,hi;
    if(!coveRoom(p.xz,upper,lo,hi))return;

    // Do not paint foreground furniture, curtains, mullions or partitions.
    // Receivers are limited to actual ceiling faces and the wall reveal.
    float2 inset=min(p.xz-lo,hi-p.xz);
    bool panel=abs(i.n.y)>.999f&&(abs(y)<.0002f || abs(y-.0515f)<.0002f);
    bool2 axial=abs(i.n.xz)>.999f;
    bool wall=any(axial&(abs(inset)<.0002f));
    // The vertical panel edge is visible through the 8 mm gap at grazing
    // angles. Its first sample can be the only one below a window header.
    bool lip=y>=-.0002f && any(axial&(abs(inset-.295f)<.0002f));
    if(!(lamp||panel||wall||lip) || min(inset.x,inset.y)>1.2f)return;

    float3 ray=(p-eye)*i.clip.w;
    float3 dx=2.f*f.viewport.z*f.invViewProj[0].xyz;
    float3 dy=2.f*f.viewport.w*f.invViewProj[1].xyz;
    // Frame inset and drop below the ceiling from architecture.js.
    bool garden=lo.x>15.6f;
    float2 west=garden && eye.x<lo.x?float2(.063f,.0235f):float2(0.f);
    float2 front=!garden && !upper && eye.z>hi.y?float2(.078f,.0105f):float2(0.f);
    float2 a=coveRun(eye,ray,dx.xy,dy.xy,float2(lo.x,hi.x),float2(lo.y,hi.y),h,p.x,lamp,west);
    float2 b=coveRun(eye.zyx,ray.zyx,dx.zy,dy.zy,float2(lo.y,hi.y),float2(lo.x,hi.x),h,p.z,lamp,front);
    float2 tap=a.x*a.y>b.x*b.y?a:b;
    if(tap.y==0.f)return;
    float3 dye=linearize(float3(255.f,191.f,112.f)/255.f);
    float3 led=dye*(2.45f*.98f*.98f*max(0.f,f.climate.w));
    s.albedo=mix(s.albedo,dye*.086f,tap.x*tap.y);
    s.emission=mix(s.emission,led*tap.x,tap.y);
}
