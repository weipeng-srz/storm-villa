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
    half4 fx;     // intensity or flex / motion
};
struct Frame {
    float4x4 viewProj, invViewProj, prevViewProj;
    float4 eye;       // xyz position, seconds
    float4 gaze;      // look vector, animation delta
    float4 viewport;  // width, height, 1/w, 1/h
    float4 climate;   // rain, wind, daylight, lamplight
    float4 air;       // flash, indoors, shelter, diffuse reuse (-1 off, 0 fill, 1 reuse)
    float4 lens;      // exposure, quality, temporal history valid, wind drift
    float4 door;      // terrace, main entrance, integrated XZ wind drift
    float4 weather;   // unit wind XZ, retained surface wetness, gust at the estate
    uint4 stats;      // frame, lightCount, history age, history pixel offset (half2)
    float4 optics;    // exposure, gain, direct reuse, fixed-tripod mode
    float4 environment; // cloud cover, swell energy, sea mist, solar hour
    float4 skyTint;     // spectral daylight balance, flash pulse
    float4 wakes[12]; // x,z,t,amplitude
};
// A shared pressure field travels from the sea through the courtyard.
// Vegetation carries its root phase. Rain, foam and spray use world metres.
constant float3 breakDirection=float3(-.8634021f,.0705215f,-.4995633f);
inline float weatherPulse(float seconds,float phase) {
    float travel=seconds*1.13f-phase;
    float swell=.49f+.31f*sin(travel*.61f)+.20f*cos(travel*1.71f+2.1f);
    return .14f+.73f*swell+.136f*sin(travel*3.05f);
}
inline float2 weatherPhaseAxis(float2 wind) {
    return wind*.8382573f-float2(-wind.y,wind.x)*.03737373f;
}
inline float weatherGust(float seconds,float3 world,float2 wind) {
    return weatherPulse(seconds,dot(world.xz,weatherPhaseAxis(wind)));
}
// The build checks the complete, swept triangle stream with room-bounds.mjs.
// A ray must remain within ONE convex room, including its launch offset.
inline uint roomVolume(float3 p){
    if(all(p>=float3(.54f,3.60f,18.76f)) && all(p<=float3(12.10f,7.50f,26.f)))return 1u;
    if(all(p>=float3(2.55f,.86f,-19.90f)) && all(p<=float3(15.10f,7.78f,-11.40f)))return 2u;
    if(all(p>=float3(15.70f,.86f,-20.f)) && all(p<=float3(22.f,7.78f,26.f)))return 3u;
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
inline float3 reconstruct(float2 uv,float depth,float4x4 inverse){
    float4 h=inverse*float4(uv*float2(2,-2)+float2(-1,1),depth,1);
    return h.xyz/h.w;
}
inline float3 faceViewer(float3 n,float3 v){return dot(n,v)<0.f?-n:n;}
inline float fresnel(float c){float a=1.f-saturate(c);return a*a*a*a*a;}
