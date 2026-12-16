#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

// GPU asset contract. Keep one tightly interleaved, world-space stream
// for rasterisation, ray intersections and the editable scene exporter.
struct MeshVertex {
    packed_float3 p;
    ushort family;
    ushort code;  // material, or nominal blade width in mm for family 4
    half4 norm;   // world normal, gloss (blade length in metres for family 4)
    float2 uv;    // in metres or surface coordinates
    uchar4 dye;   // sRGB for painted objects, normalized skin / habit for plants
    uchar4 aux;   // normalized incident for plants
    half4 fx;     // per-code finish (code 6 emitter, 21 flour, paving flags) / plant flex & motion
};
struct Frame {
    float4x4 viewProj, invViewProj, prevViewProj;
    float4 eye;       // xyz position, seconds
    float4 gaze;      // look vector, animation delta
    float4 viewport;  // width, height, 1/w, 1/h
    float4 climate;   // rain, wind, daylight, lamplight
    float4 air;       // flash, indoors (Swift), shelter (Swift), diffuse reuse (-1 off, 0 fill, 1 reuse)
    float4 lens;      // exposure, quality, temporal history valid, wind drift
    float4 door;      // terrace, main entrance, integrated XZ wind drift
    float4 weather;   // unit wind XZ, retained surface wetness, gust at the estate
    uint4 stats;      // frame, lightCount, history age, history pixel offset (half2)
    float4 optics;    // wake clock (real time), 100 flash range (0=no flash; tools/photo=0), direct reuse, fixed-tripod mode
    float4 environment; // cloud cover, swell energy, sea mist, solar hour
    float4 skyTint;     // spectral daylight balance, flash pulse
    float4 wakes[12]; // x,z,t,amplitude
};
// Runtime cutouts (leaf gaps/tears, atlas alpha and shore coverage) are
// compiled out of the raster pipeline used for foliage whose triangles are
// provably cut-free. A draw that uses the no-cutout pipeline must contain
// only such triangles; World builds the per-vertex proof from the same
// attribute rules as floraLeafGap/floraGroveGap and the shader discards.
constant bool cutoutsEnabled [[function_constant(0)]];
// A shared pressure field travels from the sea through the courtyard.
// Vegetation carries its root phase. Rain, foam and spray use world metres.
constant float3 breakDirection=float3(-.8634021f,.0705215f,-.4995633f);
inline float weatherPulse(float seconds,float phase) {
    float travel=seconds*1.13f-phase;
    float swell=.49f+.31f*sin(travel*.61f)+.20f*cos(travel*1.71f+2.1f);
    return .14f+.73f*swell+.136f*sin(travel*3.05f);
}
// d(weatherPulse)/d(seconds). Phase only enters through travel, so
// d(weatherPulse)/d(phase) = -weatherPulseSlope/1.13. Shaders that
// differentiate the gust field (short-wave normals, foam thresholds) should
// use this and weatherGustSlope/weatherGustGrad below instead of
// re-deriving the terms.
inline float weatherPulseSlope(float seconds,float phase) {
    float travel=seconds*1.13f-phase;
    return 1.13f*(.73f*(.31f*.61f*cos(travel*.61f)-.20f*1.71f*sin(travel*1.71f+2.1f))
                 +.136f*3.05f*cos(travel*3.05f));
}
// Mean of weatherPulse over one period, used as the pivot for the terrain
// swing. Bounds mirror weatherGust's output clamp.
constant float weatherGustMean=.4977f;
constant float weatherGustFloor=-.06f;
constant float weatherGustCeil=1.12f;
inline float2 weatherPhaseAxis(float2 wind) {
    return wind*.8382573f-float2(-wind.y,wind.x)*.03737373f;
}
// Relief of the rear and east woods above the smooth inland ramp in
// forest.js's hills(). Only the ridge bands, their environmental taper and
// the massif modulation are kept: the ramp, creek and coast runoff are broad
// enough to hide the ridge-and-valley signal a gust actually feels. The bands
// share the same r = inland distance + warped radius as the terrain mesh, so the
// sheltered valleys and exposed crests line up with the planted forest.
inline float weatherRelief(float2 p) {
    float2 q=max(float2(p.x-24.22f,-20.9f-p.y),0.f);
    float d=length(q);
    float r=d+2.67f*sin(.112f*p.x+.086f*p.y)+2.1f*cos(.087f*p.x-.117f*p.y);
    float fold=3.13f*exp(-((r-13.f)/5.2f)*((r-13.f)/5.2f))
              +6.38f*exp(-((r-31.f)/8.6f)*((r-31.f)/8.6f))
              +10.37f*exp(-((r-57.f)/10.7f)*((r-57.f)/10.7f))
              +15.49f*exp(-((r-91.f)/14.5f)*((r-91.f)/14.5f));
    float massif=1.f+.246f*sin(.068f*p.x-.041f*p.y)+.17f*cos(.064f*p.x+.059f*p.y);
    float west=-3.36f+.072f*max(0.f,-20.9f-p.y)+1.33f*cos(.165f*p.y);
    float shoulder=smoothstep(0.f,1.f,(p.x-west)/49.8f);
    float end=smoothstep(0.f,1.f,(54.f-p.y)/24.f);
    float growth=smoothstep(0.f,1.f,d*.14f);
    return fold*massif*growth*(.195f+.805f*shoulder)*end;
}
// Terrain exposure along the wind, in [-1.3, 1.3]. Positive is an exposed
// crest or windward face; negative is a valley or lee slope. Curvature along
// the wind finds ridges and valleys (a linear ramp cancels), the gradient
// separates the windward face from the lee, and the upwind 11 m sample keeps
// the two consistent. The result is a pure function of world position and
// wind heading: camera motion, view rotation and forest partition updates
// never re-seed or restart the travelling front. A calm or malformed wind
// degrades to zero exposure, and the estate, pool, cliff and open sea (where
// no relief is grown) fade to zero instead of jumping.
inline float weatherGustExposure(float2 p,float2 wind) {
    float2 dir=wind*rsqrt(max(dot(wind,wind),1e-8f));
    const float span=11.f;
    float h0=weatherRelief(p);
    float up=weatherRelief(p-dir*span);
    float down=weatherRelief(p+dir*span);
    float e=.55f*(2.f*h0-up-down)+.5f*(down-up);
    float s=clamp(e*.34f,-1.3f,1.3f);
    float2 q=max(float2(p.x-24.22f,-20.9f-p.y),0.f);
    s*=smoothstep(-4.f,2.f,p.x);
    s*=smoothstep(0.f,3.f,length(q));
    return s;
}
// Central difference of weatherGustExposure, used only by the optional
// gradient helpers below. The open sea and estate never call this: they take
// the analytic fast path in weatherGustGrad.
inline float2 weatherGustExposureGrad(float2 p,float2 wind) {
    const float h=.5f;
    float2 d=float2(weatherGustExposure(p+float2(h,0.f),wind)-weatherGustExposure(p-float2(h,0.f),wind),
                    weatherGustExposure(p+float2(0.f,h),wind)-weatherGustExposure(p-float2(0.f,h),wind));
    return d/(2.f*h);
}
inline float weatherGust(float seconds,float3 world,float2 wind) {
    float phase=dot(world.xz,weatherPhaseAxis(wind));
    // The estate (including the pool and the cliff), the open sea and the
    // far side of the hills keep the original world-locked gust unchanged.
    // Only the planted rear and east forest has relief to shelter it, so
    // those views pay nothing for the terrain samples.
    if(world.x<-4.f||world.z>55.f||(world.z>-20.9f&&world.x<24.22f))
        return weatherPulse(seconds,phase);
    float s=weatherGustExposure(world.xz,wind);
    // Ridges meet the front first; valleys and lee slopes meet it later and
    // gentler. Shifting time by ~0.7 s and the swing by +-30% keeps the mean
    // gust, the travelling axis and each plant's own root phase untouched:
    // weatherPulse/weatherPhaseAxis above stay bit-identical for Botany,
    // Forest and wind-check, which carry the individual phases.
    float pulse=weatherPulse(seconds+.72f*s,phase);
    return clamp(weatherGustMean+(1.f+.30f*s)*(pulse-weatherGustMean),weatherGustFloor,weatherGustCeil);
}
// Terrain-adjusted gust for a caller that carries its own gust phase: the
// plant root phase + turn in Botany.metal / Rain.metal rainLeaf, and the
// exactPosition mirror in wind-check.swift. Outside the planted rear/east
// forest this is exactly weatherPulse (garden, pool, estate, cliff, open
// sea). In the forest a ridge crest or windward face meets the pulse earlier
// (lead .72*s) and a valley or lee slope meets it later and with a smaller
// swing (1+.30*s for s<0 only). The swing only ever shrinks, so the result
// stays inside weatherPulse's range: the foliage swept bounds (wind<=1.5,
// gust in [-.0106,1.006]) stay valid. weatherGust adds the ridge boost and
// clamp for rain/cloud/water; keep the lead and the valley swing in sync.
inline float weatherGustSway(float seconds,float phase,float2 xz,float2 wind) {
    if(xz.x<-4.f||xz.y>55.f||(xz.y>-20.9f&&xz.x<24.22f))
        return weatherPulse(seconds,phase);
    float s=weatherGustExposure(xz,wind);
    float pulse=weatherPulse(seconds+.72f*s,phase);
    if(s>=0.f)return pulse;
    return weatherGustMean+(1.f+.30f*s)*(pulse-weatherGustMean);
}
// d(weatherGust)/d(seconds). The terrain exposure is static in time, so the
// lead, the swing and the clamp only scale the pulse derivative.
inline float weatherGustSlope(float seconds,float3 world,float2 wind) {
    float phase=dot(world.xz,weatherPhaseAxis(wind));
    if(world.x<-4.f||world.z>55.f||(world.z>-20.9f&&world.x<24.22f))
        return weatherPulseSlope(seconds,phase);
    float s=weatherGustExposure(world.xz,wind);
    float pulse=weatherPulse(seconds+.72f*s,phase);
    float raw=weatherGustMean+(1.f+.30f*s)*(pulse-weatherGustMean);
    if(raw>=weatherGustCeil||raw<=weatherGustFloor)return 0.f;
    return (1.f+.30f*s)*weatherPulseSlope(seconds+.72f*s,phase);
}
// d(weatherGust)/d(world.xz), in gust units per metre. Open sea, the estate
// and the pool take the analytic fast path (-pulseSlope*axis); the forest
// adds the terrain lead and swing, using the central difference above.
inline float2 weatherGustGrad(float seconds,float3 world,float2 wind) {
    float2 axis=weatherPhaseAxis(wind);
    float phase=dot(world.xz,axis);
    if(world.x<-4.f||world.z>55.f||(world.z>-20.9f&&world.x<24.22f))
        return -(weatherPulseSlope(seconds,phase)/1.13f)*axis;
    float s=weatherGustExposure(world.xz,wind);
    float2 ds=weatherGustExposureGrad(world.xz,wind);
    float pulse=weatherPulse(seconds+.72f*s,phase);
    float slope=weatherPulseSlope(seconds+.72f*s,phase);
    float2 grad=(1.f+.30f*s)*(slope*(.72f*ds-axis/1.13f))+.30f*ds*(pulse-weatherGustMean);
    float raw=weatherGustMean+(1.f+.30f*s)*(pulse-weatherGustMean);
    return (raw>=weatherGustCeil||raw<=weatherGustFloor)?float2(0.f):grad;
}
// The build checks the complete, swept triangle stream with room-bounds.mjs.
// A ray must remain within ONE convex room, including its launch offset.
// The lounge south edge keeps 60 mm of clearance after the 18.82 m inset;
// the previous 18.76 m edge measured only 0.19 mm above the gap guard.
inline uint roomVolume(float3 p){
    if(all(p>=float3(.54f,3.60f,18.82f)) && all(p<=float3(12.10f,7.50f,26.f)))return 1u;
    if(all(p>=float3(2.55f,.86f,-19.90f)) && all(p<=float3(15.10f,7.78f,-11.65f)))return 2u;
    if(all(p>=float3(.54f,.96f,-19.87f)) && all(p<=float3(2.55f,3.97f,-11.55f)))return 3u;
    if(all(p>=float3(15.70f,.86f,-20.f)) && all(p<=float3(23.45f,7.78f,26.f)))return 4u;
    return 0u;
}
struct Surface {
    float3 albedo;   // linear reflectance
    float rough;     // perceptual
    float3 normal;   // world
    float metal;
    float3 emission; // linear radiance
    float coat;
    float ao;
    float transmission;
};
struct VertexOut {
    float4 clip [[position]];
    float3 w;      // world position
    float3 local;  // undeformed world coordinates
    float3 n;      // world normal
    float2 uv;
    float4 dye;
    float4 aux;
    float4 fx;
    float gloss;
    uint family [[flat]];
    uint code [[flat]];
};
constant float tau=6.28318530718f;
constant float pi=3.14159265359f;
constant float3 coldSun=float3(.65,.81,1.);
constant float3 warmLED=float3(1.,.472,.152);
constexpr sampler repeatFilter(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
constexpr sampler clampFilter(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
// Texture atlases contain colour and data. Decode only colour channels
// flagged at the material site. Values beyond the nominal range remain HDR.
inline float3 linearize(float3 x){
    x=max(x,0.f);
    return select(powr((x+.055f)/1.055f,float3(2.4f)),x/12.92f,x<=.04045f);
}
inline float3 displaySRGB(float3 x){
    x=max(x,0.f);
    return select(1.055f*powr(x,float3(1.f/2.4f))-.055f,12.92f*x,x<=.0031308f);
}
inline float3 safeUnit(float3 p) { return p*rsqrt(max(dot(p,p),1e-15f)); }
inline float hash21(float2 p){
    float3 h=fract(float3(p.x,p.y,p.x)*float3(.1031f,.1030f,.0973f));
    h+=dot(h,h.yzx+33.33f);
    return fract((h.x+h.y)*h.z);
}
inline float2 hash22(float2 p){
    float3 h=fract(float3(p.x,p.y,p.x)*float3(.1031f,.1030f,.0973f));
    h+=dot(h,h.yzx+33.33f);
    return fract((h.xx+h.yz)*h.zy);
}
inline float noise2(float2 p){
    float2 a=floor(p),f=fract(p); f=f*f*(3.f-2.f*f);
    return mix(mix(hash21(a),hash21(a+float2(1,0)),f.x),
               mix(hash21(a+float2(0,1)),hash21(a+1.f),f.x),f.y);
}
// 100: one lightning event shared by picture and thunder. Player stores the
// event range (metres) in optics.y; Sound.Listener uses breakDirection*range
// for the strike, the delay and the energy, so cloud core, lit faces, pool
// reflection and thunder all come from the same event. optics.y==0 keeps the
// old world-locked path exactly (offline captures, photo/tripod frames).
inline float3 flashSource(constant Frame &f) {
    return breakDirection*max(0.f,f.optics.y);
}
// Directional weight for surfaces lit by the flash: faces toward the sea
// source catch more, the lee side less (mean 1.0 over orientations; range
// .667..1.333), so the existing uniform flash calibration is preserved on
// average. No flash (optics.y==0) returns exactly 1.
inline float flashFacing(float3 p,float3 n,constant Frame &f) {
    if(f.optics.y<=0.f)return 1.f;
    float3 L=normalize(flashSource(f)-p);
    return .6667f+.6667f*saturate(dot(n,L)*.5f+.5f);
}
inline float3 reconstruct(float2 uv,float depth,float4x4 inverse){
    float4 h=inverse*float4(uv*float2(2,-2)+float2(-1,1),depth,1);
    return h.xyz/h.w;
}
inline float3 faceViewer(float3 n,float3 v){return dot(n,v)<0.f?-n:n;}
inline float fresnel(float c){float a=1.f-saturate(c);return a*a*a*a*a;}
