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
// Microdetail which spans less than one pixel cannot be lit by a single
// normal: it turns into isolated specular spikes on wet stone, brushed
// metal and wet cuticles. Estimate the tilt variance of the shading normal
// over the pixel footprint and fold it into roughness instead of dropping
// the detail, so the GGX lobe widens and keeps its energy (the material
// does not simply become matte). Called once on the final G-buffer normal.
inline float surfaceRoughness(float3 normal,float rough,uint family,uint code){
    // Water and sea carry their own capillary variance and reflection model.
    // Glazed porcelain (room family, porcelain code 5) already folds its
    // pinhole and facet tilt into roughness in House.metal; folding the same
    // micro-normal variance in a second time only dulls the glaze highlight.
    // Wet stone, metal and leaves keep the unresolved-variance path (036).
    if(family==8u||family==9u||(family==2u&&code==5u))return rough;
    float3 u=safeUnit(normal);
    float3 dx=dfdx(u),dy=dfdy(u);
    // For a unit normal |dn| is the local tilt in radians. A square pixel
    // averages the linear tilt ramp, giving variance (|dx|^2+|dy|^2)/12.
    float variance=(1.f/12.f)*(dot(dx,dx)+dot(dy,dy));
    // GGX alpha = rough^2; match Light.ggx where the light's angular
    // variance is added to alpha^2. The factor 2 approximates the half
    // vector spread of a lobe convolved with the normal distribution.
    float a=rough*rough;
    float widened=sqrt(sqrt(a*a+2.f*variance));
    // Never dull an already rough surface, and stop before fully diffuse.
    return max(rough,min(widened,.86f));
}
// --------------------------------------------------------------- glazing
// Estate glass banks, mirrored from Tools/bake.mjs and Models/Gym.js. The
// two sliding leaves travel along x by width*open behind/beside the fixed
// bank, so an open door leaves a real hole at the centre of its opening.
// Indirect transport and temporal history share these tests so they agree
// on where a path is occluded by glass and where it is not.
struct GlassPath { uint z, x; };
inline float doorTransit(float e){
    return smoothstep(.004f,.03f,e)*(1.f-smoothstep(.97f,.996f,e));
}
inline GlassPath glassPath(float3 from,float3 to,constant Frame &f){
    GlassPath g={0u,0u};
    float3 d=to-from;
    if(abs(d.z)>1e-5f){
        // Terrace / lounge bank: z=18.6 fixed, z=18.636 sliding leaves.
        if((from.z-18.6f)*(to.z-18.6f)<0.f){
            float k=(18.6f-from.z)/d.z,qx=from.x+k*d.x,qy=from.y+k*d.y;
            if(qy>3.72f&&qy<7.12f&&((qx>.54f&&qx<4.95f)||(qx>7.45f&&qx<12.1f)))g.z++;
        }
        if((from.z-18.636f)*(to.z-18.636f)<0.f){
            float k=(18.636f-from.z)/d.z,qx=from.x+k*d.x,qy=from.y+k*d.y,e=f.door.x;
            if(qy>3.72f&&qy<7.12f&&((qx>4.95f-1.25f*e&&qx<6.2f-1.25f*e)||
               (qx>6.2f+1.25f*e&&qx<7.45f+1.25f*e)))g.z++;
        }
        // Court bank: z=-11.352 fixed + suite glass, z=-11.316 doors.
        if((from.z+11.352f)*(to.z+11.352f)<0.f){
            float k=(-11.352f-from.z)/d.z,qx=from.x+k*d.x,qy=from.y+k*d.y;
            bool low=(qy>.97f&&qy<3.963f)&&((qx>2.48f&&qx<8.05f)||(qx>10.1f&&qx<15.11f));
            bool high=(qy>4.5f&&qy<7.46f)&&(qx>6.25f&&qx<15.09f);
            if(low||high)g.z++;
        }
        if((from.z+11.316f)*(to.z+11.316f)<0.f){
            float k=(-11.316f-from.z)/d.z,qx=from.x+k*d.x,qy=from.y+k*d.y,e=f.door.y;
            if(qy>.97f&&qy<3.963f&&((qx>8.05f-1.025f*e&&qx<9.075f-1.025f*e)||
               (qx>9.075f+1.025f*e&&qx<10.1f+1.025f*e)))g.z++;
        }
        // Gym south glass.
        if((from.z-26.02f)*(to.z-26.02f)<0.f){
            float k=(26.02f-from.z)/d.z,qx=from.x+k*d.x,qy=from.y+k*d.y;
            if(qy>4.461f&&qy<7.419f&&qx>15.665f&&qx<23.51f)g.z++;
        }
    }
    if(abs(d.x)>1e-5f){
        // Gallery bay at x=15.665 (two storeys) and the gym west window.
        float k=(15.665f-from.x)/d.x;
        if(k>0.f&&k<1.f){
            float qy=from.y+k*d.y,qz=from.z+k*d.z;
            bool bay=qz>-11.352f&&qz<18.58f&&((qy>.96f&&qy<3.96f)||(qy>4.44f&&qy<7.44f));
            bool gym=qz>18.78f&&qz<26.02f&&qy>4.461f&&qy<7.419f;
            if(bay||gym)g.x++;
        }
    }
    return g;
}
// Which of the two sliding-door openings a segment passes through. Returned
// as (terrace at z=18.6, court at z=-11.352). A door frame sits a few
// centimetres in front of the opening, hence the 1.03 reach.
inline float2 doorCrossing(float3 from,float3 to,constant Frame &f){
    float3 d=to-from;
    if(abs(d.z)<=1e-5f)return 0.f;
    float2 hit=0.f;
    float k=(18.6f-from.z)/d.z;
    if(k>0.f&&k<1.03f){
        float3 q=from+k*d;
        if(q.y>3.68f&&q.y<7.16f&&q.x>.50f&&q.x<12.14f)hit.x=1.f;
    }
    k=(-11.352f-from.z)/d.z;
    if(k>0.f&&k<1.03f){
        float3 q=from+k*d;
        if(q.y>.93f&&q.y<4.0f&&q.x>2.44f&&q.x<15.15f)hit.y=1.f;
    }
    return hit;
}
