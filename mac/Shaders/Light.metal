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
    int3 q=clamp(int3((w+float3(9,3,27))/1.5f),int3(0),int3(26,9,35));
    return uint((q.z*270+q.y*27+q.x)*16);
}
inline float3 hemispheric(float3 n){
    return mix(float3(.195,.189,.187),float3(.718,.848,1.),saturate(.51f+.49f*n.y));
}
inline float indoorAt(float3 p){
    return max(max(smoothstep(18.57f,18.65f,p.z),1.f-smoothstep(-11.39f,-11.31f,p.z)),
       smoothstep(15.61f,15.71f,p.x))*(1.f-smoothstep(24.f,25.f,p.x))*smoothstep(-21.f,-20.f,p.z)*(1.f-smoothstep(7.6f,7.83f,p.y));
}
inline float3 irradiance(float3 p,float3 n,float inside,constant Frame &f){
    float dx=p.z< -11.35f?(-11.35f-p.z):p.z>18.6f?(p.x<12.56f?p.z-18.6f:min(p.x-15.66f,26.02f-p.z)):p.x-15.66f;
    float3 sky=hemispheric(n)*f.climate.z;
    float3 outside=sky*.564f+warmLED*.043f*f.climate.w;
    float side=saturate(dot(n,breakDirection)*.82f+.18f);
    outside+=float3(.139f,.183f,.245f)*side*f.climate.z*skyBreakPower(f);
    float window=exp(-.48f*max(0.f,dx));
    // Low bounce in the sleeping rooms. Carpets and hangings absorb more
    // energy than the stone surfaces of the kitchen and gallery.
    float upper=smoothstep(4.18f,4.56f,p.y);
    float lined=upper*(1.f-smoothstep(16.f,19.f,p.z));
    float3 bounce=mix(float3(.318,.211,.139),float3(.237,.158,.098),lined);
    float3 interior=sky*(.094f+.284f*window)+bounce*f.climate.w;
    // A grazing cool fill only at the window reveals and on the faces
    // turned towards them. Preserve warm practical lights deeper inside.
    float3 opening=p.z< -11.35f?float3(0,0,1):
        p.z>18.6f&&p.x<12.56f?float3(0,0,-1):float3(-1,0,0);
    interior+=window*(.041f+.124f*saturate(dot(n,opening)))*float3(.41,.752,1.13)*f.climate.z;
    return mix(outside,interior,inside)+f.air.x*coldSun*(.86f-.48f*inside);
}
inline float visibility(instance_acceleration_structure tree,float3 p,float3 d,float maxd){
    ray r;r.origin=p;r.direction=d;r.min_distance=.002f;r.max_distance=max(.003f,maxd);
    intersector<triangle_data,instancing> cast;
    cast.accept_any_intersection(true);
    cast.assume_geometry_type(geometry_type::triangle);
    auto result=cast.intersect(r,tree,0xffu);
    return result.type==intersection_type::none?1.f:0.f;
}
// Direct visibility and near-field obstruction share one closest hit.
// The latter is local to the receiver, even for a long ray to a downlight.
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
    bool roomLeaf=a.family==2u && a.code==8u && cutoutRoom;
    if(roomLeaf || a.family==4 || a.family==5){
        uint k=a.dye.x;
        bool blade=roomLeaf || (a.family==4 ? (k<8u || (k>=12u && k<=15u) || k==17u) : k>188u);
        if(!blade)return float2(0,nearBlock);
        // Match the actual holes in split and alpha-cut leaves. Never
        // transmit through a second leaf, a stem or a wall behind a gap.
        float pass=roomLeaf ? .092f : .09f+.14f*(float(a.dye.w)/255.f);
        if(roomLeaf || (a.family==4 && (k<=3u || k==5u))){
            float2 b=hit.triangle_barycentric_coord;
            float2 st=(1.f-b.x-b.y)*a.uv+b.x*scene.v[scene.ix[index+1]].uv
                +b.y*scene.v[scene.ix[index+2]].uv;
            if(reflectedGap(a,st,point,env))pass=1.f;
        }
        float left=r.max_distance-d;
        if(left>.004f)pass*=visibility(tree,point,direction,left);
        return float2(pass,nearBlock*(1.f-pass));
    }
    // A diffuse array of ceiling fixtures softens a table shadow as
    // the blocker rises. Retain the contact at its feet and never lift
    // a shadow through a wall, slab or another room's cabinetry.
    bool furnishing=a.family==2 && a.code!=9u && a.code!=16u;
    float furniture=furnishing ? 1.f-smoothstep(.93f,1.34f,d*direction.y) : 0.f;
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
inline float3 secondaryImpl(float3 origin,float3 d,instance_acceleration_structure tree,
    thread const Geometry &scene,constant Frame &f,thread const Horizon &env,
    bool throughPane,bool fromPool,float poolNarrow) {
    ray r;r.origin=origin;r.direction=d;r.min_distance=.004f;r.max_distance=154.f;
    intersector<triangle_data,instancing> cast;
    cast.assume_geometry_type(geometry_type::triangle);
    auto hit=cast.intersect(r,tree,0xffu);
    if(hit.type==intersection_type::none)return horizonLight(d,f,env,.51f,false);
    uint part,index;
    MeshVertex a,b,c;
    float2 bc,st;
    for(uint layer=0;layer<5;layer++){
        part=hit.instance_id;
        index=scene.rigs[part].index.x+3*hit.primitive_id;
        a=scene.v[scene.ix[index]];b=scene.v[scene.ix[index+1]];c=scene.v[scene.ix[index+2]];
        bc=hit.triangle_barycentric_coord;
        st=(1.f-bc.x-bc.y)*a.uv+bc.x*b.uv+bc.y*c.uv;
        if(layer==4 || !reflectedGap(a,st,origin+d*hit.distance,env))break;
        r.min_distance=hit.distance+.00043f;
        hit=cast.intersect(r,tree,0xffu);
        if(hit.type==intersection_type::none)return horizonLight(d,f,env,.51f,false);
    }
    float3 w=origin+d*hit.distance;
    float3 n=normalize(float3((1.f-bc.x-bc.y)*float3(a.norm.xyz)+bc.x*float3(b.norm.xyz)+bc.y*float3(c.norm.xyz)));
    if(scene.rigs[part].index.y!=0){
        n=safeUnit((1.f-bc.x-bc.y)*branchNormal(scene.wind[scene.ix[index]].normal)+
            bc.x*branchNormal(scene.wind[scene.ix[index+1]].normal)+
            bc.y*branchNormal(scene.wind[scene.ix[index+2]].normal));
    }
    n=faceViewer((scene.rigs[part].matrix*float4(n,0)).xyz,-d);
    uint fam=a.family,k=a.code;
    float4 dye=((1.f-bc.x-bc.y)*float4(a.dye)+bc.x*float4(b.dye)+bc.y*float4(c.dye))/255.f;
    float3 color=linearize(dye.rgb);
    float3 add=0.f;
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
        color=reflectedLeaf(a,dye,st,lod,env);
    }
    if(fam==10){color=float3(.018);if(k==1)add=warmLED*4.84f*f.climate.w;}
    float3 light=irradiance(w,n,indoorAt(w),f);
    uint base=lightBin(w);
    for(uint j=0;j<5;j++){
        uint id=scene.cell[base+j];if(id>=f.stats.y)break;
        Light L=scene.lights[id];
        float3 dir=L.pos.xyz-w;
        float l=dot(dir,dir);
        if(l>29.f)continue;
        float3 toward=dir*rsqrt(l+.0001f);
        float facing=dot(n,toward);
        float lambert=saturate(facing)+((fam==4||fam==5)?.274f*saturate(-facing):0.f);
        float cone=L.power.x==1.f?.056f+2.07f*pow(saturate(toward.y),4.6f):1.f;
        float power=L.pos.w*cone*lambert*f.climate.w/(.22f+l);
        if(j<(f.lens.y>2.5f?3u:1u) && power>.052f && facing>.01f){
            float stop=L.power.y*((L.power.x==0.f && abs(L.power.y-.148f)<.001f)?2.28f:1.55f);
            power*=.08f+.92f*visibility(tree,w+n*.0024f,toward,sqrt(l)-max(.068f,stop));
        }
        light+=warmLED*power;
    }
    float3 sky=hemispheric(reflect(d,n))*(.092f*f.climate.z);
    if((fam==4 && (a.dye.x<=7 || a.dye.x>11)) || (fam==5 && a.dye.x>191)){
        float exposed=saturate(.18f+.71f*n.y+.28f*dye.w);
        float glint=.084f+.49f*fresnel(saturate(-dot(d,n)));
        add+=sky*glint*exposed*saturate(f.climate.x);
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
              // Glazing is absent from the opaque tree. A cross-boundary
              // contribution still has to clear the sill, frame and reveals.
              float boundary=abs(sourceInside-inner);
              float visible=(1.f-boundary)*(.64f+.36f*support);
              float energy=power*nL;
              bool backlit=facing<0.f;
              if(shadowBudget>0u && energy>mix(.012f,.005f,boundary)){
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
                  if(f.optics.w<=.5f && areaBudget>0u){
                      // Eligibility depends on the incident light, independent
                      // of high-frequency colour variation in a stone finish.
                      float soft=closeView*smoothstep(.14f,.32f,energy)
                                *smoothstep(.012f,.036f,bulb.power.y/len);
                      if(soft>.001f){
                          lampAxes(l,bulb.power.y,down,a,b);
                          float2 ring=0.f;
                          for(uint tap=0;tap<4u;tap++){
                              float3 axis=tap<2u?a:b;
                              float3 sampleDir=toLight+((tap&1u)!=0u?axis:-axis);
                              if(zone && roomVolume(origin+sampleDir)!=zone)zone=0u;
                              ring+=lampVisibility(tree,scene,env,origin,sampleDir,stop,lift,true);
                          }
                          // Resolve the lamp aperture for elevated occluders
                          // with the five rays already traced. Preserve contact.
                          float2 mean=.2f*(shadow+ring);
                          float detached=1.f-smoothstep(0.f,.05f,max(shadow.y,ring.y));
                          float resolved=group==2u ? inner*sourceInside*detached
                                                  *smoothstep(.001f,.38f,soft) : 0.f;
                          shadow=mix(shadow,mean,soft);
                          shadow.x=mix(shadow.x,mean.x,resolved);
                          areaBudget--;
                      }
                  }
                  visible=shadow.x*(1.f-.092f*boundary);
                  float weight=min(energy,.36f);
                  contact+=shadow.y*weight;
                  totalWeight+=weight;
                  shadowBudget--;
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
              float3 incident=warmLED*(energy*transmission);
              direct+=incident;
              if(!backlit){
                  float radius2=bulb.power.y*bulb.power.y;
                  float variance=.16f*radius2/(radius2+range2+.00001f);
                  specular+=incident*ggx(N,V,l,F0,max(.108f,rough),variance)*.48f;
              }
              if(group==0u && bulb.power.x==2.f && N.y>.72f)
                  specular+=incident*terraceGlint(N,V,l,len,rough,coat);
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
    if(group==4 && features.y>.08f){
        float3 zenith=normalize(breakDirection+float3(0,.396,0));
        float opposite=saturate(dot(-N,zenith));
        float transmitted=(.064f+.168f*opposite)*features.y*support*f.climate.z;
        key+=transmitted*float3(.764,1.046,.761);
    }
    float3 diffuse=albedo*key*(1.f-metal)*ao;
    float3 reflection=hemispheric(rayDir)*.186f*f.climate.z;
    float response=max(max(1.f-smoothstep(.29f,.563f,rough),.98f*metal),coat);
    if(group==8u){
       // The water pass pre-integrates narrow emitters over the rough lobe
       // and carries the covered fraction in properties.y; properties.w now
       // carries the ring-lip glint (the glass coat is unused on water).
       float narrow=clamp(features.y,0.f,1.f);
       reflection=secondaryImpl(offset,rayDir,tree,scene,f,env,false,true,narrow);
       float glint=saturate(coat);
       if(glint>0.f){
           float3 skyGlint=coldSun*(f.skyTint.rgb*f.climate.z+1.21f*f.air.x);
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
