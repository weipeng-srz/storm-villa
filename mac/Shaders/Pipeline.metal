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
// The exporter also writes a compact 32-byte deformation stream holding only
// the rest fields animateBotany reads. Every field is the exact value stored
// in MeshVertex (the same f16 bits are copied, not recomputed), so the packed
// and legacy kernels produce identical WindPoint bytes. `base.x` is the first
// foliage vertex; the stream covers leafSpan only.
struct WindVertex {
    packed_float3 p;                        // rest world position
    half n[3];                              // rest normal (norm.xyz); packed, 6 B
    half fx[3];                             // phase / bend / flutter (fx.xyz); packed, 6 B
    uchar kind, seed, layerFamily, flutter; // dye.x, dye.y, aux.w | family<<7, dye.w
    float uvy;                              // uv.y for the palm delayed phase
};
static_assert(sizeof(WindVertex)==32, "WindVertex must match deform.dat stride 32 (bake.mjs)");
kernel void bendLeavesPacked(constant Frame &f [[buffer(0)]],
       device const WindVertex *points [[buffer(1)]],device WindPoint *wind [[buffer(2)]],
       device const uint2 *runs [[buffer(3)]],constant uint4 &base [[buffer(4)]],
       uint group [[threadgroup_position_in_grid]],uint lane [[thread_index_in_threadgroup]]){
    uint2 r=runs[group];
    if(lane>=r.y)return;
    uint idx=r.x+lane;
    WindVertex a=points[idx-base.x];
    VertexOut i;
    i.w=i.local=float3(a.p);i.n=float3(a.n[0],a.n[1],a.n[2]);
    i.uv=float2(0.f,a.uvy);i.dye=float4(float(a.kind),float(a.seed),0.f,float(a.flutter))/255.f;
    i.aux=float4(0.f,0.f,0.f,float(a.layerFamily&0x7fu))/255.f;i.fx=float4(float3(a.fx[0],a.fx[1],a.fx[2]),0.f);
    i.family=(a.layerFamily&0x80u)!=0u?5u:4u;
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
// Motion vectors are expressed in unjittered render pixels with x right and
// y down (Metal device coordinates). They point from the current pixel to the
// same surface point's location in the previous frame; a stationary wall on a
// fixed camera is exactly zero, including during tripod/photo jitter, because
// both matrices below are built without the subpixel offset. The jitter is
// passed separately to MetalFX as the screen-space sample displacement.
// Swift mirror: `struct MotionFrame` in Player.swift (240 bytes).
struct MotionFrame {
    float4x4 prevViewProj; // previous frame, unjittered
    float4x4 viewProj;     // current frame, unjittered
    float4x4 invViewProj;  // current unjittered inverse (sky reconstruction)
    float4 viewport;       // width, height, 1/width, 1/height
    float4 jitter;         // xy = screen sample offset, z = sampling on, w = reset
    float4 flags;          // x = motion enabled, y = debug output, zw reserved
};
struct MotionVertexOut {
    float4 clip [[position]];
    float3 w;      // current deformed world position
    float3 local;  // undeformed world coordinates
    float3 n;      // current world normal
    float2 uv;
    float4 dye;
    float4 aux;
    float4 fx;
    float gloss;
    uint family [[flat]];
    uint code [[flat]];
    float4 prevClip; // previous frame unjittered clip position
    float4 curClip;  // current frame unjittered clip position
};
inline VertexOut baseVertex(MotionVertexOut i){
    VertexOut v;
    v.clip=i.clip;v.w=i.w;v.local=i.local;v.n=i.n;v.uv=i.uv;
    v.dye=i.dye;v.aux=i.aux;v.fx=i.fx;v.gloss=i.gloss;
    v.family=i.family;v.code=i.code;
    return v;
}
// Shared current-frame deformation for `geometry` and `geometryMotion`; keep
// the two vertex entry points in sync through this helper.
inline VertexOut deformedVertex(MeshVertex a,uint idx,constant Frame &f,constant Rig &rig,
                                device const WindPoint *wind){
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
vertex VertexOut geometry(uint idx [[vertex_id]],constant Frame &f [[buffer(0)]],
      device const MeshVertex *points [[buffer(1)]],constant Rig &rig [[buffer(2)]],
      device const WindPoint *wind [[buffer(3)]]) {
    MeshVertex a=points[idx];
    return deformedVertex(a,idx,f,rig,wind);
}
// Leaf triangles are split into two disjoint sets at load time: those whose
// attributes can never trigger a cutout, and all the others. Each pass masks
// the vertices of the other set before touching the geometry stream, so the
// pair rasterises the exact same triangles as the single old draw while the
// safe pass has no fragment discard and can use hidden-surface removal.
inline VertexOut culledVertex(){
    VertexOut i;
    i.clip=float4(1e6f,1e6f,1e6f,1.f);
    i.w=float3(0.f);i.local=float3(0.f);i.n=float3(0.f);
    i.uv=float2(0.f);i.dye=float4(0.f);i.aux=float4(0.f);i.fx=float4(0.f);
    i.gloss=0.f;i.family=0u;i.code=0u;
    return i;
}
vertex VertexOut geometryLeafSafe(uint idx [[vertex_id]],constant Frame &f [[buffer(0)]],
      device const MeshVertex *points [[buffer(1)]],constant Rig &rig [[buffer(2)]],
      device const WindPoint *wind [[buffer(3)]],device const uchar *leafRisk [[buffer(4)]]) {
    if(leafRisk[idx]!=0u)return culledVertex();
    MeshVertex a=points[idx];
    return deformedVertex(a,idx,f,rig,wind);
}
vertex VertexOut geometryLeafCut(uint idx [[vertex_id]],constant Frame &f [[buffer(0)]],
      device const MeshVertex *points [[buffer(1)]],constant Rig &rig [[buffer(2)]],
      device const WindPoint *wind [[buffer(3)]],device const uchar *leafRisk [[buffer(4)]]) {
    if(leafRisk[idx]==0u)return culledVertex();
    MeshVertex a=points[idx];
    return deformedVertex(a,idx,f,rig,wind);
}
// Previous door-leaf translation along X. `rig.index.z` carries the rig id
// (World.rigs: 1/2 terrace door, 3/4 entrance door; static and vegetation 0).
// The previous frame's eased opening is read from the previous Frame slot.
inline float prevDoorTranslation(uint rigId,constant Frame &prevF){
    if(rigId==1u)return -1.25f*prevF.door.x;
    if(rigId==2u)return  1.25f*prevF.door.x;
    if(rigId==3u)return -1.025f*prevF.door.y;
    if(rigId==4u)return  1.025f*prevF.door.y;
    return 0.f;
}
// Motion vertex path: current world position from the current Frame plus the
// previous world position of the same rest vertex from the previous Frame.
// Reusing animateBotany/animateWater directly with `prevF` keeps each moving
// source consistent with the shading path without changing those shaders.
vertex MotionVertexOut geometryMotion(uint idx [[vertex_id]],constant Frame &f [[buffer(0)]],
      device const MeshVertex *points [[buffer(1)]],constant Rig &rig [[buffer(2)]],
      device const WindPoint *wind [[buffer(3)]],constant MotionFrame &m [[buffer(4)]],
      constant Frame &prevF [[buffer(5)]]) {
    MeshVertex a=points[idx];
    VertexOut i=deformedVertex(a,idx,f,rig,wind);
    float3 restW=(rig.matrix*float4(float3(a.p),1.f)).xyz;
    float3 restN=(rig.matrix*float4(float3(a.norm.xyz),0.f)).xyz;
    float3 curW=i.w;
    float3 prevW=curW;
    bool direct=rig.index.y!=0;
    bool botany=(i.family==4 || i.family==5);
    if(direct){
        // A frozen/static sector keeps the rest pose (wind never bends it).
        // Dynamic roots also sit at the rest pose, so this shortcut only
        // affects vertices whose wind displacement is exactly zero.
        if(!all(abs(curW-restW)<1e-5f)){
            VertexOut p;
            p.w=restW;p.local=float3(a.p);p.n=restN;
            p.uv=a.uv;p.dye=float4(a.dye)/255.f;p.aux=float4(a.aux)/255.f;p.fx=float4(a.fx);
            p.code=a.code;p.family=a.family;p.gloss=float(a.norm.w);
            animateBotany(p,prevF);
            prevW=p.w;
        }
    }else if(botany){
        VertexOut p;
        p.w=restW;p.local=float3(a.p);p.n=restN;
        p.uv=a.uv;p.dye=float4(a.dye)/255.f;p.aux=float4(a.aux)/255.f;p.fx=float4(a.fx);
        p.code=a.code;p.family=a.family;p.gloss=float(a.norm.w);
        animateBotany(p,prevF);
        prevW=p.w;
    }else if(i.family==8 || i.family==9){
        // Pool and sea: the previous frame's wake list is still present in
        // `prevF.wakes`; waveposition/family-9 orbit displacement both come
        // from the same rest vertex evaluated with the previous state.
        VertexOut p;
        p.w=restW;p.local=float3(a.p);p.n=restN;
        p.uv=a.uv;p.dye=float4(a.dye)/255.f;p.aux=float4(a.aux)/255.f;p.fx=float4(a.fx);
        p.code=a.code;p.family=a.family;p.gloss=float(a.norm.w);
        animateWater(p,prevF);
        prevW=p.w;
    }else if(rig.index.z>=1u && rig.index.z<=4u){
        float curT=rig.matrix[3].x;
        float prevT=prevDoorTranslation(rig.index.z,prevF);
        prevW=curW+float3(prevT-curT,0.f,0.f);
    }
    MotionVertexOut o;
    o.clip=f.viewProj*float4(curW,1.f);
    o.w=i.w;o.local=i.local;o.n=i.n;o.uv=i.uv;
    o.dye=i.dye;o.aux=i.aux;o.fx=i.fx;o.gloss=i.gloss;
    o.family=i.family;o.code=i.code;
    o.prevClip=m.prevViewProj*float4(prevW,1.f);
    o.curClip=m.viewProj*float4(curW,1.f);
    return o;
}
inline float2 motionPixels(float4 prevClip,float4 curClip,constant MotionFrame &m){
    if(prevClip.w<=1e-6f || curClip.w<=1e-6f)return float2(0.f);
    float2 p=prevClip.xy/prevClip.w;
    float2 c=curClip.xy/curClip.w;
    float2 pp=(p*float2(.5f,-.5f)+.5f)*m.viewport.xy;
    float2 cp=(c*float2(.5f,-.5f)+.5f)*m.viewport.xy;
    return pp-cp;
}
// Shared surface shading for `paint` and the motion-MRT `paintMotion`; a
// fragment entry point cannot be called from another fragment function.
inline LitSurface paintShade(VertexOut i,constant Frame &f,
     texture2d<float> boards,texture2d<float> slate,
     texture2d<float> foliage,texture2d<float> coast,
     texture2d<float> sea,texture2d<float> waves,
     texture2d<float> rings,texture2d<float> gallery) {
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
    // Family 2 is opened up only for the sky-lit well inside rainRipples.
    if(family==0u||family==2u||family==8u)rainRipples(s,i,f,rings);
    // Fold the sub-pixel tilt of the shading normal into roughness so
    // unresolved microdetail keeps its energy instead of spiking. Family
    // 8/9 and glazed porcelain (code 5, already roughened in House) are
    // returned unchanged by surfaceRoughness.
    s.normal=safeUnit(s.normal);
    s.rough=surfaceRoughness(s.normal,s.rough,family,i.code);
    LitSurface out;
    out.color=half4(half3(clamp(s.albedo,0.f,2.f)),half(s.rough));
    out.normal=half4(half3(s.normal),half(s.metal));
    out.emission=half4(half3(max(.0f,s.emission)),half(s.coat));
    float id=float(family);
    out.properties=half4(s.ao,s.transmission,id/255.f,1.f);
    return out;
}
fragment LitSurface paint(VertexOut i [[stage_in]],constant Frame &f [[buffer(0)]],
     texture2d<float> boards [[texture(0)]],texture2d<float> slate [[texture(1)]],
     texture2d<float> foliage [[texture(2)]],texture2d<float> coast [[texture(3)]],
     texture2d<float> sea [[texture(4)]],texture2d<float> waves [[texture(5)]],
     texture2d<float> rings [[texture(6)]],texture2d<float> gallery [[texture(7)]]) {
    return paintShade(i,f,boards,slate,foliage,coast,sea,waves,rings,gallery);
}
// Motion-MRT variant of `paint`. Same surface shading; colour(4) carries the
// unjittered screen-pixel displacement in rg16Float.
struct MotionLitSurface {
    half4 color [[color(0)]];
    half4 normal [[color(1)]];
    half4 emission [[color(2)]];
    half4 properties [[color(3)]];
    half2 motion [[color(4)]];
};
fragment MotionLitSurface paintMotion(MotionVertexOut i [[stage_in]],constant Frame &f [[buffer(0)]],
     constant MotionFrame &m [[buffer(1)]],
     texture2d<float> boards [[texture(0)]],texture2d<float> slate [[texture(1)]],
     texture2d<float> foliage [[texture(2)]],texture2d<float> coast [[texture(3)]],
     texture2d<float> sea [[texture(4)]],texture2d<float> waves [[texture(5)]],
     texture2d<float> rings [[texture(6)]],texture2d<float> gallery [[texture(7)]]) {
    VertexOut v=baseVertex(i);
    LitSurface o=paintShade(v,f,boards,slate,foliage,coast,sea,waves,rings,gallery);
    float2 mv=motionPixels(i.prevClip,i.curClip,m);
    return {o.color,o.normal,o.emission,o.properties,half2(mv)};
}
struct ClearPane {
    half4 normal [[color(0)]];
    half4 water [[color(1)]];
};
inline ClearPane glazingShade(VertexOut i,constant Frame &f){
    float3 V=normalize(f.eye.xyz-i.w);
    float3 N=faceViewer(normalize(i.n),V);
    float dist=length(i.w-f.eye.xyz);
    float2 uv=faceUV(N,i.w);
    float3 cap=paneRain(i,N,f);
    cap/=max(1.f,cap.z);
    N=tangentNormal(N,i.w,uv,cap.xy*.57f);
    return {half4(half3(N),half(dist)),half4(half3(cap),half(0))};
}
fragment ClearPane glazing(VertexOut i [[stage_in]],constant Frame &f [[buffer(0)]]){
    return glazingShade(i,f);
}
// Motion-MRT variant of `glazing`; colour(2) is the pane's screen motion so
// sliding door glass and fixed panes reproject with their own geometry.
struct MotionClearPane {
    half4 normal [[color(0)]];
    half4 water [[color(1)]];
    half2 motion [[color(2)]];
};
fragment MotionClearPane glazingMotion(MotionVertexOut i [[stage_in]],constant Frame &f [[buffer(0)]],
     constant MotionFrame &m [[buffer(1)]]) {
    ClearPane p=glazingShade(baseVertex(i),f);
    float2 mv=motionPixels(i.prevClip,i.curClip,m);
    return {p.normal,p.water,half2(mv)};
}
inline float3 motionDebugColor(float2 mv,float height){
    float len=length(mv);
    if(len<1e-6f)return float3(0.f);
    float hue=atan2(mv.y,mv.x)*(1.f/6.28318530718f)+.5f;
    float val=saturate(len/max(8.f,height*.02f));
    float3 p=abs(fract(float3(hue)+float3(1.f,2.f/3.f,1.f/3.f))*6.f-3.f);
    float3 rgb=clamp(p-1.f,0.f,1.f);
    return val*rgb;
}
// Resolve the rasterised motion MRT into the unjittered motion texture used
// by MetalFX, and optionally a colour debug image (hue = direction, value =
// length, black = zero). Pixels without geometry (depth cleared to 0, i.e.
// sky) use a rotation-only reprojection through the unjittered matrices.
// On a history reset (first frame, cut, resize) every vector is zeroed so the
// temporal scaler never reprojects across unrelated frames.
kernel void resolveMotion(constant MotionFrame &m [[buffer(0)]],
    texture2d<float, access::read> raw [[texture(0)]],
    depth2d<float, access::read> depth [[texture(1)]],
    texture2d<float, access::write> out [[texture(2)]],
    texture2d<half, access::write> debug [[texture(3)]],
    uint2 id [[thread_position_in_grid]]) {
    if(any(id>=uint2(m.viewport.xy)))return;
    float2 mv=float2(0.f);
    if(m.jitter.w<=.5f){
        if(depth.read(id)>0.f){
            mv=raw.read(id).xy;
            if(!(abs(mv.x)<1e5f) || !(abs(mv.y)<1e5f))mv=float2(0.f);
        }else{
            float2 uv=(float2(id)+.5f)*m.viewport.zw;
            float2 ndc=uv*float2(2.f,-2.f)+float2(-1.f,1.f);
            float4 h=m.invViewProj*float4(ndc,0.f,1.f);
            float4 pc,cc;
            if(abs(h.w)>1e-12f){
                float3 wp=h.xyz/h.w;
                pc=m.prevViewProj*float4(wp,1.f);
                cc=m.viewProj*float4(wp,1.f);
            }else{
                pc=m.prevViewProj*float4(h.xyz,0.f);
                cc=m.viewProj*float4(h.xyz,0.f);
            }
            if(pc.w>1e-6f && cc.w>1e-6f){
                float2 p=pc.xy/pc.w;
                float2 c=cc.xy/cc.w;
                float2 pp=(p*float2(.5f,-.5f)+.5f)*m.viewport.xy;
                float2 cp=(c*float2(.5f,-.5f)+.5f)*m.viewport.xy;
                mv=pp-cp;
            }
        }
    }
    out.write(float4(mv,0.f,1.f),id);
    if(m.flags.y>.5f){
        debug.write(half4(half3(motionDebugColor(mv,m.viewport.y)),1.h),id);
    }
}
