// A laminated pane with a weak solar-control coating on the exterior.
// Sum the internal returns, then trace one ray at the weighted position
// of the front and first rear reflections.
struct PaneOptics {
    float3 reflection;
    float3 transmission;
    float rearFraction;
    float cosGlass;
};
constant float paneThickness=.012f;
constant float glassIndex=1.52f;
inline float paneFresnel(float ci,float ct,float index){
    float s=(ci-index*ct)/(ci+index*ct);
    float p=(index*ci-ct)/(index*ci+ct);
    return .5f*(s*s+p*p);
}
inline PaneOptics paneOptics(float ci,float wet,bool outside){
    ci=saturate(ci);
    wet=saturate(wet);
    float sin2=1.f-ci*ci;
    float ct=sqrt(1.f-sin2/(glassIndex*glassIndex));
    float bare=paneFresnel(ci,ct,glassIndex);
    float outer=bare+.026f*(1.f-bare);
    if(wet>0.f){
        float cw=sqrt(1.f-sin2/(1.333f*1.333f));
        float water=paneFresnel(ci,cw,1.333f);
        float contact=paneFresnel(cw,ct,glassIndex/1.333f);
        float film=water+(1.f-water)*(1.f-water)*contact/(1.f-water*contact);
        outer=mix(outer,film+.014f*(1.f-film),wet);
    }
    // A partially absorbing solar coating can return more light to the
    // garden than to the room. Only the exterior sees its first return.
    // Its through coefficient is the same in either direction, and the
    // cavity still sees the inner face. Oblique sky and foliage gain
    // contrast without also brightening the room-side lamp reflections.
    // The garden side sees the sky, tree crowns and terrace lamps in the
    // pane. A slightly stronger solar-control return keeps those images
    // readable against the transmitted room; the emitter limiter below
    // removes the lamp peaks that the extra return would otherwise raise.
    float coating=(.078f+.050f*sin2)*(1.f-outer)*(1.f-outer)*(1.f-.30f*wet);
    float surface=outer+coating;
    float front=outside?surface:bare,back=outside?bare:outer;
    float3 path=exp(-float3(5.9f,2.3f,1.85f)*(paneThickness/ct));
    float3 gain=1.f/(1.f-bare*outer*path*path);
    float3 rear=(1.f-front)*(1.f-front)*back*path*path*gain;
    return {front+rear,(1.f-bare)*(1.f-surface)*path*gain,rear.g/(front+rear.g),ct};
}

// A reflected lamp, cove or narrow reveal can be far brighter than the
// sky, foliage or room surface it crosses, while occupying much less than
// one pixel. Limit only that high-radiance tail; broad reflections below
// the knee pass unchanged, so sky, tree crowns, curtains and furniture
// keep their contrast and a common gain preserves the emitter's colour.
// The room side sees ceiling coves through a weak front surface; the
// garden side also sees terrace posts and lit rooms. Near-normal views
// keep more of the emitter than grazing views, and damp panes diffuse it.
inline float3 paneReflection(float3 radiance,float ci,float damp,bool outside){
    float flux=dot(radiance,float3(.2126f,.7152f,.0722f));
    float head=smoothstep(.10f,.80f,ci);
    float spread=(outside?.75f:1.0f)+(outside?1.10f:1.70f)*head+.12f*damp;
    float knee=outside?.50f:.46f;
    float over=max(0.f,flux-knee);
    return radiance/(1.f+spread*over*over);
}

