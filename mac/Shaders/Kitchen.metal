// Finish codes 21–25 are used only by the two breakfast scenes. Scales
// below are cycles per metre. Drop the smallest detail at distance.
// None of these finishes emits. Family 2 has one spare finish channel
// (VertexOut::fx.x, from detail.z / finish()'s fifth argument): emitter
// code 6 keeps reading it as intensity in House/Transport, while code 21
// reads the same slot as flour coverage in 0..1 and codes 22–25 ignore it.
// Kitchen.js writes that coverage; for code 21 it is never emission.
inline float kitchenPores(float2 st,float density){
    // Domain warp and two rotated fields keep pores from falling into rows.
    float2 q=st*density;
    q+=.92f*float2(noise2(q*.31f),noise2(q*.39f+14.f));
    float a=roomCrumb(q,1.f);
    float b=roomCrumb(float2(q.x+q.y,q.y-q.x),1.36f);
    return smoothstep(.182f,.454f,a+.57f*b);
}
// Sample a volume on the rounded fruit and glaze. Blending adjacent
// depths avoids both a seam at the stalk and stretching along the skin.
inline float kitchenGrain(float3 p,float scale){
    float3 q=(p-float3(18.f,2.f,-4.f))*scale;
    float layer=floor(q.z),z=fract(q.z);
    float a=noise2(q.xy+311.f*hash22(float2(layer,.73f)));
    float b=noise2(q.xy+311.f*hash22(float2(layer+1.f,.73f)));
    float value=mix(a,b,z*z*(3.f-2.f*z));
    float span=max(length(dfdx(q)),length(dfdy(q)));
    return (value-.5f)*(1.f-smoothstep(.23f,1.08f,span));
}
inline void finishKitchen(thread Surface &s,VertexOut i){
    float2 uv=i.uv;
    float3 dye=i.dye.rgb;
    float height=0.f;
    if(i.code==21u){
        // Freshly opened scores carry less flour than the raised skin.
        // fx.x is the per-vertex coverage written by Kitchen.js: the raised
        // top crust is floured, the bottom that sat on the stone is bare,
        // and the torn edge of each cut keeps a reduced amount.
        float coverage=saturate(i.fx.x);
        float toast=roomCrumb(uv,29.f)+.52f*roomCrumb(uv,71.f);
        float blister=roomCrumb(uv,151.f),dust=roomCrumb(uv,471.f);
        float crack=1.f-smoothstep(.017f,.088f+fwidth(blister),abs(blister+.45f*toast));
        float flour=smoothstep(-.135f,.372f,toast+.43f*blister+.61f*dust)*coverage*(1.f-.55f*crack);
        dye*=1.f+.31f*toast+.24f*blister+.27f*dust-.143f*crack;
        dye=mix(dye,float3(.944f,.863f,.714f),.66f*flour);
        height=.00154f*toast+.00079f*blister+.00033f*dust-.00047f*crack;
        s.rough=.69f+.119f*flour-.093f*blister;
    }else if(i.code==22u){
        // Larger open bubbles have geometry. Keep the finer torn fibres
        // and pinpoint air holes in the cut plane between their edges.
        float meal=roomCrumb(uv,91.f)+.78f*roomCrumb(uv,358.f);
        float holes=kitchenPores(uv*float2(.83f,1.14f),179.f)+.56f*kitchenPores(uv,418.f);
        dye*=1.f+.212f*meal-.192f*holes;
        height=.00051f*meal-.00063f*holes;
        s.ao*=1.f-.118f*holes;
        s.rough=.87f;
    }else if(i.code==23u){
        float bloom=kitchenGrain(i.w,16.f)+.49f*kitchenGrain(i.w,39.f);
        float peel=kitchenGrain(i.w,173.f)+.46f*kitchenGrain(i.w,386.f);
        float dimples=smoothstep(.159f,.444f,kitchenGrain(i.w,372.f)+.37f*peel);
        float freckles=smoothstep(.325f,.478f,peel)*smoothstep(.02f,.32f,bloom);
        dye*=1.f+bloom*float3(.17f,.218f,.079f)+.097f*peel-.142f*dimples;
        dye=mix(dye,float3(.443f,.292f,.139f),freckles*.56f);
        height=.00083f*bloom+.00049f*peel-.00048f*dimples;
        s.rough=.465f-.084f*peel+.092f*dimples;
        s.coat=.123f;
    }else if(i.code==24u){
        float pulp=roomCrumb(uv*float2(1.f,.29f),573.f);
        float vesicles=roomCrumb(uv*float2(1.f,.45f),218.f);
        dye=mix(dye,float3(.998f,.925f,.68f),.36f+.46f*vesicles+.48f*pulp);
        height=.00041f*pulp+.00061f*vesicles;
        s.rough=.204f+.099f*vesicles;
        s.coat=.708f;
        s.transmission=.14f;
    }else{
        // Speckled reduction glaze over faint throwing rings. A thin
        // patch at the lip reveals warm stoneware through the glaze.
        float pool=kitchenGrain(i.w,21.f);
        float grain=kitchenGrain(i.w,171.f);
        float iron=smoothstep(.261f,.428f,grain)*smoothstep(.112f,.29f,pool);
        float lip=1.f-smoothstep(.009f,.043f+fwidth(uv.y),abs(uv.y-.61f));
        // The turning marks drift with the glaze. Fade them before the
        // pixel footprint exceeds half their spacing to prevent banding.
        float phase=2186.f*i.w.y+2.3f*pool;
        float ring=cos(phase)*(1.f-smoothstep(.71f,pi,fwidth(phase)));
        dye=mix(dye,float3(.592f,.43f,.279f),lip*.26f);
        dye*=1.f+.092f*pool+.035f*grain-.24f*iron+.011f*ring;
        height=.00012f*pool+.000014f*ring+.000043f*grain;
        float3 dx=dfdx(s.normal),dy=dfdy(s.normal);
        float variance=min(.11f,dot(dx,dx)+dot(dy,dy));
        s.rough=.472f-.292f*i.gloss+.064f*pool+.074f*iron+.69f*variance;
        s.coat=.41f+.17f*i.gloss-.12f*iron;
    }
    s.albedo=linearize(saturate(dye));
    s.normal=roomRelief(i.w,s.normal,height,.237f);
}
