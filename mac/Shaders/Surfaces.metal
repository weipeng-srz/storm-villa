// Oriented microdetails are generated in metric space, independent of
// the camera. Dry stone, wet clear coat and leather respond differently.
inline float3 tangentNormal(float3 N,float3 p,float2 uv,float2 slope) {
    float3 a=dfdx(p),b=dfdy(p);
    float2 u=dfdx(uv),v=dfdy(uv);
    float3 e1=cross(b,N),e2=cross(N,a);
    float3 du=e1*u.x+e2*v.x,dv=e1*u.y+e2*v.y;
    float scale=rsqrt(max(1e-14f,max(dot(du,du),dot(dv,dv))));
    return safeUnit(N+(du*slope.x+dv*slope.y)*scale);
}
inline float3 capField(float2 uv,float density,float slide,float clock,float seed,float footprint){
    float2 cell=uv*density+seed;
    float column=hash21(float2(floor(cell.x),71.44));
    float velocity=slide*(.368f+2.1f*column*column);
    cell.y+=clock*velocity;
    float2 id=floor(cell),h=hash22(id);
    float2 q=fract(cell)-.263f-h*.474f;
    float lifetime=fract(h.x*91.f+clock*(.186f+.12f*h.y));
    float body=smoothstep(.01f,.25f,lifetime)*(1.f-smoothstep(.79f,1.f,lifetime));
    float radius=(.063f+.176f*fract(74.8f*h.y))*(.52f+.48f*body);
    float edge=min(.19f,.024f+.48f*footprint*density);
    q.y*=1.f-.31f*slide;
    float dist=length(q)/radius;
    float alpha=(1.f-smoothstep(radius-edge,radius+edge,length(q)))*smoothstep(.021f,.62f,fract(55.6f*h.x));
    return float3(q/radius,1.f)*alpha*(1.f-smoothstep(.43f,1.f,footprint*density));
}
inline float3 rivulet(float2 uv,float t,float wind){
    float2 p=uv*float2(12.2,1.68);
    float x=floor(p.x);
    float2 r=hash22(float2(x,813.456));
    float y=fract(p.y+r.y+t*(.184f+.47f*r.x));
    float width=.023f+.009f*r.y;
    float lane=.13f+.728f*r.y+.044f*sin(18.f*uv.y+r.x*45.f)+.013f*sin(84.f*uv.y);
    float lateral=fract(p.x)-lane;
    float2 lead=float2(lateral*1.27f,(y-.105f)*5.64f);
    float count=smoothstep(.23f,.71f,r.x+.108f*wind);
    float head=(1.f-smoothstep(.012f,.061f,length(lead)))*count;
    float line=(1.f-smoothstep(.002f,width,abs(lateral)))*smoothstep(.112f,.16f,y)*(1.f-smoothstep(.2f,.73f,y))*count;
    return float3(lead*head*18.f+float2(lateral*18.f*line,0),head+.32f*line);
}
inline float2 faceUV(float3 n,float3 w){
    float3 a=abs(n);
    return a.x>.58f?w.zy:(a.z>.58f?w.xy:w.xz);
}
inline float2 quadrant(float2 coord,float2 base) {
    return base+.006f+.488f*(1.f-abs(fract(coord*.5f)*2.f-1.f));
}
inline float3 bumpStone(texture2d<float> map,float2 st,float2 span,float3 N,float3 w,float amount){
    float2 size=1.f/float2(map.get_width(),map.get_height());
    float2 step=span*max(size,max(abs(dfdx(st)),abs(dfdy(st))));
    float l=map.sample(repeatFilter,st-float2(step.x,0)).r;
    float r=map.sample(repeatFilter,st+float2(step.x,0)).r;
    float b=map.sample(repeatFilter,st-float2(0,step.y)).r;
    float t=map.sample(repeatFilter,st+float2(0,step.y)).r;
    return tangentNormal(N,w,st,float2(l-r,b-t)*amount);
}
