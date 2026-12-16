struct Light { float4 pos,power; };
struct Geometry {
    device const MeshVertex *v;
    device const uint *ix;
    constant Rig *rigs;
    device const Light *lights;
    device const ushort *cell;
    device const WindPoint *wind;
};
inline uint lightBin(float3 w){
    int3 q=clamp(int3((w+float3(9,3.10,27))/1.5f),int3(0),int3(26,9,35));
    return uint((q.z*270+q.y*27+q.x)*16);
}
inline float3 hemispheric(float3 n){
    return mix(float3(.195,.189,.187),float3(.718,.848,1.),saturate(.51f+.49f*n.y));
}
// The planted light well between the upper lounge and the gym is open to
// the sky. It is outdoor air even though it sits past z=18.6; the strip
// under the gym roof is still open air, shaded by the eave.
inline float lightWell(float3 p){
    return smoothstep(12.66f,12.80f,p.x)*(1.f-smoothstep(15.52f,15.62f,p.x))*
           smoothstep(18.70f,18.86f,p.z)*(1.f-smoothstep(25.98f,26.12f,p.z));
}
inline float indoorAt(float3 p){
    float inside=max(max(smoothstep(18.57f,18.65f,p.z),1.f-smoothstep(-11.39f,-11.31f,p.z)),
       smoothstep(15.61f,15.71f,p.x))*(1.f-smoothstep(24.f,25.f,p.x))*smoothstep(-21.f,-20.f,p.z)*(1.f-smoothstep(7.6f,7.83f,p.y));
    return inside*(1.f-lightWell(p));
}
inline float3 irradiance(float3 p,float3 n,float inside,constant Frame &f){
    float dx=p.z< -11.35f?(-11.35f-p.z):p.z>18.6f?(p.x<12.56f?p.z-18.6f:min(p.x-15.66f,26.02f-p.z)):p.x-15.66f;
    // New target: ambient sky fill is cooler than the olive/warm ground and
    // foliage read; keep the blue in the sky shader, trim it in the fill.
    float3 sky=hemispheric(n)*f.climate.z*f.skyTint.rgb*float3(1.f,1.f,.86f);
    // 042: cool sky fill gives up ground to the practicals; the wet-stone
    // terrace and the room read warm instead of grey-blue.
    float3 outside=sky*.52f+warmLED*.075f*f.climate.w;
    float side=saturate(dot(n,breakDirection)*.82f+.18f);
    outside+=float3(.139f,.183f,.245f)*side*f.climate.z*skyBreakPower(f)*f.skyTint.rgb;
    float window=exp(-.48f*max(0.f,dx));
    // Low bounce in the sleeping rooms. Carpets and hangings absorb more
    // energy than the stone surfaces of the kitchen and gallery.
    float upper=smoothstep(4.18f,4.56f,p.y);
    float lined=upper*(1.f-smoothstep(16.f,19.f,p.z));
    float3 bounce=mix(float3(.285,.188,.112),float3(.205,.132,.078),lined);
    float3 interior=sky*(.055f+.165f*window)+bounce*f.climate.w;
    // A grazing cool fill only at the window reveals and on the faces
    // turned towards them. Preserve warm practical lights deeper inside.
    float3 opening=p.z< -11.35f?float3(0,0,1):
        p.z>18.6f&&p.x<12.56f?float3(0,0,-1):float3(-1,0,0);
    interior+=window*(.015f+.045f*saturate(dot(n,opening)))*float3(.41f,.752f,1.13f)*f.climate.z*f.skyTint.rgb;
    // 100: the flash comes from the sea break (breakDirection*range); faces
    // toward it catch more, the lee side less. No flash keeps the uniform
    // factor exactly (flashFacing returns 1 when optics.y==0).
    return mix(outside,interior,inside)+f.air.x*coldSun*(.86f-.48f*inside)*flashFacing(p,n,f);
}
inline float visibility(instance_acceleration_structure tree,float3 p,float3 d,float maxd){
    ray r;r.origin=p;r.direction=d;r.min_distance=.002f;r.max_distance=max(.003f,maxd);
    intersector<triangle_data,instancing> cast;
    cast.accept_any_intersection(true);
    cast.assume_geometry_type(geometry_type::triangle);
    auto result=cast.intersect(r,tree,0xffu);
    return result.type==intersection_type::none?1.f:0.f;
}
// One test for every opening the raster pass cuts through foliage: split
// blade holes (k=5), age tears, dormant alpha-cut sheets and the family-5
// canopy mottling. The ray kernels interpolate the same per-vertex fields
// as the fragment shader and skip a gap; shadows pass full light through it.
// `view` points from the hit back along the ray (toward its origin).
inline bool reflectedHitGap(MeshVertex a,MeshVertex b,MeshVertex c,float3 bary,
        float2 st,float3 point,uint part,uint index,float3 view,
        thread const Geometry &scene,thread const Horizon &env){
    uint k=a.dye.x;
    if(a.family==4u){
        float layer=float(a.aux.w);
        if(layer==3.f)return false;
        float4 dye=((1.f-bary.x-bary.y)*float4(a.dye)+bary.x*float4(b.dye)+bary.y*float4(c.dye))/255.f;
        if(k<=3u && layer==0.f)
            return env.foliage.sample(clampFilter,floraUV(st,k,dye.y,0),level(1)).a<floraAlphaCut(0.f);
        return floraLeafGap(k,layer,st,dye.y,dye.z,0.f);
    }
    if(a.family==5u){
        float4 dye=((1.f-bary.x-bary.y)*float4(a.dye)+bary.x*float4(b.dye)+bary.y*float4(c.dye))/255.f;
        if(dye.x<=.74f)return false;
        float3 stable=(1.f-bary.x-bary.y)*float3(a.p)+bary.x*float3(b.p)+bary.y*float3(c.p);
        float3 n=normalize(bary.x*float3(a.norm.xyz)+bary.y*float3(b.norm.xyz)+bary.z*float3(c.norm.xyz));
        if(scene.rigs[part].index.y!=0)
            n=safeUnit(bary.x*branchNormal(scene.wind[scene.ix[index]].normal)
                      +bary.y*branchNormal(scene.wind[scene.ix[index+1]].normal)
                      +bary.z*branchNormal(scene.wind[scene.ix[index+2]].normal));
        n=safeUnit((scene.rigs[part].matrix*float4(n,0)).xyz);
        n=faceViewer(n,view);
        return floraGroveGap(dye.x,stable,dye.y,dye.w,n,view,0.f);
    }
    // The lounge flower arrangements use cutout leaves in the static
    // joinery mesh (family 2 code 8). Their atlas alpha matches the raster.
    if(a.family==2u && a.code==8u && point.x<15.665f &&
       (point.z< -11.352f || (point.x<12.56f && point.z>18.58f)))
        return env.foliage.sample(clampFilter,st,level(1)).a<.445f;
    return false;
}
// The same backlit transmittance the main light pass gives a leaf, so a
// reflected leaf is not darker than the one seen directly.
inline float secondaryTransmission(MeshVertex a,float4 dye,uint fam,float lower,float rim,
                                   float t,float access){
    if(fam==4u){
        uint kk=a.dye.x;
        float age=dye.z;
        if(kk<8u || kk==17u){
            bool fan=(kk==6u && a.aux.w>=5u);
            float breadth=smoothstep(.023f,.146f,float(a.code)*.001f);
            // Rays share the raster leaf's age, tissue, face and exposure
            // terms. Relief/pore modulation needs screen derivatives and
            // stays averaged out (bundles=1, individual=0, damage=0).
            float tissue=floraTraits(kk,breadth,fan).y
                +.176f*(1.f-smoothstep(.044f,.428f,age))
                -.128f*smoothstep(.652f,.997f,age);
            float basal=1.f-smoothstep(0.f,.723f,t);
            float thin=.102f*lower+.148f*rim+.046f*(1.f-basal);
            float veil=mix(.74f,1.f,smoothstep(.19f,.876f,access));
            return clamp((tissue+thin)*mix(.84f,1.f,lower)*veil,.11f,.843f);
        }
        if(kk>=12u && kk<=15u)return kk==14u?.081f:.538f-.222f*age;
        if(kk==10u)return .082f;
        return 0.f;
    }
    if(fam==5u)return dye.x>.74f?(.134f+.196f*dye.z+.053f):0.f;
    return 0.f;
}