// Material evaluation for a secondary hit. Ray kernels have no screen
// derivatives. Approximate the footprint in world units and always choose
// an explicit mip before sampling a finish or a painting.
inline float3 reflectedBoard(texture2d<float> boards,uint tile,float2 xy,float lod){
    float2 origin=float2(tile&1u,1u-(tile>>1u))*.5f;
    float2 uv=origin+.007f+.486f*abs(2.f*fract(xy*.5f)-1.f);
    return boards.sample(clampFilter,uv,level(lod)).rgb;
}
inline float3 reflectedStone(texture2d<float> slate,float2 uv,float2 size,float lod){
    float2 coord=uv/size;
    coord.x+=.5f*fmod(abs(floor(coord.y)),2.f);
    float2 count=float2(4,5),seed=hash22(floor(coord)+float2(87.53,41.7));
    float2 orientation=2.f*step(.5f,fract(seed*14.9f))-1.f;
    float2 st=(floor(seed*count)+.5f+(fract(coord)-.5f)*orientation*float2(.923,.907))/count;
    return slate.sample(clampFilter,st,level(min(lod,4.f))).rgb;
}
inline bool reflectedGap(MeshVertex a,float2 st,float3 local,thread const Horizon &env){
    uint k=a.dye.x;
    if(a.family==4){
        if(k<=3 && a.aux.w==0){
            float2 uv=floraUV(st,k,float(a.dye.y)/255.f,0);
            return env.foliage.sample(clampFilter,uv,level(1)).a<.386f;
        }
        if(k==5){
            float seed=float(a.dye.y)/255.f,r=2.f*abs(st.x-.5f);
            float phase=st.y*(8.f+seed*4.f)-r*.86f+seed*37.f+.193f*step(.5f,st.x);
            float d=abs(fract(phase)-.5f),scar=fract(37.f*seed+floor(phase)*.632f);
            float2 gap=float2((r-.44f-.067f*scar)*7.3f,(d-.02f)*4.25f);
            return (st.y>.18f && st.y<.84f && scar>.44f && dot(gap,gap)<1.f) ||
                (r>.28f+.23f*scar && d<(.018f+.10f*r)*smoothstep(.1f,.28f,st.y) && scar>.22f);
        }
    }else if(a.family==2 && a.code==8 && local.x<15.665f && (local.z< -11.352f || (local.x<12.56f && local.z>18.58f))){
        return env.foliage.sample(clampFilter,st,level(1)).a<.445f;
    }
    return false;
}
inline float3 reflectedLeaf(MeshVertex a,float4 dye,float2 st,float lod,thread const Horizon &env){
    uint k=a.dye.r;
    float seed=dye.y,age=dye.z;
    float r=abs(st.x-.5f)*2.f,t=st.y;
    float3 pigment;
    if(a.family==5){
        if(dye.x>.74f) pigment=mix(float3(.114,.264,.196),float3(.278,.396,.198),seed);
        else pigment=dye.x>.294f?float3(.25,.213,.157):float3(.127,.194,.128);
        return linearize(pigment)*(.45f+.55f*dye.z);
    }else if(k==6 && a.aux.w>=4){
        pigment=mix(float3(.137,.307,.193),float3(.34,.448,.128),seed);
        pigment=mix(pigment,float3(.449,.551,.208),.76f*(1.f-smoothstep(.04f,.53f,age)));
        pigment*=.792f+.25f*t+.17f*noise2(st*float2(3.5,2.4)+seed*16.f);
        pigment+=float3(.14,.11,.048)*exp(-r*13.f);
    }else if(k<8 || k==17){
        float2 uv=floraUV(st,k,seed,a.aux.w);
        float3 base=env.foliage.sample(clampFilter,uv,level(min(5.5f,lod+.8f))).rgb;
        pigment=mix(base,base.g*float3(.587,.971,.58),.218f);
        pigment*=mix(float3(1.26,1.14,.99),float3(.87,.919,.841),smoothstep(.06f,.55f,age));
        pigment*=mix(float3(.65,.987,1.14),float3(1.184,.946,.864),seed);
        float rib=exp(-r*(56.f+22.f*t));
        float vein=cos((t*(15.f+12.f*seed)-r*(.71f+.42f*r)+seed*29.3f)*tau);
        float mottling=noise2(st*float2(8.17,12.3)+seed*23.87f);
        float detail=1.f-smoothstep(1.25f,4.7f,lod);
        pigment*=.836f+.196f*mix(.5f,mottling,detail)+.032f*vein*detail;
        pigment+=float3(.084,.115,.058)*rib*detail;
        if(a.aux.w==2) pigment=mix(pigment,pigment.g*float3(.66,1.07,.59),.56f);
        pigment=mix(pigment,pigment.g*float3(.89,.61,.24),
                    smoothstep(.815f,1.f,age)*smoothstep(.29f,1.f,t+.28f*r));
    }else if(k==8 || k==9 || k==16){
        float grain=noise2(st*float2(17,45)+seed);
        pigment=mix(float3(.158,.127,.091),float3(.375,.291,.212),seed)*(.78f+.39f*grain);
    }else if(k==10 || k==11){
        pigment=mix(float3(.176,.341,.123),float3(.416,.315,.121),age*.62f);
    }else if(k==12){
        pigment=mix(float3(.999,.487,.094),float3(.963,.883,.768),smoothstep(.05f,.55f,t+.21f*r));
    }else if(k==14) pigment=float3(.91,.771,.372);
    else pigment=mix(float3(.73,.076,.059),float3(.964,.542,.091),t*(k==15?1.f:.13f));
    float absorption=k<=7||k==17?.56f:1.f;
    return linearize(saturate(pigment))*mix(.37f,.96f,dye.a)*absorption;
}
// The ray at a mirror point and the ray from the real eye define a local
// tangent plane. Reflect the camera's pixel basis about it; this also works
// on a small facet of a moving ripple. Never substitute a screen-space line
// for a ray blocked by a frame, curtain or another part of the room.
inline void reflectedCove(thread float3 &color,thread float3 &add,uint k,float fx,
        float3 w,float3 n,float3 origin,float3 direction,constant Frame &f){
    bool upper=w.y>5.f;
    float ceiling=upper?7.3985f:3.9185f;
    float y=w.y-ceiling;
    if(y<-.18f || y>.0517f || origin.y>=ceiling || direction.y<=0.f)return;
    bool lamp=k==6u && abs(fx-.98f)<.001f && y>=-.0002f && y<=.0292f;
    if(!lamp && k!=0u && k!=3u)return;
    float2 lo,hi;
    if(!coveRoom(w.xz,upper,lo,hi))return;
    float2 inset=min(w.xz-lo,hi-w.xz);
    bool panel=abs(n.y)>.999f && (abs(y)<.0002f || abs(y-.0515f)<.0002f);
    bool2 axial=abs(n.xz)>.999f;
    bool wall=any(axial&(abs(inset)<.0002f));
    bool lip=y>=-.0002f && any(axial&(abs(inset-.295f)<.0002f));
    if(!(lamp||panel||wall||lip) || min(inset.x,inset.y)>1.2f)return;

    float3 incident=origin-f.eye.xyz;
    float reach=length(incident);
    incident/=max(.0001f,reach);
    float3 mirror=safeUnit(incident-direction);
    float3 eye=origin-direction*reach;
    float3 ray=direction/max(.01f,dot(incident,f.gaze.xyz));
    float3 dx=reflect(f.invViewProj[0].xyz,mirror)*(2.f*f.viewport.z);
    float3 dy=reflect(f.invViewProj[1].xyz,mirror)*(2.f*f.viewport.w);
    float h=ceiling-eye.y;
    // The near header clips the front strip seen from below the soffit.
    bool garden=lo.x>15.6f;
    float2 west=garden && eye.x<lo.x?float2(.063f,.0235f):float2(0.f);
    float2 front=!garden && !upper && eye.z>hi.y?float2(.078f,.0105f):float2(0.f);
    float2 a=coveRun(eye,ray,dx.xy,dy.xy,float2(lo.x,hi.x),float2(lo.y,hi.y),h,w.x,lamp,west);
    float2 b=coveRun(eye.zyx,ray.zyx,dx.zy,dy.zy,float2(lo.y,hi.y),float2(lo.x,hi.x),h,w.z,lamp,front);
    float2 tap=a.x*a.y>b.x*b.y?a:b;
    if(tap.y<=0.f)return;
    float3 dye=linearize(float3(255.f,191.f,112.f)/255.f);
    color=mix(color,dye*.086f,tap.x*tap.y);
    add=mix(add,dye*(2.45f*.98f*.98f*f.climate.w*tap.x),tap.y);
}

