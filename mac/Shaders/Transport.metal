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
    }else if(group==2){
        // Approximate the large-scale finish before decoding, as in House.
        // These are the means of the four finishes.png tiles after the
        // corresponding material gains. Code 7 already holds the mean
        // linear reflectance of this specific panel encoded by Gallery.js.
        bool lounge=pos.z>18.58f&&pos.x<12.56f;
        bool court=pos.z< -11.352f&&pos.x<15.665f;
        float3 dye=float3(a.dye.rgb)/255.f;
        if(code==0 || code==16){
           bool natural=lounge||(court&&dye.b>=max(dye.r,dye.g));
           dye*=natural?float3(.289,.183,.128):float3(.623,.497,.437);
           if(code==16 && abs(n.y)<.6f){
              float base=lounge?3.7f:(pos.y>4.3f?4.44f:.96f);
              emission=warmLED*f.climate.w*(2.94f*exp(-abs(pos.y-base-float(a.fx.x))*84.f));
           }
        }else if(code==1)dye*=lounge?float3(.28,.27,.259):float3(.745,.725,.702);
        else if(code==3||code==9)dye*=lounge?float3(.622,.574,.523):float3(.811,.819,.813);
        else if(code==2||code==10||code==13){
            float3 cloth=lounge||court?float3(.752,.678,.588):float3(.952,.936,.896);
            dye*=code==2&&a.norm.w>.315h?mix(cloth,float3(.91f),.67f):cloth;
        }
        albedo=linearize(dye);
        if(code==4 || code==19)albedo*=.04f;
        if(code==6 || code==14 || code==15){
            float fx=float(a.fx.x);
            float power=code==6?(fx>0.f?2.45f*fx*fx:1.18f):1.1f;
            emission=albedo*power*f.climate.w;
            albedo*=code==6?.086f:.18f;
        }
        if(code==18){
            emission=(.47f+.146f*sin(f.eye.w*.68f+pos.z))*float3(.71,.633,.548)*f.climate.w;
            albedo=float3(.037,.038,.04);
        }
    }else if(group==3)albedo=float3(.084,.091,.115);
    else if(group==4||group==5)albedo=float3(.026,.097,.036);
    else if(group==10){albedo=float3(.028);if(code==1)emission=warmLED*f.climate.w*4.37f;}
    return {clamp(albedo,.005f,.836f),emission};
}
// Only a ray which actually reached a room finish can return light through
// a window. The instance tree already tested the walls, mullions and leaves.
// The clear panes themselves are excluded from that tree. Resolve a sliding
// opening at the pane plane, and retain the two-interface loss elsewhere.
inline float3 roomTransmission(float3 from,float3 p,float3 d,constant Frame &f){
    float ci=abs(d.x);
    if(p.z< -11.352f || (p.z>18.6f && p.x<12.56f)){
        bool court=p.z< -11.352f;
        float plane=court?-11.316f:18.636f;
        if((from.z-plane)*(p.z-plane)>=0.f)return 1.f;
        float t=(plane-from.z)/(p.z-from.z);
        float2 q=mix(from.xy,p.xy,t);
        float gap=court?1.025f*f.door.y:1.25f*f.door.x;
        if((!court||q.y<3.963f)&&abs(q.x-(court?9.075f:6.2f))<gap)return 1.f;
        ci=abs(d.z);
    }else if(from.z>26.02f && p.z<26.02f)ci=abs(d.z);
    else if(from.x>=15.665f || p.x<15.665f)return 1.f;
    // Match Glazing's laminate. Individual drops are below this footprint.
    return paneOptics(ci,0.f,true).transmission;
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
    return float4(max(.0f,flux)*min(1.f,1.384f/max(.01f,peak)),freeSpace);
}
inline float4 relightBounce(float3 origin,float3 dir,StaticBounce sample,constant Frame &f){
    float t=sample.normalDistance.w;
    float3 p=origin+dir*t;
    float3 bounced=irradiance(p,sample.normalDistance.xyz,indoorAt(p),f)*.89f;
    bounced+=warmLED*sample.reflectanceLamp.w;
    return boundedBounce(sample.reflectanceLamp.xyz*bounced,bounceAccess(t));
}
inline float4 indirectRay(float3 origin,float3 dir,float2 sequence,instance_acceleration_structure tree,
                           thread const Geometry &scene,constant Frame &f,bool deep,
                           uint volume,thread StaticBounce &save){
    save.normalDistance.w=0.f;
    float3 flux=0.f,weight=1.f;
    float freeSpace=1.f;
    for(int bounce=0;bounce<2;bounce++){
        ray r;r.origin=origin;r.direction=dir;r.min_distance=.0014f;r.max_distance=bounce==0?38.f:13.5f;
        intersector<triangle_data,instancing> test;
        test.assume_geometry_type(geometry_type::triangle);
        auto hit=test.intersect(r,tree,0xffu);
        if(hit.type==intersection_type::none){
            flux+=weight*skyIrradiance(dir,f);
            break;
        }
        float3 p=origin+dir*hit.distance;
        if(bounce==0)freeSpace=bounceAccess(hit.distance);
        uint part=hit.instance_id;
        uint index=scene.rigs[part].index.x+3*hit.primitive_id;
        MeshVertex a=scene.v[scene.ix[index]];
        float3 normal=float3(a.norm.xyz);
        if(a.family==2 && f.lens.y>1.5f && (a.code==2||a.code==5||a.code==10||a.code==14||a.code==15)){
            float2 uv=hit.triangle_barycentric_coord;
            float3 b=float3(scene.v[scene.ix[index+1]].norm.xyz);
            float3 c=float3(scene.v[scene.ix[index+2]].norm.xyz);
            normal+=uv.x*(b-normal)+uv.y*(c-normal);
        }
        float3 n=faceViewer(safeUnit((scene.rigs[part].matrix*float4(normal,0.f)).xyz),-dir);
        if(scene.rigs[part].index.y!=0)n=faceViewer(branchNormal(scene.wind[scene.ix[index]].normal),-dir);
        Response surface=estimateDiffuse(a,p,n,f);
        float inside=indoorAt(p);
        bool window=bounce==0 && a.family==2 && inside>.5f &&
            (indoorAt(origin)<.5f || origin.z>26.02f);
        if(window)weight*=roomTransmission(origin,p,dir,f);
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
    Geometry scene={pts,indices,rigs,bulbs,cells,wind};
    bool deep=f.lens.y>2.5f&&distance<32.f;
    int count=deep?4:((f.lens.y>1.5f && distance<29.f)?2:1);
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
    for(int j=0;j<count;j++){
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
            total+=indirectRay(origin,dir,xi,tree,scene,f,deep,volume,record);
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
