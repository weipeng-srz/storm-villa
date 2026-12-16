// All rectangles use bottom-left pixel coordinates in the sRGB atlas.
// Each has 32 pixels of replicated edge colour. Even the coarsest mip
// sampled here has a full texel of padding on each side of the picture.
constant ushort4 museumPrints[23]={
    ushort4(1696, 3744, 1568,  832),  // 0
    ushort4(  32,   32,  832, 1056),  // 1
    ushort4( 928,   32,  800, 1056),  // 2
    ushort4(3552,   32, 1216, 1056),  // 3
    ushort4(1920, 2016, 1440,  800),  // 4
    ushort4(  32, 1152, 1888,  800),  // 5
    ushort4(1792,   32,  864, 1056),  // 6
    ushort4(4032, 2880, 1088,  800),  // 7
    ushort4(4768, 1152, 1344,  800),  // 8
    ushort4(2976, 2880,  992,  800),  // 9
    ushort4(3424, 2016, 1568,  800),  // 10
    ushort4(3392, 1152, 1312,  800),  // 11
    ushort4(5184, 2880,  928,  800),  // 12
    ushort4(3328, 3744, 1376,  832),  // 13
    ushort4(4832,   32, 1280, 1056),  // 14
    ushort4(1632, 2880, 1280,  800),  // 15
    ushort4(  32, 2016, 1824,  800),  // 16
    ushort4(1984, 1152, 1344,  800),  // 17
    ushort4(2720,   32,  768, 1056),  // 18
    ushort4(  32, 2880, 1536,  800),  // 19
    ushort4(  32, 3744, 1600,  832),  // 20
    ushort4(5056, 2016, 1056,  800),  // 21
    ushort4(4768, 3744, 1344,  832)   // 22
};
inline float3 galleryPigment(texture2d<float> atlas,float2 st,float fx){
    constexpr sampler artFilter(coord::normalized, address::clamp_to_edge,
        filter::linear, mip_filter::linear, lod_clamp(0.f,5.f));
    float4 rect=float4(museumPrints[uint(clamp(round(fx),0.f,22.f))]);
    float2 uv=(rect.xy+saturate(st)*rect.zw)/float2(6144.f,4608.f);
    return atlas.sample(artFilter,uv).rgb;
}