// The powder-coated metal and gasket have a much wider specular lobe than
// the clear pane. A single perfect reflection sample would join a strip
// across the two finishes. Test the ray origin on the actual frame banks.
inline float frameLampCoverage(float3 p,float3 w,float width){
    bool deck=p.y>=.95f && p.y<=4.03f;
    bool suite=p.y>=4.42f && p.y<=7.51f;
    bool bay=(deck||suite) && abs(p.x-15.665f)<.084f && p.z>=-11.54f && p.z<26.11f;
    bool terrace=abs(p.z-18.6f)<.113f && p.x>=.46f && p.x<12.1f && p.y>3.69f && p.y<7.24f;
    bool court=(deck||suite) && abs(p.z+11.352f)<.099f && p.x>=2.42f && p.x<15.16f;
    bool gym=suite && abs(p.z-26.02f)<.09f && p.x>15.6f && p.x<23.6f;
    if(!(bay||terrace||court||gym))return 1.f;
    // Same satin roughness and angular scale as frontMaterial / illuminate.
    // Convolve across the narrow axis; the long axis stays continuous.
    float spread=.443f*.393f*.393f;
    float3 path=w-p;
    return width*rsqrt(width*width+spread*spread*dot(path,path));
}

inline float3 reflectedInterior(float3 color,uint k,float2 st,float3 w,float3 n,float fx,float gloss,
        float lod,thread float3 &add,constant Frame &f,thread const Horizon &env,
        float3 origin,float3 direction,bool throughPane=false,bool fromPool=false){
    bool lounge=w.z>18.58f&&w.x<12.56f;
    bool court=w.z< -11.352f&&w.x<15.665f;
    float floorY=lounge?3.7f:(w.y>4.3f?4.44f:.96f);
    if(k==7u){
        float4 rect=float4(museumPrints[uint(clamp(round(fx),0.f,22.f))]);
        float2 uv=(rect.xy+saturate(st)*rect.zw)/float2(6144.f,4608.f);
        return linearize(env.gallery.sample(clampFilter,uv,level(min(5.f,lod))).rgb);
    }
    if(k==6u){
        add=color*(fx>0.f?2.45f*fx*fx:1.18f)*f.climate.w;
        color*=.086f;
        if(throughPane || fromPool)reflectedCove(color,add,k,fx,w,n,origin,direction,f);
        else add*=frameLampCoverage(origin,w,abs(fx-.98f)<.001f?.034f:.078f);
        return color;
    }
    if(k==14u||k==15u){
        float linen=k==14u?reflectedBoard(env.boards,2,st*float2(2.64f,.77f),lod+.55f).g:.65f;
        add=roomEmitter(k,st,displaySRGB(color),linen,f.climate.w);
        return color*.18f;
    }
    if(k==0u||k==16u){
        float3 wood=reflectedBoard(env.boards,0,st,lod);
        wood=mix(wood,float3(roomLuma(wood)),lounge?.32f:.44f);
        if(!lounge && !(court && max(max(color.r,color.g),color.b)==color.b))
            wood=mix(float3(1),wood*float3(1.88,2.14,2.48),.825f);
        color*=linearize(wood);
        if(k==16 && abs(n.y)<.6f){
            // Match the emitting strip in finishRoom. The secondary ray's
            // mip estimate uses 963 texels/m, so invert it for the footprint.
            float core=fx>3.f?.0077f:.0068f;
            float spread=length(float2(core,1.42f*exp2(lod)/963.f));
            float stripe=roomBell(w.y-floorY-fx,spread)*(core/spread);
            add=warmLED*f.climate.w*(2.86f*stripe*(1.f-smoothstep(.067f,.6f,abs(n.y))));
        }
    }else if(k==1 || k==3 || k==9){
        float2 uv=st;
        if(k==9){
            float2 cell=roomPlane(w,n)/(lounge?float2(1.22,.909):float2(1.24,1.01));
            uv=cell*float2(.67,.65)+hash22(floor(cell)+41.f);
        }
        float3 rock=reflectedBoard(env.boards,k==1?1:3,uv,lod);
        rock=mix(rock,float3(roomLuma(rock)),.31f);
        if(!lounge)rock=mix(float3(1),rock*(k==1?float3(2.47):float3(1.24,1.36,1.48)),.825f);
        color*=linearize(rock);
    }else if(k==2 || k==10 || k==13){
        float3 cloth=reflectedBoard(env.boards,2,st,lod+.55f);
        float3 woven=lounge||court?mix(cloth,float3(.803,.758,.676),.26f):
                     mix(float3(1),cloth*float3(1.25,1.37,1.48),.59f);
        if(k==2 && gloss>.315f)woven=mix(woven,float3(.91),.67f);
        color*=linearize(woven);
    }else if(k==8 && (lounge||court)){
        color*=linearize(env.foliage.sample(clampFilter,st,level(lod)).rgb);
    }else if(k==18){
        add=linearize(roomFilm(st,f.eye.w))*(1.12f*f.climate.w);
        color=float3(.037f,.038f,.04f);
    }else if(k==19 || k==4) color*=.21f;
    if(throughPane || fromPool){
        if(k==0u || k==3u)reflectedCove(color,add,k,fx,w,n,origin,direction,f);
    }else if(k==16u)add*=frameLampCoverage(origin,w,fx>3.f?.0154f:.0136f);
    return min(color,1.f);
}
