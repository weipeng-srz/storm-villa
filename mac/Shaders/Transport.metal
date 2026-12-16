// Cosine-weighted diffuse transport and contact visibility. Each intersection
// queries the same instance tree as clear coat and glass. All distances are
// metres. No screen-space rays and no prepainted shadows in the light field.
inline float3 hemiDirection(float3 n,float2 q){
    float3 tangent=normalize(cross(abs(n.y)<.987f?float3(0,1,0):float3(1,0,0),n));
    float3 binormal=cross(n,tangent);
    float theta=tau*q.y;
    return tangent*(sqrt(q.x)*cos(theta))+binormal*(sqrt(q.x)*sin(theta))+n*sqrt(1.f-q.x);
}
inline float3 skyIrradiance(float3 dir,constant Frame &f){
    float y=saturate(.42f+.59f*dir.y);
    float3 open=mix(float3(.057,.079,.094),float3(.4,.529,.651),y);
    open*=1.f+.14f*(.87f-f.environment.x);
    float sea=smoothstep(.076f,.64f,-dir.x);
    float soft=pow(saturate(dot(dir,breakDirection)),9.f);
    open+=float3(.148,.18,.221)*soft*skyBreakPower(f);
    return open*mix(.87f,1.17f,sea)*f.skyTint.rgb*f.climate.z+f.air.x*coldSun;
}
struct Response{
    float3 reflectance;
    float3 outgoing;
};
// Lightweight diffuse material for non-room hits (masonry, paving, plants,
// posts). Family 2 room finishes use reflectedInterior instead, so indirect
// bounce and reflection evaluate the same finishes, panels and emitters.
inline Response estimateDiffuse(MeshVertex a,float3 pos,float3 n,constant Frame &f){
    uint group=a.family,code=a.code;
    float3 albedo=0;
    float3 emission=0;
    if(group==0)albedo=float3(.063,.082,.089)*(1.f-.23f*f.weather.z);
    else if(group==1){
        albedo=(code==7||code==2)?float3(.084,.016,.004):
           code==1?float3(.009,.010,.011):float3(.046,.046,.049);
        if(code==3){
            bool opal=a.fx.x>1.5h;
            emission=(opal?float3(1,.372,.078)*3.95f:warmLED*3.21f)*f.climate.w;
        }
    }else if(group==3)albedo=float3(.084,.091,.115);
    else if(group==4||group==5)albedo=float3(.026,.097,.036);
    else if(group==10){
        // Match Pipeline's path post so the diffuser emits the same energy
        // in the bounce as in the direct view.
        albedo=code==1?float3(.836f,.472f,.152f):float3(.028f);
        if(code==1)emission=warmLED*f.climate.w*5.73f;
    }
    return {clamp(albedo,.005f,.836f),emission};
}
// Every clear pane or open door gap the segment passes. A path that leaves
// one room, crosses the terrace or court and enters another crosses two
// banks; the old single-crossing test attenuated neither from an interior
// origin and missed the second pane entirely. Panes are resolved by the
// same estate banks as temporal history (Surfaces.glassPath).
inline float3 glassTransmission(GlassPath panes,float3 d,constant Frame &f){
    float3 t=1.f;
    if(panes.z>0u){
        float3 loss=paneOptics(abs(d.z),0.f,true).transmission;
        for(uint i=0u;i<panes.z;i++)t*=loss;
    }
    if(panes.x>0u){
        float3 loss=paneOptics(abs(d.x),0.f,true).transmission;
        for(uint i=0u;i<panes.x;i++)t*=loss;
    }
    return t;
}
// Float32 throughout, including the hit distance and post-shadow lamp sum.
// Lighting is evaluated in the original order before the per-ray HDR clamp.
struct StaticBounce {
    float4 normalDistance;
    float4 reflectanceLamp;
};
inline bool staticFinish(MeshVertex a){
    uint k=a.code;
    // Exclude the cutout leaves, screens, water, coves and light fixtures.
    return a.family==2u && (k<=5u || k==7u || (k>=9u && k<=13u) || k==19u);
}
inline float bounceAccess(float t){
    return 1.f-.62f*exp(-6.75f*t)-.38f*exp(-1.27f*t);
}
inline float4 boundedBounce(float3 flux,float freeSpace){
    float peak=max(flux.x,max(flux.y,flux.z));
    // Full daylight and lightning push the blue sky above the old 1.384
    // ceiling (zenith ~1.6); keep the HDR bounce intact. Storage is float32.
    return float4(max(.0f,flux)*min(1.f,1.90f/max(.01f,peak)),freeSpace);
}
inline float4 relightBounce(float3 origin,float3 dir,StaticBounce sample,constant Frame &f){
    float t=sample.normalDistance.w;
    float3 p=origin+dir*t;
    float3 bounced=irradiance(p,sample.normalDistance.xyz,indoorAt(p),f)*.89f;
    bounced+=warmLED*sample.reflectanceLamp.w;
    return boundedBounce(sample.reflectanceLamp.xyz*bounced,bounceAccess(t));
}
inline float4 indirectRay(float3 origin,float3 dir,float2 sequence,instance_acceleration_structure tree,
                           thread const Geometry &scene,constant Frame &f,thread const Horizon &env,
                           bool deep,uint volume,thread StaticBounce &save){
    save.normalDistance.w=0.f;
    float3 flux=0.f,weight=1.f;
    float freeSpace=1.f;
    for(int bounce=0;bounce<2;bounce++){
        ray r;r.origin=origin;r.direction=dir;r.min_distance=.0014f;r.max_distance=bounce==0?38.f:13.5f;
        intersector<triangle_data,instancing> test;
        test.assume_geometry_type(geometry_type::triangle);
        auto hit=test.intersect(r,tree,0xffu);
        // A genuine leaf hole lets the same ray continue to what is behind
        // it, through the same opening test as the reflection and the direct
        // shadow. Stems, walls and a second solid leaf stay opaque, so an
        // indirect shadow now has the same holes as the lamp shadow.
        bool escaped=false;
        if(hit.type!=intersection_type::none){
            for(uint layer=0u;layer<5u;layer++){
                uint p0=hit.instance_id;
                uint i0=scene.rigs[p0].index.x+3u*hit.primitive_id;
                MeshVertex a0=scene.v[scene.ix[i0]],b0=scene.v[scene.ix[i0+1]],c0=scene.v[scene.ix[i0+2]];
                float2 bc0=hit.triangle_barycentric_coord;
                float2 st0=(1.f-bc0.x-bc0.y)*a0.uv+bc0.x*b0.uv+bc0.y*c0.uv;
                float3 bary0=float3(1.f-bc0.x-bc0.y,bc0.x,bc0.y);
                // One shared opening test with the reflection and direct
                // shadow: split holes, age tears, dormant alpha sheets and
                // family-5 canopy mottling. reflectedHitGap lives in Light.
                if(layer==4u || !reflectedHitGap(a0,b0,c0,bary0,st0,origin+dir*hit.distance,
                                                  p0,i0,-dir,scene,env))break;
                r.min_distance=hit.distance+.00043f;
                hit=test.intersect(r,tree,0xffu);
                if(hit.type==intersection_type::none){escaped=true;break;}
            }
        }
        if(hit.type==intersection_type::none || escaped){
            // A sky path can leave a room through glass; account for every
            // pane or open door gap along the full segment.
            float3 beyond=origin+dir*r.max_distance;
            flux+=weight*skyIrradiance(dir,f)*
                glassTransmission(glassPath(origin,beyond,f),dir,f);
            break;
        }
        float3 p=origin+dir*hit.distance;
        if(bounce==0)freeSpace=bounceAccess(hit.distance);
        uint part=hit.instance_id;
        uint index=scene.rigs[part].index.x+3*hit.primitive_id;
        MeshVertex a=scene.v[scene.ix[index]],b=scene.v[scene.ix[index+1]],c=scene.v[scene.ix[index+2]];
        float2 bc=hit.triangle_barycentric_coord;
        float2 st=(1.f-bc.x-bc.y)*a.uv+bc.x*b.uv+bc.y*c.uv;
        // Interpolate the shading normal over the triangle, as secondary
        // does. Dynamic vegetation uses the wind normals on all vertices.
        float3 normal=(1.f-bc.x-bc.y)*float3(a.norm.xyz)+bc.x*float3(b.norm.xyz)+bc.y*float3(c.norm.xyz);
        float3 n=safeUnit((scene.rigs[part].matrix*float4(normal,0.f)).xyz);
        if(scene.rigs[part].index.y!=0){
            n=(1.f-bc.x-bc.y)*branchNormal(scene.wind[scene.ix[index]].normal)+
              bc.x*branchNormal(scene.wind[scene.ix[index+1]].normal)+
              bc.y*branchNormal(scene.wind[scene.ix[index+2]].normal);
            n=safeUnit(n);
        }
        n=faceViewer(n,-dir);
        // Interior finishes use the same material function as reflection, so
        // the indirect colour and brightness agree with the reflected room.
        Response surface;
        if(a.family==2u){
            float fx=float(a.fx.x),gloss=float(a.norm.w);
            float lod=clamp(log2(max(1.f,(distance(f.eye.xyz,origin)+hit.distance)*963.f*f.viewport.w)),0.f,5.f);
            float3 add=0.f;
            float3 albedo=reflectedInterior(linearize(float3(a.dye.rgb)/255.f),a.code,st,p,n,
                                            fx,gloss,lod,add,f,env,origin,dir,false,false);
            // Kitchen code 21's spare channel is flour coverage, not an
            // emitter; lift the painted dye toward the floured crust.
            if(a.code==21u)albedo=mix(albedo,linearize(float3(.944f,.863f,.714f)),.5f*saturate(fx));
            surface={clamp(albedo,.005f,.836f),add};
        }else surface=estimateDiffuse(a,p,n,f);
        float inside=indoorAt(p);
        GlassPath panes=glassPath(origin,p,f);
        // Interior-crossing paths count as window paths only from q2 so the
        // low tier keeps its old lamp/shadow budget while still attenuating
        // the panes it crosses below.
        bool window=bounce==0 && a.family==2 && inside>.5f &&
            (indoorAt(origin)<.5f || origin.z>26.02f || ((panes.z+panes.x)>0u && f.lens.y>1.5f));
        // Attenuate by every pane crossed on the segment, in either
        // direction and across any number of rooms.
        weight*=glassTransmission(panes,dir,f);
        float3 throughput=weight*surface.reflectance;
        float energy=max(throughput.r,max(throughput.g,throughput.b));
        // Spend a second ray on visible, reflective room finishes behind
        // the glass. Reduce the approximate fill on those same paths.
        bool again=bounce==0 && (deep ? energy>.046f :
            window && f.lens.y>1.5f && energy>.135f && hit.distance<13.5f);
        float3 bounced=irradiance(p,n,inside,f)*(again?.41f:.89f);
        uint bin=lightBin(p);
        float sum=0.f,peakLamp=0.f;
        float3 toward=0.f,source=0.f;
        float reach=0.f;
        // A window can see the contribution of a whole bank of lamps.
        // Search beyond the six nearest candidates only within that room,
        // clipping the extra sources to its partitions and floor slab.
        float2 lo=0.f,hi=0.f;
        bool upper=p.y>4.3f;
        bool room=window && coveRoom(p.xz,upper,lo,hi);
        uint candidates=room?(f.lens.y>1.5f?12u:8u):6u;
        if(f.climate.w<=0.f)candidates=0u;
        for(uint j=0;j<candidates;j++){
            uint id=scene.cell[bin+j];if(id>=f.stats.y)break;
            Light l=scene.lights[id];
            if(j>=6u && ((l.pos.y>4.3f)!=upper || any(l.pos.xz<lo) || any(l.pos.xz>hi)))continue;
            float3 vector=l.pos.xyz-p;
            float d2=dot(vector,vector);
            if(d2>29.f || d2<.000001f)continue;
            float3 ldir=vector*rsqrt(d2);
            float lambert=dot(n,ldir);
            if(lambert<=.001f)continue;
            float focus=l.power.x==1.f?.049f+2.26f*pow(saturate(ldir.y),4.85f):1.f;
            float power=l.pos.w*focus*f.climate.w*lambert*(1.f-smoothstep(12.f,29.f,d2))/(.175f+d2);
            bool linenBulb=l.power.x==0.f && abs(l.power.y-.148f)<.001f;
            if(linenBulb)power*=.57f+.43f*smoothstep(.27f,.83f,abs(ldir.y));
            sum+=power;
            if(power>peakLamp){
                peakLamp=power;
                toward=ldir;
                source=l.pos.xyz;
                reach=sqrt(d2)-max(.069f,l.power.y*(linenBulb?2.28f:1.45f));
            }
        }
        // The light grid is ordered at the cell centre. Select the
        // strongest *incident* light at the actual hit before shadowing.
        // At most one visibility ray per bounce, none on negligible paths.
        float limit=deep?.009f:(window?.015f:(f.lens.y>1.5f?.036f:.082f));
        bool shadow=peakLamp*energy>limit && reach>.006f;
        float3 launch=p+n*.0024f;
        if(shadow){
            float visible=visibility(tree,launch,toward,reach);
            sum-=peakLamp*(1.f-visible)*smoothstep(limit,2.f*limit,peakLamp*energy);
        }
        // Rig zero is the static BLAS. Convexity makes each complete segment
        // safe only if BOTH endpoints, including the normal offset, are safe.
        if(volume && bounce==0 && !again && !window && part==0u && staticFinish(a) &&
           roomVolume(p)==volume && (peakLamp<=0.f || roomVolume(source)==volume) &&
           (!shadow || (roomVolume(launch)==volume && roomVolume(launch+toward*reach)==volume))){
            save.normalDistance=float4(n,hit.distance);
            save.reflectanceLamp=float4(throughput,sum);
        }
        bounced+=warmLED*sum;
        flux+=weight*surface.outgoing+throughput*bounced;
        if(!again)break;
        weight=throughput;
        dir=hemiDirection(n,hash22(sequence*float2(47.247f,91.644f)+.312f));
        origin=p+n*.0032f;
    }
    return boundedBounce(flux,freeSpace);
}
// Local change in the light transport around a pixel. A stable wall or
// floor keeps one sample; silhouettes, normal creases, material boundaries,
// wind-driven foliage and the two sliding doors keep the full count. The
// decision only reads the static G-buffer and door state, so it is constant
// across the cache fill and reuse frames of a still camera.
inline float indirectChange(uint2 id,float3 p,float3 n,uint family,float distance,
    texture2d<half,access::read> normals,texture2d<half,access::read> properties,
    depth2d<float,access::read> depth,constant Frame &f){
    float change=(family==4u||family==5u)?.62f:0.f;
    int2 lim=int2(f.viewport.xy)-1;
    for(uint k=0u;k<4u;k++){
        int2 o=k==0u?int2(2,0):k==1u?int2(-2,0):k==2u?int2(0,2):int2(0,-2);
        uint2 q=uint2(clamp(int2(id)+o,int2(0),lim));
        float z2=depth.read(q);
        if(z2<=0.f){change=1.f;continue;}
        float3 p2=reconstruct((float2(q)+.5f)*f.viewport.zw,z2,f.invViewProj);
        change=max(change,smoothstep(.03f,.11f,length(p2-p)/max(.08f,distance)));
        float3 n2=safeUnit(float3(normals.read(q).xyz));
        change=max(change,1.f-smoothstep(.72f,.985f,dot(n,n2)));
        if(abs(float(properties.read(q).z)-float(family)/255.f)>.002f)change=1.f;
    }
    float2 opening=doorCrossing(f.eye.xyz,p,f);
    float transit=max(opening.x*doorTransit(f.door.x),opening.y*doorTransit(f.door.y));
    if(opening.x+opening.y>0.f)change=max(change,.48f+.34f*transit);
    return saturate(change);
}
// buffer(8) is an array of viewport-sized uint4 planes. Plane zero holds
// the exact depth and G-buffer normal bits plus a valid bit per direction.
// Each direction owns two more planes. Q1 = 3 planes, Q2 = 5 planes.
kernel void gatherLight(constant Frame &f [[buffer(0)]],constant Rig *rigs [[buffer(1)]],
   device const MeshVertex *pts [[buffer(2)]],device const uint *indices [[buffer(3)]],
   device const Light *bulbs [[buffer(4)]],instance_acceleration_structure tree [[buffer(5)]],
   device const ushort *cells [[buffer(6)]],device const WindPoint *wind [[buffer(7)]],
   device uint4 *bounceCache [[buffer(8)]],
   texture2d<half,access::read> normals [[texture(1)]],
   texture2d<half,access::read> emission [[texture(2)]],
   texture2d<half,access::read> properties [[texture(3)]],
   depth2d<float,access::read> depth [[texture(4)]],
   texture2d<half,access::write> result [[texture(5)]],
   texture2d<float> pano [[texture(6)]],texture2d<float> shore [[texture(7)]],texture2d<float> sea [[texture(8)]],
   texture3d<float> sky [[texture(11)]],
   texture2d<float> boards [[texture(13)]],texture2d<float> slate [[texture(14)]],
   texture2d<float> foliage [[texture(15)]],texture2d<float> gallery [[texture(16)]],
   uint2 id [[thread_position_in_grid]]) {
    bool caching=f.air.w>=0.f && f.optics.w<.5f && (f.lens.y==1.f || f.lens.y==2.f);
    uint pixel=id.y*uint(f.viewport.x)+id.x;
    uint plane=uint(f.viewport.x)*uint(f.viewport.y);
    // A write-only frame always initializes every header, including sky,
    // water and other pixels that may return early.
    if(caching && f.air.w==0.f)bounceCache[pixel]=uint4(0u);
    float z=depth.read(id);
    half4 props=properties.read(id);
    uint family=uint(round(float(props.z)*255.f));
    if(z<=0.f||family==8u||family==9u){
       result.write(half4(0,0,0,-1),id);return;
    }
    half4 raw=normals.read(id);
    float3 n=safeUnit(float3(raw.xyz));
    float3 p=reconstruct((float2(id)+.5f)*f.viewport.zw,z,f.invViewProj);
    float distance=length(f.eye.xyz-p);
    if(distance>71.f){
        result.write(half4(0,0,0,-1),id);return;
    }
    Horizon env={pano,shore,sea,sky,boards,slate,foliage,gallery};
    Geometry scene={pts,indices,rigs,bulbs,cells,wind};
    bool deep=f.lens.y>2.5f&&distance<32.f;
    uint base=deep?4u:((f.lens.y>1.5f && distance<29.f)?2u:1u);
    uint count=base;
    // Allocate the ray budget by local variance: stable walls fall to one
    // sample, edges, foliage and moving doors keep the high count. Only the
    // indirect tiers (q>=2; q1 stays one sample) pay for the extra probes,
    // and the cache layout still owns at most two directions at q2.
    if(f.lens.y>1.5f){
        float change=indirectChange(id,p,n,family,distance,normals,properties,depth,f);
        if(deep)count=change>.55f?4u:(change>.16f?3u:2u);
        else if(base==2u)count=caching?(change>.16f?2u:1u):(change>.55f?3u:(change>.16f?2u:1u));
    }
    // Interleave radius and azimuth across the diffuse filter footprint.
    // Slight jitter keeps thin mullions from lining up with the pattern.
    float2 px=float2(id);
    float2 strata=fract(52.982f*fract(px*.06711056f+px.yx*.00583715f));
    float2 seed=strata+hash22(px)*(count==1?.14f:.06f);
    float2 rotation=float2(.754877666,.56984029)*float(f.optics.w>.5f?(f.stats.x%256u):0u);
    // Temporal rotation decorrelates view-dependent transport. The
    // interleaved pattern avoids coherent patches along planar surfaces.
    float2 sample=fract(seed+rotation);
    float4 total=0;
    float padding=clamp(distance*.000106f,.00135f,.0085f);
    float3 origin=p+n*padding;
    uint volume=0u;
    if(caching && family==2u && props.y==0.h && all(emission.read(id).rgb==half3(0.h))){
        uint receiver=roomVolume(p);
        if(receiver && roomVolume(origin)==receiver)volume=receiver;
    }
    uint4 key=uint4(as_type<uint>(z),as_type<uint>(half2(raw.xy)),as_type<uint>(half2(raw.zw)),0u);
    if(volume && f.air.w>.5f){
        uint4 saved=bounceCache[pixel];
        if(all(saved.xyz==key.xyz))key.w=saved.w;
    }
    uint previous=key.w;
    for(uint j=0u;j<count;j++){
        float2 xi=fract(sample+float2(1.f/float(count),.61803399f)*float(j));
        float3 dir=hemiDirection(n,xi);
        uint bit=1u<<uint(j);
        uint index=pixel+(1u+2u*uint(j))*plane;
        StaticBounce record;
        if(key.w&bit){
            record.normalDistance=as_type<float4>(bounceCache[index]);
            record.reflectanceLamp=as_type<float4>(bounceCache[index+plane]);
            total+=relightBounce(origin,dir,record,f);
        }else{
            total+=indirectRay(origin,dir,xi,tree,scene,f,env,deep,volume,record);
            if(record.normalDistance.w>0.f){
                bounceCache[index]=as_type<uint4>(record.normalDistance);
                bounceCache[index+plane]=as_type<uint4>(record.reflectanceLamp);
                key.w|=bit;
            }
        }
    }
    if(key.w!=previous)bounceCache[pixel]=key;
    result.write(half4(total/float(count)),id);
}
// Two edge-aware à trous filters in the tangent plane. A modest radius
// preserves the shadow immediately under a stool or a bedside cabinet.
kernel void diffuseFilter(constant Frame &f [[buffer(0)]],constant int &step [[buffer(1)]],
     texture2d<half,access::read> src [[texture(0)]],texture2d<half,access::read> normals [[texture(1)]],
     depth2d<float,access::read> depth [[texture(2)]],texture2d<half,access::write> dest [[texture(3)]],
     uint2 id [[thread_position_in_grid]]) {
    float4 center=float4(src.read(id));
    if(center.w<0.f){dest.write(half4(center),id);return;}
    float3 axis=float3(normals.read(id).xyz);
    float2 uv=(float2(id)+.5f)*f.viewport.zw;
    float3 point=reconstruct(uv,depth.read(id),f.invViewProj);
    float span=length(f.eye.xyz-point)*f.viewport.w;
    float cutoff=1.f/(.0026f+span*float(step)*.66f);
    float4 sum=center;
    float denom=1;
    for(int y=-2;y<=2;y++){
        for(int x=-2;x<=2;x++){
            int r=x*x+y*y;
            if(!r||r>5)continue;
            int2 px=int2(id)+int2(x,y)*step;
            if(any(px<0)||any(px>=int2(f.viewport.xy)))continue;
            uint2 s=uint2(px);
            float4 colour=float4(src.read(s));
            if(colour.w<0.f)continue;
            float3 adjacent=float3(normals.read(s).xyz);
            float dn=saturate(dot(axis,adjacent));
            dn*=dn;dn*=dn;dn*=dn;
            if(dn<.006f)continue;
            float3 next=reconstruct((float2(s)+.5f)*f.viewport.zw,depth.read(s),f.invViewProj);
            float dz=dot(next-point,axis)*cutoff;
            float weight=dn*dn*exp(-.345f*float(r)-dz*dz);
            sum+=colour*weight;
            denom+=weight;
        }
    }
    float4 filtered=sum/denom;
    if(step>1)filtered.w=mix(center.w,filtered.w,.729f);
    dest.write(half4(filtered),id);
}
