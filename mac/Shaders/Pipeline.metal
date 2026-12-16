// The same deformed geometry feeds rasterisation and the ray queries.
// One packed normal beside each position keeps the stride at 16 bytes.
struct WindPoint { packed_float3 position; uint normal; };
inline float3 branchNormal(uint bits){
    uint3 fields=(uint3(bits)>>uint3(0,10,20))&1023u;
    return safeUnit(float3(fields)*(2.f/1023.f)-1.f);
}
kernel void bendLeaves(constant Frame &f [[buffer(0)]],
       device const MeshVertex *points [[buffer(1)]],device WindPoint *wind [[buffer(2)]],
       device const uint2 *runs [[buffer(3)]],uint group [[threadgroup_position_in_grid]],
       uint lane [[thread_index_in_threadgroup]]){
    uint2 r=runs[group];
    if(lane>=r.y)return;
    uint idx=r.x+lane;
    MeshVertex a=points[idx];
    VertexOut i;
    i.w=i.local=float3(a.p);i.n=float3(a.norm.xyz);i.family=a.family;
    i.uv=a.uv;i.dye=float4(a.dye)/255.f;i.aux=float4(a.aux)/255.f;i.fx=float4(a.fx);
    animateBotany(i,f);
    uint3 code=uint3(round(saturate(.5f+.5f*i.n)*1023.f));
    wind[idx].position=packed_float3(i.w);
    wind[idx].normal=code.x|(code.y<<10)|(code.z<<20);
}
struct Rig {
    float4x4 matrix;
    uint4 index;
};
struct LitSurface {
    half4 color [[color(0)]];
    half4 normal [[color(1)]];
    half4 emission [[color(2)]];
    half4 properties [[color(3)]];
};
vertex VertexOut geometry(uint idx [[vertex_id]],constant Frame &f [[buffer(0)]],
      device const MeshVertex *points [[buffer(1)]],constant Rig &rig [[buffer(2)]],
      device const WindPoint *wind [[buffer(3)]]) {
    MeshVertex a=points[idx];
    VertexOut i;
    i.w=(rig.matrix*float4(float3(a.p),1.f)).xyz;
    i.n=(rig.matrix*float4(float3(a.norm.xyz),0.f)).xyz;
    i.local=float3(a.p);
    i.uv=a.uv;i.dye=float4(a.dye)/255.f;i.aux=float4(a.aux)/255.f;i.fx=float4(a.fx);
    i.code=a.code;i.family=a.family;i.gloss=float(a.norm.w);
    if(rig.index.y!=0){
        i.w=float3(wind[idx].position);
        i.n=branchNormal(wind[idx].normal);
    }else if(i.family==4 || i.family==5){
        animateBotany(i,f);
        uint3 code=uint3(round(saturate(.5f+.5f*i.n)*1023.f));
        i.n=branchNormal(code.x|(code.y<<10)|(code.z<<20));
    }
    if(i.family==8 || i.family==9)animateWater(i,f);
    i.clip=f.viewProj*float4(i.w,1);
    return i;
}
fragment LitSurface paint(VertexOut i [[stage_in]],constant Frame &f [[buffer(0)]],
     texture2d<float> boards [[texture(0)]],texture2d<float> slate [[texture(1)]],
     texture2d<float> foliage [[texture(2)]],texture2d<float> coast [[texture(3)]],
     texture2d<float> sea [[texture(4)]],texture2d<float> waves [[texture(5)]],
     texture2d<float> rings [[texture(6)]],texture2d<float> gallery [[texture(7)]]) {
    float3 V=safeUnit(f.eye.xyz-i.w);
    Surface s={linearize(i.dye.rgb),.52f,faceViewer(safeUnit(i.n),V),0.f,float3(0),0.f,1.f,0.f};
    uint family=i.family;
    if(family==8u)rainPoolNormal(i,f,rings);
    if(family==0)deckMaterial(s,i,f,slate);
    else if(family==1 || family==3)frontMaterial(s,i,f,boards,slate);
    else if(family==2u && i.code>=21u && i.code<=25u)finishKitchen(s,i);
    else if(family==2){finishRoom(s,i,f,boards,foliage,gallery);finishCove(s,i,f);}
    else if(family==4 || family==5)finishBotany(s,i,f,foliage);
    else if(family==8 || family==9)finishWater(s,i,f,sea,coast,waves);
    else if(family==10){
       s.albedo=float3(.043,.032,.023);
       s.metal=.56f;s.rough=.34f;
       if(i.code==1){s.emission=warmLED*5.73f*f.climate.w;s.albedo=warmLED;}
    }
    if(family==0u||family==8u)rainRipples(s,i,f,rings);
    LitSurface out;
    out.color=half4(half3(clamp(s.albedo,0.f,2.f)),half(s.rough));
    out.normal=half4(half3(s.normal),half(s.metal));
    out.emission=half4(half3(max(.0f,s.emission)),half(s.coat));
    float id=float(family);
    out.properties=half4(s.ao,s.transmission,id/255.f,1.f);
    return out;
}
struct ClearPane {
    half4 normal [[color(0)]];
    half4 water [[color(1)]];
};
fragment ClearPane glazing(VertexOut i [[stage_in]],constant Frame &f [[buffer(0)]]){
    float3 V=normalize(f.eye.xyz-i.w);
    float3 N=faceViewer(normalize(i.n),V);
    float dist=length(i.w-f.eye.xyz);
    float2 uv=faceUV(N,i.w);
    float3 cap=paneRain(i,N,f);
    cap/=max(1.f,cap.z);
    N=tangentNormal(N,i.w,uv,cap.xy*.57f);
    return {half4(half3(N),half(dist)),half4(half3(cap),half(0))};
}