inline float2 lampVisibility(instance_acceleration_structure tree,thread const Geometry &scene,
    thread const Horizon &env,float3 p,float3 vector,float stop,float floorWeight,bool detailed) {
    float len=length(vector);
    if(len<=stop+.002f)return float2(1,0);
    float3 direction=vector/len;
    if(!detailed)return float2(visibility(tree,p,direction,len-stop),0);
    ray r;r.origin=p;r.direction=direction;r.min_distance=.0015f;r.max_distance=len-stop;
    intersector<triangle_data,instancing> cast;
    cast.assume_geometry_type(geometry_type::triangle);
    auto hit=cast.intersect(r,tree,0xffu);
    if(hit.type==intersection_type::none)return float2(1,0);
    float d=hit.distance;
    float nearBlock=1.f-smoothstep(.009f,.115f,d);
    uint part=hit.instance_id;
    // The lounge flower arrangements use cutout leaves in the static
    // joinery mesh. Check the blocker location, even for a ray from outside.
    float3 point=p+direction*d;
    bool cutoutRoom=point.x<15.665f && (point.z< -11.352f || (point.x<12.56f && point.z>18.58f));
    if(scene.rigs[part].index.y==0 && floorWeight<=0.f && !cutoutRoom)return float2(0,nearBlock);
    uint index=scene.rigs[part].index.x+3u*hit.primitive_id;
    MeshVertex a=scene.v[scene.ix[index]];
    MeshVertex b=scene.v[scene.ix[index+1]],c=scene.v[scene.ix[index+2]];
    float2 bc=hit.triangle_barycentric_coord;
    float2 st=(1.f-bc.x-bc.y)*a.uv+bc.x*b.uv+bc.y*c.uv;
    float3 bary=float3(1.f-bc.x-bc.y,bc.x,bc.y);
    bool roomLeaf=a.family==2u && a.code==8u && cutoutRoom;
    if(roomLeaf || a.family==4 || a.family==5){
        uint k=a.dye.x;
        bool blade=roomLeaf || (a.family==4 ? (k<8u || (k>=12u && k<=15u) || k==17u) : k>188u);
        if(!blade)return float2(0,nearBlock);
        // Match the actual openings in split, torn, alpha-cut and canopy
        // leaves through the shared helpers. Never transmit through a
        // second leaf, a stem or a wall behind a gap. Family 5 keeps its
        // baked exposure in dye.z; dye.w is flutter, not exposure.
        float4 dye=((1.f-bary.x-bary.y)*float4(a.dye)+bary.x*float4(b.dye)+bary.y*float4(c.dye))/255.f;
        // Use the transmittance helper shared with the reflection path so a
        // blade that glows when backlit also casts a matching shadow: thin
        // species/petals pass more, leathery ones pass less, and flower age
        // darkens the transmitted light.
        float layer=float(a.aux.w);
        float leafBack=layer==2.f?1.f:(layer==3.f?.35f:0.f);
        float pass=roomLeaf ? .092f : secondaryTransmission(a,dye,a.family,leafBack,
            layer==3.f?1.f:0.f,st.y,dye.w)*((a.family==4u||a.family==5u)?.83f:1.f);
        if(reflectedHitGap(a,b,c,bary,st,point,part,index,-direction,scene,env))pass=1.f;
        float left=r.max_distance-d;
        if(left>.004f)pass*=visibility(tree,point,direction,left);
        return float2(pass,nearBlock*(1.f-pass));
    }
    // A diffuse array of ceiling fixtures softens a table shadow as the
    // blocker rises. Only loose furnishings may transmit: hit height alone
    // cannot tell a low table from a partition, door casing or full-height
    // cabinet. Probe the same sight line just above the softening band;
    // fixed construction continues toward the light and stays opaque.
    bool furnishing=a.family==2u && (a.code<=5u || (a.code>=10u && a.code<=12u));
    float height=d*direction.y;
    float furniture=furnishing ? 1.f-smoothstep(.93f,1.34f,height) : 0.f;
    if(furniture>.001f && floorWeight>0.f){
        // Probe from the hit raised to the top of the band, aimed at the
        // same light. A high hit must not overshoot the lamp into the slab.
        float rise=1.46f-height;
        float3 lift=point+float3(0,rise,0);
        float3 vec=p+vector-lift;
        float span=length(vec);
        if(span<=stop+.012f)return float2(0,nearBlock);
        float3 pd=vec/span;
        float3 probe=lift-pd*.006f;
        // Clear above the band: furniture ends below the ceiling array.
        // Still blocked: a wall, casing, slab or full-height cabinet.
        if(visibility(tree,probe,pd,span-stop-.006f)<.5f)
            return float2(0,nearBlock);
    }
    return float2(floorWeight*furniture*.79f*smoothstep(.032f,.735f,d),nearBlock);
}
// A shade presents a disc to the receiver. A recessed downlight instead
// presents the foreshortened aperture of a horizontal fixture.
inline void lampAxes(float3 l,float radius,bool down,thread float3 &a,thread float3 &b){
    float3 t=float3(1,0,0),u=float3(0,0,1);
    if(!down){
        // Keep the sample orientation continuous across a wall lamp's
        // equator. Change pole only very close to its upward axis.
        float signY=l.y<-.96f ? -1.f : 1.f;
        float k=-1.f/(signY+l.y);
        t=float3(1.f+signY*k*l.x*l.x,-signY*l.x,signY*k*l.x*l.z);
        u=float3(k*l.x*l.z,-l.z,signY+k*l.z*l.z);
    }
    a=(.516f*t+.313f*u)*radius;
    b=(.516f*u-.313f*t)*radius;
}
inline float3 fogMix(float3 c,float3 dir,float dist,constant Frame &f){
    float fog=1.f-exp(-max(0.f,dist-6.f)*(.00285f+.0031f*f.climate.x));
    return mix(c,float3(.095,.151,.211)*f.climate.z,fog);
}
// Angular Fresnel response for unpolarised light crossing air to water.
inline float liquidFresnel(float ci){
    ci=saturate(ci);
    float ct=sqrt(.437219f+.562781f*ci*ci);
    float s=(ci-1.333f*ct)/(ci+1.333f*ct);
    float p=(1.333f*ci-ct)/(1.333f*ci+ct);
    return .5f*(s*s+p*p);
}
// The pool and the open sea are rasterised only; neither is in the ray tree.
// Secondary rays (wet stone, wet risers, the coping, glass and rough
// reflection lobes) that reach the water used to pass through it to the
// terrain or the horizon, so the pool never appeared in a wet reflection and
// glass could not mirror the sea. Intersect the two rest surfaces
// analytically and take the nearest hit. Shading stays single-bounce: the
// reflected sky plus a warm lamp fill at the water point, so no recursion,
// extra BLAS or Renderer binding is needed.
inline bool waterReflection(float3 origin,float3 d,float limit,constant Frame &f,
                            thread const Horizon &env,thread const Geometry &scene,
                            thread float3 &out) {
    if(d.y>-.0005f || origin.y<.0002f)return false;
    uint kind=0u;
    float dist=limit;
    // Pool surface: the flat rest plane y=0 inside the sheared basin. Waves
    // move it by millimetres, which is below the reflection tolerance.
    if(origin.y>0.f){
        float t=-origin.y/d.y;
        if(t>.004f && t<dist){
            float2 st=waveBasin((origin+d*t).xz);
            if(st.x>=0.f && st.x<=8.25f && st.y>=0.f && st.y<=8.76f){dist=t;kind=1u;}
        }
    }
    // Open sea: Shelf.js fans the swell out at its rest height of -26 m,
    // 23.5 m from (1,7) to the 946 m horizon over +-89.8 degrees; the vertex
    // shader only moves it by wave heights, so the rest fan is the proxy.
    if(kind==0u && origin.y>-26.f){
        float t=(-26.f-origin.y)/d.y;
        if(t>.004f && t<dist){
            float3 p=origin+d*t;
            float2 q=p.xz-float2(1.f,7.f);
            float rad=length(q);
            if(rad>=23.5f && rad<=946.f && abs(atan2(q.y,-q.x))<=1.567f){dist=t;kind=2u;}
        }
    }
    if(kind==0u)return false;
    float3 Nw=float3(0,1,0);
    float3 R=reflect(d,Nw);
    R.y=max(R.y,.006f);
    R=safeUnit(R);
    float3 sky=horizonLight(R,f,env,.51f,false);
    float fresnel=liquidFresnel(saturate(-d.y));
    float3 daylight=f.climate.z*f.skyTint.rgb+coldSun*(1.65f*f.air.x);
    float3 body=kind==1u?float3(.018f,.047f,.055f):float3(.009f,.029f,.036f);
    body*=daylight;
    body+=warmLED*(kind==1u?.07f:.012f)*f.climate.w;
    // Lamps above the water (cove strips, lanterns) light the surface from
    // the same light grid as the raster water; fixtures below the pool
    // surface are folded into the pool body term above.
    float3 w=origin+d*dist;
    float3 warm=0.f;
    uint base=lightBin(w);
    for(uint j=0;j<5;j++){
        uint id=scene.cell[base+j];
        if(id>=f.stats.y)break;
        Light bulb=scene.lights[id];
        float3 dir=bulb.pos.xyz-w;
        float l=dot(dir,dir);
        if(l>29.f)continue;
        float3 toward=dir*rsqrt(l+.0001f);
        warm+=warmLED*bulb.pos.w*saturate(toward.y)*f.climate.w/(.22f+l);
    }
    out=fogMix(mix(body+warm,sky,fresnel),d,dist,f);
    return true;
}
inline float3 secondaryImpl(float3 origin,float3 d,instance_acceleration_structure tree,
    thread const Geometry &scene,constant Frame &f,thread const Horizon &env,
    bool throughPane,bool fromPool,float poolNarrow) {
    ray r;r.origin=origin;r.direction=d;r.min_distance=.004f;r.max_distance=154.f;
    intersector<triangle_data,instancing> cast;
    cast.assume_geometry_type(geometry_type::triangle);
    auto hit=cast.intersect(r,tree,0xffu);
    float3 water;
    if(hit.type==intersection_type::none){
        if(waterReflection(origin,d,1.e9f,f,env,scene,water))return water;
        return horizonLight(d,f,env,.51f,false);
    }
    uint part,index;
    MeshVertex a,b,c;
    float2 bc,st;
    for(uint layer=0;layer<5;layer++){
        part=hit.instance_id;
        index=scene.rigs[part].index.x+3*hit.primitive_id;
        a=scene.v[scene.ix[index]];b=scene.v[scene.ix[index+1]];c=scene.v[scene.ix[index+2]];
        bc=hit.triangle_barycentric_coord;
        st=(1.f-bc.x-bc.y)*a.uv+bc.x*b.uv+bc.y*c.uv;
        float3 bary=float3(1.f-bc.x-bc.y,bc.x,bc.y);
        // Age tears and family-5 canopy openings are now holes for rays too.
        if(layer==4 || !reflectedHitGap(a,b,c,bary,st,origin+d*hit.distance,part,index,-d,scene,env))break;
        r.min_distance=hit.distance+.00043f;
        hit=cast.intersect(r,tree,0xffu);
        if(hit.type==intersection_type::none){
            if(waterReflection(origin,d,1.e9f,f,env,scene,water))return water;
            return horizonLight(d,f,env,.51f,false);
        }
    }
    // The water proxy is opaque and has no leaf gaps; a nearer tree hit still
    // wins, and the returned radiance is fogged over the water distance.
    if(waterReflection(origin,d,hit.distance,f,env,scene,water))return water;
    float3 w=origin+d*hit.distance;
    float3 rawN=normalize(float3((1.f-bc.x-bc.y)*float3(a.norm.xyz)+bc.x*float3(b.norm.xyz)+bc.y*float3(c.norm.xyz)));
    if(scene.rigs[part].index.y!=0){
        rawN=safeUnit((1.f-bc.x-bc.y)*branchNormal(scene.wind[scene.ix[index]].normal)+
            bc.x*branchNormal(scene.wind[scene.ix[index+1]].normal)+
            bc.y*branchNormal(scene.wind[scene.ix[index+2]].normal));
    }
    rawN=safeUnit((scene.rigs[part].matrix*float4(rawN,0)).xyz);
    float3 n=faceViewer(rawN,-d);
    uint fam=a.family,k=a.code;
    float4 dye=((1.f-bc.x-bc.y)*float4(a.dye)+bc.x*float4(b.dye)+bc.y*float4(c.dye))/255.f;
    float3 color=linearize(dye.rgb);
    float3 add=0.f;
    float leafSheen=0.f;
    float leafTransmission=0.f;
    float fx=float(a.fx.x);
    float lod=clamp(log2(max(1.f,(distance(f.eye.xyz,origin)+hit.distance)*963.f*f.viewport.w)),.0f,5.f);
    if(fam==0 || fam==3){
        float2 uv=faceUV(n,w),size=fam==0?float2(.94,.618):float2(.746,.294);
        float3 stone=reflectedStone(env.slate,uv,size,lod);
        color=linearize(mix(stone,float3(roomLuma(stone)),.32f)*(fam==0?.81f:.722f));
    }else if(fam==1){
        float2 uv=faceUV(n,w);
        if(k==2||k==7){
            float2 axis=k==7?uv.yx:uv;
            float2 planks=quadrant(axis*float2(.662,1.32)+float2(hash21(float2(floor(axis.y*8.627f),.812)),0),float2(0,.5));
            color=linearize(env.boards.sample(clampFilter,planks,level(lod)).rgb*float3(.891,.798,.724));
        }else if(k==1)color=float3(.013,.016,.019);
        else if(k==6||k==9)color=float3(.185,.103,.042);
        else if(k==3){color=float3(.24,.18,.09);add=warmLED*3.4f*f.climate.w;}
        else{
            float2 grain=quadrant(uv*(k==12?float2(.75,1.14):float2(.67,.79)),float2(.5,.5));
            float3 mineral=env.boards.sample(clampFilter,grain,level(lod)).rgb;
            color=linearize(mix(mineral,float3(roomLuma(mineral)),.36f)*float3(.82,.847,.915));
        }
    }else if(fam==2){
        color=reflectedInterior(color,k,st,w,n,fx,float(a.norm.w),lod,add,f,env,origin,d,throughPane,fromPool);
    }else if(fam==4||fam==5){
        // Face identity and rest position are interpolated so the reflected
        // blade matches the raster lower/back and canopy mottle.
        float layer=float(a.aux.w);
        float back=layer==2.f?1.f:(layer==3.f?.35f:floraFace(safeUnit(rawN),n));
        leafTransmission=secondaryTransmission(a,dye,fam,back,layer==3.f?1.f:0.f,st.y,dye.w);
        float3 stable=(1.f-bc.x-bc.y)*float3(a.p)+bc.x*float3(b.p)+bc.y*float3(c.p);
        // The wet path returns (rgb, weather-side water-film sheen); the
        // sheen is added as emission below, like the raster cuticle.
        float4 lw=reflectedLeafWet(a,dye,st,lod,back,stable,n,d,w,env,f);
        color=lw.rgb;
        leafSheen=lw.a;
    }
    if(fam==10){color=float3(.018);if(k==1)add=warmLED*4.84f*f.climate.w;}
    float3 light=irradiance(w,n,indoorAt(w),f);
    // Round50 A03: reflected foliage ambient carries a mild yellow-green
    // cast (the global sky fill already trims blue; keep this gentle so
    // glass/pool leaves match the clump instead of over-saturating).
    if(fam==4u)light*=float3(1.f,1.025f,.90f);
    uint base=lightBin(w);
    for(uint j=0;j<5;j++){
        uint id=scene.cell[base+j];if(id>=f.stats.y)break;
        Light L=scene.lights[id];
        float3 dir=L.pos.xyz-w;
        float l=dot(dir,dir);
        if(l>29.f)continue;
        float3 toward=dir*rsqrt(l+.0001f);
        float facing=dot(n,toward);
        float lambert=saturate(facing)+((fam==4||fam==5)?leafTransmission*.83f*saturate(-facing):0.f);
        float cone=L.power.x==1.f?.056f+2.07f*pow(saturate(toward.y),4.6f):1.f;
        float power=L.pos.w*cone*lambert*f.climate.w/(.22f+l);
        if(j<(f.lens.y>2.5f?3u:1u) && power>.052f && facing>.01f){
            float stop=L.power.y*((L.power.x==0.f && abs(L.power.y-.148f)<.001f)?2.28f:1.55f);
            power*=.08f+.92f*visibility(tree,w+n*.0024f,toward,sqrt(l)-max(.068f,stop));
        }
        light+=warmLED*power;
    }
    if((fam==4u||fam==5u) && leafTransmission>.08f){
        // Mirror the raster sky/cloud transmission at Light.illuminate;
        // a leaf in glass, water or a canopy reflection keeps its backlit
        // glow. Ray kernels have no irradiance-map support, so use 1.
        float3 zenith=normalize(breakDirection);
        float opposite=saturate(dot(-n,zenith));
        light+=(.064f+.168f*opposite)*leafTransmission*f.climate.z
              *float3(.764f,1.046f,.761f);
    }
    float3 sky=hemispheric(reflect(d,n))*(.092f*f.climate.z)*f.skyTint.rgb;
    if((fam==4 && (a.dye.x<=7 || a.dye.x>11)) || (fam==5 && dye.x>.74f)){
        float wet=floraWetness(f);
        // Family 5 stores flutter in dye.w; its covered fraction is dye.z.
        float exposed=saturate(.18f+.71f*n.y+.28f*(fam==4u?dye.w:dye.z));
        float glint=.084f+.49f*fresnel(saturate(-dot(d,n)));
        // Retained wetness keeps the wet cuticle glossy after the shower
        // stops; the old term used only the instantaneous rain intensity.
        // The broadened film lobe stands in for sub-pixel beads here.
        float film=wet*smoothstep(.12f,.72f,exposed);
        add+=sky*(glint+.55f*film)*exposed*wet;
        // A blade's dielectric cuticle reflects the sky even when no water
        // film is resolved. The raster leaf always gets that term (the
        // reflectance at the end of illuminate, which is not gated by wet or
        // exposed); here it arrived only through the wet glint above, so a
        // dry or sheltered leaf seen in glass, pool water or another leaf
        // had no grazing Fresnel rim. Keep the wet/exposed midpoint on the
        // existing path and add only the dry fraction with the raster's own
        // reflectance formula and floraCuticle's dry finish terms, so this
        // does not duplicate the wet-film path.
        float leafDry=1.f-wet*exposed;
        bool leafFace=fam==5u || a.dye.x<=7u || a.dye.x==17u;
        if(leafDry>0.f && leafFace){
            float leafBack=float(a.aux.w)==2.f?1.f
                :(float(a.aux.w)==3.f?.35f
                :floraFace(safeUnit(rawN),n));
            // Dry floraCuticle at the clump-average wax .55:
            // rough=.676-.177*.55+.068*lower, coat=.047+.079*.55-.046*lower.
            // Family-5 crowns are rougher (.716) and have no dry coat.
            float leafRough=fam==5u?.716f:.5787f+.068f*leafBack;
            float leafCoat=fam==5u?0.f:.0905f-.046f*leafBack;
            float leafRim=fresnel(saturate(-dot(d,n)));
            float3 leafF=(float3(.039f)*(1.f-leafRim)
                         +(1.f-.92f*leafRough)*leafRim)
                         *(1.f-.8f*leafRough*leafRough);
            leafF+=leafCoat*(.043f+.29f*leafRim)*(1.f-leafF);
            // sky already carries the .092 sky weight (the raster analytic
            // reflection uses .186), and mix(.37,.96,dye.a) is the same
            // baked occlusion reflectedLeafWet applies to the blade.
            add+=sky*2.f*leafF*leafDry*mix(.37f,.96f,dye.a);
        }
        // Same weather-side film sheen as floraCuticle (064 QA-L-04), so a
        // leaf seen in glass or pool water keeps its highlights. Only
        // family-4 blades return a non-zero value (palms excluded).
        // New target 064: wet-leaf highlights are yellow-green, not cyan;
        // mirror Botany.floraCuticle's emission tint (A03). Keep strength.
        if(leafSheen>0.f)add+=floraSheen*leafSheen*(f.climate.z*f.skyTint.rgb+f.air.x);
    }
    if(fromPool && poolNarrow<1.f){
        // A cove diffuser or lamp bulb fills only part of the pool's rough
        // reflection lobe. The traced ray still establishes visibility, but
        // the returned emitter radiance is weighted by the coverage that the
        // water pass pre-integrated over the pixel and the lobe.
        bool narrow=fam==10u || (fam==1u && k==3u) || (fam==2u && k!=18u);
        if(narrow)add*=poolNarrow;
    }
    return fogMix(color*light+add,d,hit.distance,f);
}
inline float3 secondary(float3 origin,float3 d,instance_acceleration_structure tree,
    thread const Geometry &scene,constant Frame &f,thread const Horizon &env,
    bool throughPane=false,bool fromPool=false) {
    return secondaryImpl(origin,d,tree,scene,f,env,throughPane,fromPool,1.f);
}
inline float3 ggx(float3 n,float3 v,float3 l,float3 f0,float rough,float sourceVariance){
    float3 h=safeUnit(v+l);
    float nv=max(.004f,dot(n,v)),nl=saturate(dot(n,l)),nh=saturate(dot(n,h)),vh=saturate(dot(v,h));
    // Filter the direct highlight over the lamp's apparent angular
    // diameter. The half-vector spreads half as far as the incident ray.
    float a=max(.008f,rough*rough),a2=min(1.f,a*a+sourceVariance);
    float den=nh*nh*(a2-1.f)+1.f;
    float D=a2/max(.000001f,pi*den*den);
    float vis=.5f/max(.00001f,nl*sqrt(nv*nv*(1.f-a2)+a2)+nv*sqrt(nl*nl*(1.f-a2)+a2));
    return min(float3(6.f),mix(f0,float3(1),fresnel(vh))*D*vis);
}
kernel void illuminate(constant Frame &f [[buffer(0)]],constant Rig *rigs [[buffer(1)]],
   device const MeshVertex *pts [[buffer(2)]], device const uint *indices [[buffer(3)]],
   device const Light *lights [[buffer(4)]],instance_acceleration_structure tree [[buffer(5)]],
   device const ushort *cells [[buffer(6)]],device const WindPoint *wind [[buffer(7)]],
   device uint4 *lampCache [[buffer(9)]],
   texture2d<half,access::read> baseColor [[texture(0)]],texture2d<half,access::read> normals [[texture(1)]],
   texture2d<half,access::read> glow [[texture(2)]],texture2d<half,access::read> properties [[texture(3)]],
   depth2d<float,access::read> depth [[texture(4)]],texture2d<half,access::write> out [[texture(5)]],
   texture2d<float> pano [[texture(6)]],texture2d<float> shore [[texture(7)]],texture2d<float> sea [[texture(8)]],
   texture3d<float> sky [[texture(11)]],
   texture2d<float> boards [[texture(13)]],texture2d<float> slate [[texture(14)]],
   texture2d<float> foliage [[texture(15)]],texture2d<float> gallery [[texture(16)]],
   texture2d<half,access::read> irradianceMap [[texture(12)]],
   uint2 id [[thread_position_in_grid]]){
    if(any(id>=uint2(f.viewport.xy)))return;
    uint pixel=id.y*uint(f.viewport.x)+id.x;
    uint plane=uint(f.viewport.x)*uint(f.viewport.y);
    bool keepLamps=f.optics.z>=0.f && f.optics.w==0.f && (f.lens.y==1.f || f.lens.y==2.f);
    if(keepLamps && f.optics.z==0.f)lampCache[pixel]=uint4(0u);
    Horizon env={pano,shore,sea,sky,boards,slate,foliage,gallery};
    Geometry scene={pts,indices,rigs,lights,cells,wind};
    float2 uv=(float2(id)+.5f)*f.viewport.zw;
    float z=depth.read(id);
    float3 w=reconstruct(uv,z,f.invViewProj);
    float3 V=normalize(f.eye.xyz-w);
    float2 rng=hash22(float2(id)+float(f.optics.w>.5f?(f.stats.x%64):0u)*float2(17.347,41.837));
    if(z<=0.f){
        float3 air=horizonLight(-V,f,env,rng.y,true);
        out.write(half4(half3(air),1),id);return;
    }
    float4 color=float4(baseColor.read(id)),nm=float4(normals.read(id)),emit=float4(glow.read(id));
    float4 features=float4(properties.read(id));
    uint group=uint(round(features.z*255.f));
    float3 N=safeUnit(nm.xyz);
    float metal=nm.w,rough=clamp(color.w,.02f,1.f),coat=saturate(emit.w);
    float3 albedo=color.rgb;
    float inner=indoorAt(w);
    float ao=features.x;
    float3 offset=w+N*clamp(length(f.eye.xyz-w)*.000094f,.0016f,.0077f);
    float3 F0=mix(float3(.039),albedo,metal);
    float3 key=irradiance(w,N,inner,f);
    // Round50 A03: mild yellow-green foliage ambient (the global sky fill
    // already trims blue); direct warm lamps and map fill untouched by hue.
    if(group==4u)key*=float3(1.f,1.025f,.90f);
    float3 specular=0.f;
    float3 rayDir=reflect(-V,N);
    float rim=fresnel(saturate(dot(N,V)));
    float3 F=mix(F0,float3(1),rim);
    bool water=group==8 || group==9;
    float support=1.f;
    if(!water && f.lens.y>.5f){
        float4 field=float4(irradianceMap.read(id));
        if(field.a>=0.f){
            support=smoothstep(.01f,.977f,field.a);
            float solidity=group==4?.826f:group==5?.664f:1.f;
            float ambient=(.282f+.718f*support);
            float3 illuminated=key*(.542f*ambient)+field.rgb*(.726f*(.54f+.46f*support));
            key=mix(key,illuminated,solidity);
            ao*=mix(1.f,.45f+.55f*support,solidity);
        }
    }
    if(!water){
       uint start=lightBin(w);
       float floorY=w.z>18.58f&&w.x<12.56f?3.7f:(w.y>4.3f?4.44f:.96f);
       float ground=inner*smoothstep(.69f,.90f,N.y)*(1.f-smoothstep(.055f,.102f,abs(w.y-floorY)));
       float closeView=1.f-smoothstep(11.f,26.f,length(w-f.eye.xyz));
       float contact=0.f,totalWeight=0.f;
       float3 direct=0.f;
       // Reuse only the lamp integral. Neither the indirect contribution
       // nor the final radiance (which include live weather) is stored.
       uint zone=0u;
       if(keepLamps && group==2u)zone=roomVolume(w);
       uint4 lampKey=uint4(as_type<uint>(z),as_type<uint>(half2(nm.xy)),as_type<uint>(half2(nm.zw)),as_type<uint>(support));
       uint4 finish=uint4(as_type<uint>(half2(color.xy)),as_type<uint>(half2(color.zw)),
                          as_type<uint>(features.y),1u);
       bool reused=false;
       float nearField=0.f;
       if(zone && f.optics.z>.5f && all(lampCache[pixel]==lampKey) && all(lampCache[pixel+plane]==finish)){
           float4 field=as_type<float4>(lampCache[pixel+plane*2u]);
           direct=field.xyz;
           nearField=field.w;
           specular=as_type<float4>(lampCache[pixel+plane*3u]).xyz;
           reused=true;
       }
        if(!reused){
           uint shadowBudget=f.lens.y>=2.5f?16u:(f.lens.y>=1.5f?7u:2u);
           uint areaBudget=f.lens.y>=2.5f?3u:(f.lens.y>=1.5f?1u:0u);
           uint lampCount=f.climate.w>0.f ? 16u : 0u;
           // Stage 1: evaluate the candidates and rank them by the energy
           // they actually deliver here. The light bin is ordered for its
           // cell centre, not for this pixel; the limited shadow rays should
           // guard the lights that light this point.
           uint slot[16];
           float candidateEnergy[16],candidateBoundary[16],candidateSoft[16];
           uint candidateCount=0u;
           for(uint j=0;j<lampCount;j++){
              uint index=cells[start+j];if(index>=f.stats.y)break;
              Light bulb=lights[index];
              float3 delta=bulb.pos.xyz-w;
              float range2=dot(delta,delta);
              if(range2>29.f)continue;
              float len=sqrt(.00001f+range2);
              float3 l=delta/len;
              float facing=dot(N,l);
              float nL=saturate(facing)+features.y*saturate(-facing)*.83f;
              if(nL<.001f)continue;
              bool down=bulb.power.x==1.f;
              float sourceInside=indoorAt(bulb.pos.xyz);
              float spill=(1.f-inner)*sourceInside;
              float cone=down?.049f+2.26f*pow(saturate(l.y),4.85f):1.f;
              // A small broad lobe lets recessed lights reach the paving at
              // oblique angles. Keep the same integrated downward flux.
              if(down && spill>0.f){
                  float broad=.042f+1.003f*pow(saturate(l.y),1.55f);
                  cone=mix(cone,broad,.71f*spill);
              }
              // The rear of a recessed fixture cannot light the soffit.
              if(down)cone*=smoothstep(-.035f,.125f,l.y);
              float falloff=1.f-smoothstep(12.f+6.f*spill,29.f,range2);
              float power=bulb.pos.w*cone*f.climate.w*falloff/(range2+.175f);
              bool linenBulb=bulb.power.x==0.f && abs(bulb.power.y-.148f)<.001f;
              if(linenBulb)power*=.57f+.43f*smoothstep(.27f,.83f,abs(l.y));
              if(power<.002f)continue;
              float boundary=abs(sourceInside-inner);
              float energy=power*nL;
              // Eligibility depends on the incident light, independent of
              // high-frequency colour variation in a stone finish.
              float soft=closeView*smoothstep(.14f,.32f,energy)
                        *smoothstep(.012f,.036f,bulb.power.y/len);
              slot[candidateCount]=j;
              candidateEnergy[candidateCount]=energy;
              candidateBoundary[candidateCount]=boundary;
              candidateSoft[candidateCount]=soft;
              candidateCount++;
           }
           // Same-room lights first: a cross-boundary ray can only pass
           // through a window or opening. Ties keep the bin order.
           for(uint a=1u;a<candidateCount;a++){
              uint aSlot=slot[a];
              float aEnergy=candidateEnergy[a],aBoundary=candidateBoundary[a],aSoft=candidateSoft[a];
              float aKey=aEnergy*(1.f-aBoundary);
              uint k=a;
              while(k>0u){
                  if(candidateEnergy[k-1u]*(1.f-candidateBoundary[k-1u])>=aKey)break;
                  slot[k]=slot[k-1u];
                  candidateEnergy[k]=candidateEnergy[k-1u];
                  candidateBoundary[k]=candidateBoundary[k-1u];
                  candidateSoft[k]=candidateSoft[k-1u];
                  k--;
              }
              slot[k]=aSlot;candidateEnergy[k]=aEnergy;
              candidateBoundary[k]=aBoundary;candidateSoft[k]=aSoft;
           }
           // Stage 2: trace the shadow rays in ranked order, then spend the
           // aperture taps on the strongest traced light that actually casts
           // or nearly touches a shadow here.
           float2 shadowOf[16];
           uint tracedMask=0u;
           for(uint k=0;k<candidateCount;k++){
              shadowOf[k]=float2(0);
              if(shadowBudget==0u)break;
              uint index=cells[start+slot[k]];
              Light bulb=lights[index];
              float energy=candidateEnergy[k];
              float boundary=candidateBoundary[k];
              if(energy<=mix(.012f,.005f,boundary))continue;
              float3 delta=bulb.pos.xyz-w;
              float range2=dot(delta,delta);
              float len=sqrt(.00001f+range2);
              float3 l=delta/len;
              float facing=dot(N,l);
              bool backlit=facing<0.f;
              bool down=bulb.power.x==1.f;
              bool linenBulb=bulb.power.x==0.f && abs(bulb.power.y-.148f)<.001f;
              float soft=candidateSoft[k];
              float stop=max(.069f,(linenBulb?2.28f:1.45f)*bulb.power.y);
              float3 origin=backlit ? w-(offset-w) : offset;
              float3 toLight=bulb.pos.xyz-origin;
              float lift=ground*(1.f-boundary);
              bool detailed=lift>.001f || (closeView>.02f && energy>.031f) || backlit;
              float3 a,b;
              if(f.optics.w>.5f){
                  lampAxes(l,bulb.power.y,down,a,b);
                  toLight+=1.82f*((rng.x-.5f)*a+(rng.y-.5f)*b);
              }
              if(zone && (roomVolume(origin)!=zone || roomVolume(bulb.pos.xyz)!=zone))zone=0u;
              float2 shadow=lampVisibility(tree,scene,env,origin,toLight,stop,lift,detailed);
              shadowBudget--;
              if(f.optics.w<=.5f && areaBudget>0u && soft>.001f &&
                 (shadow.x<.995f || shadow.y>.002f)){
                  lampAxes(l,bulb.power.y,down,a,b);
                  float2 ring=0.f;
                  for(uint tap=0;tap<4u;tap++){
                      float3 axis=tap<2u?a:b;
                      float3 sampleDir=toLight+((tap&1u)!=0u?axis:-axis);
                      if(zone && roomVolume(origin+sampleDir)!=zone)zone=0u;
                      ring+=lampVisibility(tree,scene,env,origin,sampleDir,stop,lift,true);
                  }
                  // Resolve the lamp aperture for elevated occluders with
                  // the five rays already traced. Preserve contact.
                  float2 mean=.2f*(shadow+ring);
                  float detached=1.f-smoothstep(0.f,.05f,max(shadow.y,ring.y));
                  float resolved=group==2u ? inner*indoorAt(bulb.pos.xyz)*detached
                                          *smoothstep(.001f,.38f,soft) : 0.f;
                  shadow=mix(shadow,mean,soft);
                  shadow.x=mix(shadow.x,mean.x,resolved);
                  areaBudget--;
              }
              shadowOf[k]=shadow;
              tracedMask|=1u<<k;
           }
           // Stage 3: accumulate. Tested lights use their shadow; the
           // default quality treats untested lights only as a capped ambient
           // estimate, while the two-ray tiers keep a visibility-scaled
           // unshadowed fill so they do not go dark in dense rooms.
           float untested=0.f,tracedWeight=0.f,tracedVisible=0.f;
           for(uint k=0;k<candidateCount;k++){
              float seen=candidateEnergy[k]*(1.f-candidateBoundary[k]);
              if(tracedMask&(1u<<k)){tracedWeight+=seen;tracedVisible+=seen*shadowOf[k].x;}
              else untested+=seen;
           }
           float estimate=tracedWeight>1e-4f ? tracedVisible/tracedWeight : .55f;
           bool conservative=f.lens.y>=1.5f;
           for(uint k=0;k<candidateCount;k++){
              uint index=cells[start+slot[k]];
              Light bulb=lights[index];
              float3 delta=bulb.pos.xyz-w;
              float range2=dot(delta,delta);
              float len=sqrt(.00001f+range2);
              float3 l=delta/len;
              float facing=dot(N,l);
              bool backlit=facing<0.f;
              bool linenBulb=bulb.power.x==0.f && abs(bulb.power.y-.148f)<.001f;
              float energy=candidateEnergy[k];
              float boundary=candidateBoundary[k];
              bool traced=(tracedMask&(1u<<k))!=0u;
              float visible=0.f;
              if(traced){
                  float2 shadow=shadowOf[k];
                  visible=shadow.x*(1.f-.092f*boundary);
                  float weight=min(energy,.36f);
                  contact+=shadow.y*weight;
                  totalWeight+=weight;
              }else if(!conservative && boundary<.5f){
                  // The two-ray tiers keep the previous unshadowed fill for
                  // the lights that did not earn a ray; the ranked rays still
                  // guard the strongest lights, so q0/q1 do not go dark in
                  // dense rooms while default quality stays conservative.
                  visible=(.64f+.36f*support);
              }else{
                  // Conservative tiers: untested lights add no direct,
                  // specular or contact; the ambient fill below covers them.
                  continue;
              }
              float transmission=mix(visible,1.f,.034f*(1.f-boundary));
              // The open side of the path light is a 61 x 147 mm opal
              // cylinder behind two 9 mm bars. Its cap projects 17 mm.
              // Close to a vertical return the room-light softening length
              // (sqrt(.175) metres) is much larger than this fixture.
              if(group==1u && bulb.power.x==2.f && range2<.3025f && !backlit &&
                 metal<.5f && !any(emit.rgb>0.f)){
                  float side=sqrt(saturate(1.f-l.y*l.y));
                  float aperture=max(0.f,side-(.017f/.147f)*abs(l.y));
                  // A cylindrical side has a mean projected area of pi/4
                  // of its broadside area over a sphere of directions.
                  float profile=(4.f/pi)*(.061f/.079f)*aperture;
                  float radius2=bulb.power.y*bulb.power.y;
                  float ratio=profile*(range2+.175f)/(range2+radius2);
                  float wall=1.f-smoothstep(.19f,.78f,abs(N.y));
                  float reach=smoothstep(.0475f,.147f,side*len)*
                              (1.f-smoothstep(.25f,.55f,len));
                  // Reuse the tested visibility. The occluded fraction
                  // retains the same indirect fill and shadow ray budget.
                  // The narrow uprights and cap mask part of the diffuser.
                  transmission+=visible*(wall*reach)*.65f*(ratio-1.f);
              }
              // 042/terrace: practicals carry more of the interior and the
              // garden light pools; path lamps (profile 2) drive the wet stone.
              float warmGain=bulb.power.x==2.f?1.28f:1.18f;
              float3 incident=warmLED*(energy*transmission*warmGain);
              direct+=incident;
              if(!backlit){
                  float radius2=bulb.power.y*bulb.power.y;
                  float variance=.16f*radius2/(radius2+range2+.00001f);
                  specular+=incident*ggx(N,V,l,F0,max(.108f,rough),variance)*.48f;
              }
              if(group==0u && bulb.power.x==2.f && N.y>.72f)
                  specular+=incident*terraceGlint(N,V,l,len,rough,coat);
           }
           // Default quality: budget-exhausted lights keep at most a capped,
           // support-weighted ambient fill estimated from the tested lights.
           if(conservative && untested>0.f){
              float fill=min(estimate,.55f)*(.35f+.65f*support);
              direct+=warmLED*(untested*fill*1.18f);
           }
           // Only tighten the indirect fill where a blocker is physically
           // within 11.5 cm. Leave emitters and their reflections untouched.
           nearField=contact/(.067f+totalWeight);
           if(zone){
               lampCache[pixel]=lampKey;
               lampCache[pixel+plane]=finish;
               lampCache[pixel+plane*2u]=as_type<uint4>(float4(direct,nearField));
               lampCache[pixel+plane*3u]=as_type<uint4>(float4(specular,0.f));
           }
       }
       key=key*(1.f-closeView*nearField*(.12f+.23f*support))+direct;
    }
    if((group==4 || group==5) && features.y>.08f){
        // Family 5 crowns carry diffuse transmittance in properties.y too;
        // ground and bark stay at zero, so only the canopy receives the
        // backlit sky term the main view already has.
        float3 zenith=normalize(breakDirection);
        float opposite=saturate(dot(-N,zenith));
        float transmitted=(.064f+.168f*opposite)*features.y*support*f.climate.z;
        key+=transmitted*float3(.764,1.046,.761);
    }
    float3 diffuse=albedo*key*(1.f-metal)*ao;
    float3 reflection=hemispheric(rayDir)*.186f*f.climate.z*f.skyTint.rgb;
    float response=max(max(1.f-smoothstep(.29f,.563f,rough),.98f*metal),coat);
    if(group==8u){
       // The water pass pre-integrates narrow emitters over the rough lobe
       // and carries the covered fraction in properties.y; properties.w now
       // carries the ring-lip glint (the glass coat is unused on water).
       float narrow=clamp(features.y,0.f,1.f);
       reflection=secondaryImpl(offset,rayDir,tree,scene,f,env,false,true,narrow);
       float glint=saturate(coat);
       if(glint>0.f){
           // Low daylight leaves the sky term dark; the ring lip shares the
           // broad warm fill with the raster ring (rainRipples/rainRingWarm).
           float3 skyGlint=coldSun*(f.skyTint.rgb*f.climate.z+1.21f*f.air.x)+rainRingWarm(offset,f);
           // Higher roughness spreads the sub-pixel lip; fade its peak so
           // rings read as broken arcs rather than discrete sparks.
           float roughFade=1.f-.45f*smoothstep(.09f,.32f,rough);
           reflection+=skyGlint*glint*1.25f*roughFade;
       }
    }else if(group==9u){
       // Capillary roughness spreads a bright cloud over a large
       // solid angle on the open sea. Keep the sharper horizon glint.
       float3 raw=horizonLight(rayDir,f,env,.61f,false);
       float scatter=smoothstep(.15f,.49f,rayDir.y);
       reflection=raw/(1.f+scatter*dot(raw,float3(2.31,4.47,.77)));
    }else if(response>.021f){
       float3 T=normalize(cross(abs(rayDir.y)<.974f?float3(0,1,0):float3(1,0,0),rayDir));
       float3 B=cross(T,rayDir);
       float3 observed=0;
       bool tripod=f.optics.w>.5f;
       bool deluxe=f.lens.y>2.5f;
       int samples=tripod?(deluxe?3:1):(deluxe&&rough>.12f&&response>.14f?5:1);
       for(int j=0;j<samples;j++){
           float2 q=tripod?fract(rng+float2(.61803f,.41421f)*float(j))
                   :(j==0?float2(0):float2(.102f+float(j)*.25f,.43f));
           float a=q.x*tau;
           float spread=.443f*rough*rough*(1.f-.58f*coat)*sqrt(q.y/max(.126f,1.f-q.y));
           float3 direction=safeUnit(rayDir+spread*(T*cos(a)+B*sin(a)));
           if(dot(direction,N)<.002f)direction=rayDir;
           observed+=secondary(offset,direction,tree,scene,f,env);
       }
       reflection=mix(reflection,observed/float(samples),response);
    }
    float3 c=diffuse+emit.rgb+specular;
    if(water){
       float r=(group==8u?liquidFresnel(dot(N,V)):(.025f+.975f*rim))*ao;
       c=mix(emit.rgb,reflection,r);
       if(group==9 && features.y<1.f)c=mix(horizonLight(-V,f,env,rng.y,true),c,features.y);
    }else{
       float3 reflectance=(F0*(1.f-rim)+(1.f-.92f*rough)*rim)*(1.f-.8f*rough*rough);
       reflectance+=coat*(.043f+.29f*rim)*(1.f-reflectance);
       reflectance*=.42f+.58f*support;
       if(group==4u && coat>.14f){
           // A bright path through the cloud bank is reflected by curved
           // wet leaves at grazing angles. Only sharp lobes that actually
           // see the opening receive the concentrated highlight.
           float band=powr(saturate(dot(rayDir,breakDirection)),18.f);
           float bright=smoothstep(.019f,.208f,dot(reflection,float3(.213,.715,.072)));
           float film=coat*(1.f-smoothstep(.12f,.51f,rough))*bright;
           float waterLine=smoothstep(.047f,.45f,rayDir.y);
           float openSky=smoothstep(.19f,.675f,support);
           // The cuticle scatters a wider lobe than a dielectric sheet:
           // suppress unresolved singular glints, leave the sky rim intact.
           float flux=dot(reflection,float3(.213,.715,.072));
           reflection/=(1.f+(.58f+rough*3.08f)*max(0.f,flux-.128f));
           float exposed=film*(.069f+.399f*band+.084f*waterLine*openSky);
           reflectance+=exposed*(1.f-reflectance);
           if(features.y>.15f) {
               // Dielectric surfaces on opposite sides of a deep thicket
               // cannot share the exposed leaf's ambient fill. Keep the
               // reflected edge sharp where the actual sky is visible.
               float shelter=smoothstep(.01f,.594f,support);
               float air=1.f-smoothstep(4.f,13.f,length(f.eye.xyz-w));
               float glaze=air*coat*saturate(f.climate.x);
               c*=1.f-glaze*(.114f+.428f*(1.f-shelter));
               reflectance*=1.f-glaze*.69f*(1.f-shelter)*(1.f-bright);
           }
       }
       c+=reflection*reflectance*ao;
    }
    if(group!=9)c=fogMix(c,-V,length(w-f.eye.xyz),f);
    out.write(half4(half3(clamp(c,0.f,32.f)),1),id);
}
