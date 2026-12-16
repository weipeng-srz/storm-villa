// Included immediately after Shared.metal. The motion and material channels
// match the normalized buffers emitted by the offline plant generators.
// Bottom-left atlas origin, unorm RGB. The main light pass expects linear RGB.

// Wet foliage catches the cloud break through a green-yellow film, not a
// cold white mirror: the final target reads RGB (45,66,38) on the leaf clump
// (B well under G), so the same constant feeds the raster sheen, the
// reflected sheen and the Light add-back.
constant float3 floraSheen=float3(.82f,.94f,.66f);

inline void animateBotany(thread VertexOut &i, constant Frame &f) {
    float clock = f.eye.w;
    // The swept forest bounds are derived for rain<=2 (Forest.Pose clamps
    // the same way); keep the motion field inside them even if a benchmark
    // or an environment override asks for more rain.
    float rain = min(f.climate.x, 2.f);
    float wind = clamp(f.climate.y, 0.f, 1.5f);
    float2 along = f.weather.xy, across = float2(-along.y, along.x);
    // Both exporters store the root phase for the original offshore wind.
    // Rotate only the change in pressure at the undeformed point. At the
    // original heading even the outstretched fronds keep their baked phase.
    float turn = dot(i.local.xz, weatherPhaseAxis(along) - float2(.74f, -.395f));
    if (i.family == 4) {
        // Root and crown share a travelling pressure wave. Only the tips
        // carry the faster secondary motion and the weight of water.
        // Root phase spans +/-94 m (188 units); keep in sync with Bed.root.
        float phase = (i.fx.x - .5f) * 188.f + turn;
        float gust = weatherGustSway(clock, phase, i.local.xz, along);
        float pulse = clock * 4.9f + dot(i.local.xz, float2(1.91f, 2.42f)) + i.dye.y * 23.f;
        float displacement = i.fx.y * 1.25f * wind * gust;
        float flutter = i.fx.z * .25f * wind * (.41f + .65f * gust);
        float side = (sin(pulse) + .27f * cos(2.2f * pulse + .9f)) * flutter;
        float sag = rain * (.19f + .084f * sin(1.824f * clock + i.dye.y * 153.f)) * i.fx.z;
        if (abs(i.dye.x * 255.f - 6.f) < .5f && i.aux.w > 3.5f / 255.f) {
            // Native palm fingers carry no flutter at their joints. A gust
            // travels along each free end, then the heavier wet tip follows.
            float delayed = 3.37f * clock - phase - 1.6f * i.uv.y
                          + dot(i.local.xz, float2(-1.14f, .51f)) + 6.f * i.dye.y;
            side = flutter * (1.08f * sin(delayed) + .39f * sin(pulse - i.uv.y));
            sag = rain * (.203f + .069f * wind * sin(delayed - 1.14f)) * i.fx.z;
        }
        i.w.xz += along * displacement + (.035f * along + .648f * across) * side;
        i.w.y += -.155f * displacement + .55f * side - sag;
        i.n.xz += (.118f * along + .008f * across) * displacement
                + (1.209f * along - .675f * across) * side;
        i.n.y += .17f * side;
        i.n = safeUnit(i.n);
    } else if (i.family == 5) {
        float amplitude = i.fx.x * 1.62f;
        float gust = weatherGustSway(clock, i.fx.y * 384.f - 192.f + turn, i.local.xz, along);
        float sway = wind * amplitude * gust;
        float flutter = amplitude * i.dye.w * wind * (.107f + .19f * gust) *
            sin(4.18f * clock + dot(i.local, float3(.78f, 1.97f, -.74f)));
        i.w.xz += along * sway + (.973f * across - .284f * along) * flutter;
        i.w.y += -.119f * sway + .411f * flutter - .104f * rain * amplitude;
        i.n.xz += (.125f * along - .008f * across) * sway
                + (.089f * along + .231f * across) * flutter;
        i.n.y += .121f * flutter;
        i.n = safeUnit(i.n);
    }
}

// The differential frame maps raised ribs and water normals to the bent
// surface. A sealed rim can have degenerate UVs, hence the safe unit vectors.
inline float3x3 floraLeafFrame(VertexOut i, float3 N) {
    float3 px = dfdx(i.w), py = dfdy(i.w);
    float2 ux = dfdx(i.uv), uy = dfdy(i.uv);
    float signUV = sign(ux.x * uy.y - ux.y * uy.x);
    float3 x = safeUnit(px * uy.y - py * ux.y) * signUV;
    float3 y = safeUnit(py * ux.x - px * uy.x) * signUV;
    return float3x3(safeUnit(x - N * dot(N, x)), safeUnit(y - N * dot(N, y)), N);
}

inline float floraVein(float phase, float width) {
    float aa = fwidth(phase);
    float ridge = abs(fract(phase) - .5f);
    return (1.f - smoothstep(width * .39f, width + .34f * aa, ridge))
           * (1.f - smoothstep(.113f, .634f, aa));
}

// Successive vein pairs fan out at changing intervals as the blade opens.
// The pleats and the raised bundles share this phase on each side.
inline float floraRibPhase(float2 uv, uint species, float seed) {
    float r = abs(uv.x - .5f) * 2.f;
    float t = uv.y, side = step(.5f, uv.x);
    float frequency = species == 1 ? 18.f + 15.f * seed : mix(8.f, 16.f, seed);
    if (species == 5) frequency = 8.f + seed * 4.f;
    float arc = r * (.62f + .32f * sin(t * 5.6f + seed * 7.f) + .36f * r);
    float growth = t + .022f * sin(t * tau + seed * 9.f) + .011f * sin(17.f * t + side + seed * 23.f);
    return frequency * growth - arc + seed * 37.f + .193f * side
         + .098f * sin(t * 35.f + pi * side + r * 4.2f);
}

inline float4 floraVenation(float2 uv, float angle, float seed, float age, uint species) {
    float u = 2.f * uv.x - 1.f, r = abs(u);
    float pixel = fwidth(u);
    float midrib = exp(-r * (59.f + 39.f * uv.y)) * (1.f - smoothstep(.047f, .36f, pixel));
    float primary = floraVein(angle, .068f) * (1.f - .29f * r);
    // Lateral veins leave the midrib at species-specific density and open
    // their forks as the blade ages; young leaves keep a tighter fan.
    float fan = (species == 1u || species == 5u) ? 3.34f
              : ((species == 7u || species == 17u) ? 2.7f : 3.f);
    fan *= mix(.877f, 1.123f, smoothstep(.13f, .82f, age));
    float fork = fan * angle + (.56f + .09f * (age - .5f)) * r
               + .077f * sin(angle * 4.86f + r * 7.2f);
    float lateral = floraVein(fork, .072f) * smoothstep(.093f, .56f, r);
    // R52-A42: specimen atlas is LOD-biased for k=1, so the live lateral
    // veins carry the near view. Make the banana/Heliconia paddle veins read.
    float lateralGain = species == 1u ? 1.75f : 1.f;
    float2 cells = uv * float2(41.f, 109.f) + seed;
    float grain = mix(noise2(cells), .5f, smoothstep(.32f, 1.62f, length(fwidth(cells))));
    float reticulum = (1.f - smoothstep(.027f, .136f, abs(grain - .51f))) *
                      (1.f - smoothstep(.02f, .29f, fwidth(fork)));
    float strength = .64f + .36f * smoothstep(.18f, .55f, age);
    // A rounded ridge has zero slope at its crest, including when the
    // screen footprint straddles both flanks of the vein.
    float x = (midrib * .36f * clamp(u / (.008f + pixel), -1.f, 1.f) - .037f * primary) * strength;
    float y = (primary * .109f * clamp((fract(angle) - .5f) / (.032f + fwidth(angle)), -1.f, 1.f)
             + lateral * .041f * lateralGain * clamp((fract(fork) - .5f) / (.036f + fwidth(fork)), -1.f, 1.f)) * strength;
    float height = .28f * midrib + .097f * primary + .038f * lateral * lateralGain + .017f * reticulum;
    return float4(x, y, height, grain);
}

inline float3 floraBead(float2 p, float2 run, float seed, float time, float rain) {
    float2 tile = floor(p);
    float id = hash21(tile + seed * 11.f);
    float phase = fract(time * (.39f + .71f * id) + id * 53.f);
    float alive = smoothstep(.0f, .19f, phase) * (1.f - smoothstep(.88f, 1.f, phase));
    float fall = smoothstep(.62f, .983f, phase);
    float2 center = .19f + .62f * float2(hash21(tile + 7.f), hash21(tile + 3.f));
    float2 q = fract(p) - center - run * (fall - .24f) * .399f;
    q -= run * dot(run, q) * (.066f + .23f * fall);
    float radius = (.029f + .176f * id * id) * (.58f + .54f * smoothstep(.03f, .83f, phase));
    // Surface tension leaves a short thread attached to a sliding bead.
    // The neck narrows from its leading edge to the wet nucleus.
    float trail=saturate(-dot(q,run)/max(.001f,dot(run,run)));
    float2 bridge=q+run*min(trail,.248f*fall);
    float threadWidth=radius*exp2(-15.4f*trail);
    float width=max(radius, .001f);
    float2 connected=bridge*width/max(threadWidth,.003f);
    if (dot(connected,connected)<dot(q,q)) q=connected;
    float aa = .4f * length(fwidth(p));
    float mask = (1.f - smoothstep(radius * .77f - aa, radius + aa, length(q))) * alive;
    // A drop whose footprint falls under a pixel integrates into the wet
    // film instead of aliasing into per-pixel sparkle; keep the same
    // resolved-size gate the tip drop already uses (floraTipBead).
    mask *= smoothstep(.43f, .74f, id + .26f * rain) * (1.f - smoothstep(.085f, .707f, aa))
          * (1.f - smoothstep(.56f, 1.71f, aa / max(radius, .001f)));
    return float3(q / max(.001f, radius) * mask, mask);
}

// Retained moisture outlasts a passing shower. Player.wetness rises and
// decays continuously (Player.swift:328-332), so the film and drop supply
// follow the retained state only; mixing in the instantaneous rain made
// flora wetness jump by a third when a shower stopped (see R52-A33).
inline float floraWetness(constant Frame &f) {
    return saturate(f.weather.z);
}
inline float3 floraFall(constant Frame &f) {
    float2 wind = f.weather.xy * (f.climate.y * (.221f + .104f * f.weather.w));
    return float3(wind.x, -1.f, wind.y);
}

// Surface tension pins a growing cap near the end of the midrib. At its
// critical volume the drop slips towards the lip, stretching a narrowing
// thread behind it. Work in metres on the tapered, wind-deformed surface.
inline float3 floraTipBead(VertexOut i, constant Frame &f, float2 run, float skyward) {
    float3 px = dfdx(i.w), py = dfdy(i.w);
    float2 ux = dfdx(i.uv), uy = dfdy(i.uv);
    float jacobian = max(1.e-10f, abs(ux.x * uy.y - ux.y * uy.x));
    float width = clamp(length(px * uy.y - py * ux.y) / jacobian, .004f, .0014f * float(i.code));
    float aa = .4f * max(length(px), length(py));
    float2 id = hash22(round(i.dye.yz * 255.f) + float(i.code));
    float phase = fract(f.eye.w * (.217f + .176f * id.x) + id.y + .019f * f.weather.w);
    float release = .719f + .093f * id.y;
    float fill = saturate(phase / release);
    float slip = saturate((phase - release) / (1.f - release));
    // A raised lip still pins a pendant drop. The foreground paddles arch
    // upward (their tips sit 0.2-0.7 m above the base), so requiring the
    // local tip tangent to point downhill vetoed three of the seven birds
    // at the default wind and any paddle whose tangent turns up with the
    // wind. Gravity now biases the feed and release instead of gating them.
    float downhill = smoothstep(-.13f, .202f, run.y);
    float supply = floraWetness(f) * smoothstep(-.081f, .471f, skyward)
                 * mix(.62f, 1.f, downhill);
    float radius = (.00187f + .00134f * id.y) * powr(max(.001f, supply * fill), 1.f/3.f);
    // A drop on an uphill lip lingers instead of sliding off the end.
    float travel = slip * slip * mix(.45f, 1.f, downhill);
    float seat = .013f + .019f * id.x;
    // Large blades (the foreground paddles and broad leaves) have a raised,
    // separately modelled central rib. Water pools on either shoulder of it
    // and converges as the lip narrows.
    float shoulder = min(.263f * width, .0042f + .0031f * id.x);
    float flank = copysign(shoulder, id.y - .5f) * (1.f - .42f * travel);
    float2 q = float2((i.uv.x - .5f) * width, (i.uv.y - 1.f) * i.gloss);
    q -= float2(flank + run.x * .0014f * travel, mix(-seat, 2.46f * radius, travel));
    float stem = max(0.f, -q.y);
    q.y /= 1.f + .79f * slip;
    float2 neck = float2(q.x, min(-.55f * radius, .010f * travel + q.y));
    neck *= 1.f + .87f * stem / radius;
    if (dot(neck, neck) < dot(q, q) && q.y < 0.f) q = neck;
    float mask = 1.f - smoothstep(radius * .79f - aa, radius + aa, length(q));
    mask *= smoothstep(0.f, .116f, phase) * (1.f - smoothstep(.936f, 1.f, phase));
    mask *= smoothstep(.06f, .39f, supply) * (1.f - smoothstep(.56f, 1.71f, aa / radius));
    return float3(q / radius * mask, mask);
}

// Beads perturb the BRDF. The same droplets respond to the moving sky,
// garden lamps and flash. Reflection and indirect rays cannot resolve
// individual domes; Reflections.reflectedLeaf and Light.secondary carry the
// same retained wetness and broadened film lobe instead (see floraWetness).
inline void floraWater(thread Surface &s, VertexOut i, constant Frame &f,
                       float3x3 basis, float wet, float2 density) {
    float3 gravity = floraFall(f);
    float2 run = float2(dot(gravity, basis[0]), dot(gravity, basis[1]));
    run /= max(1.f, length(run));
    // The exporter measures the UV span of each separate blade. Use
    // roughly 1 mm beads with occasional merged 3–4 mm heads instead of
    // stretching a fixed number of drops over leaves of different sizes.
    float seed = i.dye.y;
    if(i.code>0 && i.gloss>.001f){
        float pitch=mix(.0086f,.0143f,fract(21.754f*seed));
        density=max(float2(1.18f,2.24f),float2(float(i.code)*.001f,i.gloss)/pitch);
    }
    // Break the regular cell boundaries and collect water in hollows.
    float2 p=i.uv*density;
    float2 flow=p*float2(.157f,.194f)+seed*53.19f;
    float pockets=noise2(flow);
    p+=.914f*(float2(pockets,noise2(flow+35.78f))-.5f);
    float3 bead = floraBead(p + seed, run, seed, f.eye.w * .172f, saturate(f.weather.z));
    float3 tiny = floraBead(p * 2.59f + 13.f, run, seed, f.eye.w * .301f, saturate(f.weather.z)) * .56f;
    // Patchy deposition breaks up the spray on more freely draining areas.
    bead.z *= .59f + .41f * smoothstep(.18f, .643f, pockets);
    tiny.z *= smoothstep(.079f, .536f, pockets);
    if (tiny.z > bead.z) bead = tiny;
    // A few coalescing droplets follow the longitudinal veins. They are
    // sparser and move independently of the fine deposited spray.
    float3 heavy=floraBead(p*.572f+float2(.173f,2.873f),run,seed+.719f,f.eye.w*.219f,saturate(f.weather.z));
    heavy.z*=smoothstep(.42f,.768f,pockets);
    if(heavy.z>bead.z)bead=heavy;
    if (i.code >= 72 && i.gloss > .18f && i.uv.y > .74f &&
        i.dye.x < 5.5f/255.f && i.aux.w < 1.5f/255.f) {
        float3 tip = floraTipBead(i, f, run, basis[2].y);
        if (tip.z > bead.z) bead = tip;
    }
    float radial = saturate(dot(bead.xy, bead.xy));
    float strength = saturate(bead.z * wet);
    float3 dome = safeUnit(basis[0] * bead.x + basis[1] * bead.y +
                           s.normal * sqrt(max(.002f, 1.f - radial)));
    s.normal = safeUnit(mix(s.normal, dome, strength));
    s.rough = mix(s.rough, .094f, strength);
    s.coat = mix(s.coat, .991f, strength);
    s.albedo *= 1.f - strength * (.084f + .19f * radial);
    // A narrow reflection along the exposed cap rotates with the local
    // tangent. It vanishes in the lee of another leaf and at subpixel size.
    float3 view=safeUnit(f.eye.xyz-i.w);
    float3 sky=reflect(-view,s.normal);
    float spec=powr(saturate(dot(sky,breakDirection)),18.f);
    float rim=powr(saturate(radial*1.16f),2.25f)*saturate(.44f-.64f*bead.y);
    float film=(.419f*spec+.123f*rim*smoothstep(-.13f,.38f,sky.y))
              *strength*smoothstep(.085f,.735f,i.dye.w);
    s.emission+=coldSun*film*(f.climate.z*f.skyTint.rgb+f.air.x);
}

// Each photographed specimen narrows towards its base and tip. Cover the
// blade's own width at that row instead of sampling a fixed strip, so the
// photographed central bundle keeps its natural share of the lamina and
// the tip does not magnify it. Column 1's midrib sits left of the column
// centre, column 3's slightly right; both are registered to uv.x = .5,
// where the procedural midrib runs.
inline float floraSpecimenWidth(float y, bool banana) {
    float rise = smoothstep(0.f, .14f, y);
    float shoulder = smoothstep(.08f, .34f, y);
    float crown = smoothstep(.28f, .56f, y);
    float tip = smoothstep(.52f, .80f, y);
    float point = smoothstep(.74f, 1.f, y);
    if (banana)
        return .140f + .435f * rise + .177f * shoulder + .092f * crown
                      - .072f * tip - .296f * point;
    return .140f + .287f * rise + .295f * shoulder + .112f * crown
                  - .135f * tip - .356f * point;
}

inline float2 floraUV(float2 uv, uint k, float seed, uint layer) {
    float col = float(min(k, 3u));
    float x = mix(uv.x, 1.f - uv.x, step(.5f, seed));
    float y = uv.y;
    bool modeled = k > 3 || layer != 0;
    if (modeled) {
        if (k == 1) {
            // Keep the central vein registered while varying the spread
            // of the photographed lateral veins between individual leaves.
            float flare = (.026f + .043f * seed) * (x - .5f);
            y += sin(pi * y) * (flare + .023f * sin(7.f * y + 19.f * seed));
        }
        if (k == 6) {
            // Palm pinnae use the bright central strip of the banana leaf.
            col = 1.f;
            x = .484f + (x - .5f) * (.104f * sin(pi * y) + .033f);
        } else {
            float centre = k == 1u ? (.476f + .014f * y) : (.530f - .006f * y);
            float spread = floraSpecimenWidth(y, k == 1u);
            x = centre + (x - .5f) * spread;
        }
        y = .136f + .74f * y;
    }
    return float2(col * .25f + .006f + .238f * x, .015f + .98f * y);
}
inline float4 floraSpecimen(texture2d<float> atlas, float2 uv, uint k, float seed, uint layer) {
    // On a sculpted paddle the close-range relief comes from the live
    // bundles above. Suppress the competing fine stripes of the specimen.
    float lodBias = layer != 0 ? 1.11f : 0.f;
    float4 pigment = atlas.sample(clampFilter, floraUV(uv,k,seed,layer), bias(lodBias));
    // Only layer-0 sheets of the alpha-cut species (k<=3) keep the atlas
    // silhouette; every modelled blade (k>3 or layer>0) is sealed. Current
    // exports have no layer-0 family-4 leaf left, so this branch is dormant
    // but kept for a future export; the ray path mirrors the same test in
    // reflectedHitGap.
    if (k>3 || layer!=0) pigment.a = 1.f;
    return pigment;
}

// Shared specimen grading. The raster leaf and the reflected/ray leaf must
// start from the same colour before either adds near-field detail.
inline float3 floraSpecimenTint(uint k, float3 pigment, float seed, float age) {
    pigment = mix(pigment, pigment.g * float3(.567f, .954f, .517f), .297f);
    // Smooth the light already present in the specimen albedo. Direct
    // light and real-time reflections should describe the wet cuticle.
    float bleach=smoothstep(.213f,.544f,min(pigment.r,pigment.b));
    pigment*=1.f-.273f*bleach;
    float chlorophyll=.9f+.203f*noise2(float2(seed*43.f,age*5.f));
    float firstFlush=1.f-smoothstep(.052f,.313f,age);
    float worn = smoothstep(.652f, .997f, age);
    pigment*=float3(.995f-.051f*firstFlush,.975f,1.f-.093f*firstFlush)*chlorophyll;
    pigment *= mix(float3(1.096f, 1.116f, .99f), float3(.87f, .941f, .841f), smoothstep(.06f, .55f, age));
    pigment *= mix(float3(.692f, .987f, 1.116f), float3(1.069f, .969f, .939f), seed);
    if (k == 6) pigment *= float3(.78f, .91f, .87f);
    if (k == 17) pigment *= mix(float3(.572f, .852f, .88f), float3(1.46f, .89f, .62f), seed);
    return pigment;
}

// Coverage threshold for the dormant atlas-alpha sheets. Raster and ray
// paths call the same curve so they cannot drift apart again.
inline float floraAlphaCut(float dist) {
    return mix(.421f, .268f, smoothstep(6.f, 32.f, dist));
}

// Physical openings of a blade, shared by raster, reflection, shadow and
// indirect rays. k=5 holes and age tears live in the blade's front
// coordinates (u=0.5 at the midrib), so the mirrored back shell (uv.x=1-u)
// cuts the same opening. The sealed thickness rim (layer 3) is never cut:
// its UV.x spans the thickness, not the lamina.
// `footprint` is the pixel footprint in blade-UV units (raster: length of
// fwidth(uv); rays: 0 until 037 supplies the hit footprint). It is reserved
// for 037's sub-pixel coverage so raster and shadow share one AA width.
inline bool floraLeafGap(uint k, float layer, float2 uv, float seed, float age, float footprint) {
    (void)footprint;
    if (layer == 3.f) return false;
    float2 q = layer == 2.f ? float2(1.f - uv.x, uv.y) : uv;
    float r = abs(q.x - .5f) * 2.f;
    float t = q.y;
    // The previous k=5 phase carried +.193*step(.5,uv.x). That term shifted
    // the holes of the mirrored back shell against the front shell, so the
    // two cutouts only partly overlapped and gaps read as dark thick holes.
    float phase = k == 5u
        ? t * (8.f + seed * 4.f) - r * .86f + seed * 37.f
        : t * mix(17.f, 39.f, seed) - r * (.51f + .87f * seed) + seed * 37.f;
    float d = abs(fract(phase) - .5f);
    float scar = fract(37.f * seed + floor(phase) * .632f);
    if (k == 5u) {
        float hole = length(float2((r - .44f - .067f * scar) * 7.3f, (d - .02f) * 4.25f));
        if ((t > .18f && t < .84f && scar > .44f && hole < 1.f) ||
            (r > .28f + .23f * scar && d < (.018f + .10f * r) * smoothstep(.1f, .28f, t) && scar > .22f))
            return true;
    }
    if (age > .71f && k > 0u && k < 6u && r > .47f + .25f * scar && scar > .62f && d < .012f)
        return true;
    return false;
}

// Each blade carries its own age, exposure along the rachis and dimensions.
// The two optical traits are cuticular wax and diffuse transmittance.
inline float2 floraTraits(uint k, float breadth, bool fan) {
    if (k == 1) return float2(.971f, .374f); // paddles
    if (k == 2) return float2(.387f, .541f);
    if (k == 3) return float2(.886f, .353f); // leathery broadleaf
    if (k == 4) return mix(float2(.548f,.513f), float2(.813f,.406f), breadth);
    if (k == 5) return float2(.924f, .354f);
    if (k == 6) return fan ? float2(.769f,.352f) : float2(.674f,.423f);
    if (k == 7) return float2(.46f, .552f);
    if (k == 17) return float2(.723f, .456f);
    return float2(.614f, .409f);
}

// The material normal faces the viewer. The original one still identifies
// the waxy side of a folded single sheet even as it turns past vertical.
// A real backface (the underside of that sheet) must stay fully back: the
// folded-sheet tint is an addition, never a dilution of the back identity.
// Raster and the ray kernels (Light.secondary) share this rule, so a leaf
// seen in glass or the pool gets the same face as the same leaf seen
// directly. `lower` drives both the pale-underside pigment and the extra
// transmittance.
inline float floraFace(float3 stored, float3 facing) {
    float back = 1.f - smoothstep(-.29f, .29f, dot(stored, facing));
    return max(back, .24f * smoothstep(.01f, .81f, -facing.y));
}
inline float floraBack(VertexOut i, float3 facing) {
    return floraFace(i.n, facing);
}

// A wet patch fills the uneven cuticle first. The thinner film on a
// draining edge or sheltered underside leaves some of its roughness.
// Return the retained water for the individual moving beads.
inline float floraCuticle(thread Surface &s, VertexOut i, constant Frame &f,
                           float2 traits, float lower, float rim, float damage,
                           float relief, float pockets) {
    float seed = i.dye.y, age = i.dye.z, access = i.dye.w;
    float basal = 1.f - smoothstep(0.f, .723f, i.uv.y);
    float worn = smoothstep(.652f, .997f, age);
    float flush = 1.f - smoothstep(.044f, .428f, age);
    float narrow = 1.f - smoothstep(61.f, 169.f, float(i.code));
    float individual = sin(71.18f * seed + 4.34f * age + 41.7f * i.fx.x * narrow);
    float wax = saturate(traits.x + .147f * individual - .112f * worn - .06f * flush);
    float3 rainAxis = -safeUnit(floraFall(f));
    float catchment = smoothstep(-.31f, .85f, dot(rainAxis, s.normal));
    float exposed = smoothstep(.19f, .876f, access);
    float pore = smoothstep(.056f, .912f, pockets + .132f * individual - .49f * relief);
    float rain = floraWetness(f);
    // Blades on the weather side of a clump face the rain and the wind;
    // blades folded inside it or turned into the lee keep their wax and
    // diffuse pigment. A single shared gloss would flatten the whole
    // thicket, so the film follows the baked exposure, the wind-facing
    // normal, the catchment angle and the draining pore field together.
    float windward = smoothstep(-.55f, .75f, -dot(s.normal.xz, f.weather.xy));
    float weather = saturate(.105f + .46f * exposed + .43f * windward + .14f * catchment);
    float filmShare = saturate(.33f + .25f * catchment + .24f * exposed + .21f * windward
                             + .22f * pore + .07f * individual);
    float wet = rain * weather * filmShare
              * (1.f - .42f * lower - .16f * rim) * (1.f - .60f * damage);
    // How much of the blade sits on the weather side. The wet film and the
    // water-fed pigment follow this gate, while blades folded into the lee
    // keep a deeper green and their own wet absorption.
    float side = smoothstep(.28f, .94f, weather);
    float sheet = smoothstep(.274f, .92f, wet) * (.637f + .363f * pore);
    // A thin film still follows the fine texture of the leaf. Only
    // coalesced water in troughs makes a smooth continuous reflector.
    // Water drains along the many transverse folds of large paddles.
    // Keep a narrow smooth lobe in their troughs. The intervening wax
    // retains enough grain to scatter the image of a whole neighbouring leaf.
    float broad = smoothstep(89.f, 247.f, float(i.code)) * (1.f - rim);
    float pooled = smoothstep(.481f + .173f * broad, .916f, pockets - .47f * relief + .068f * individual * narrow)
                 * catchment * smoothstep(.61f, .964f, wet);
    float dry = .676f - .177f * wax + .068f * lower + .097f * damage;
    float film = .429f - .087f * wax + .044f * lower - .136f * pooled;
    film += broad * (.071f + .024f * individual - .084f * pooled);
    s.rough = clamp(mix(dry, film, sheet) + .102f * relief, .202f, .87f);
    s.coat = saturate(.047f + .079f * wax + (.196f + .124f * wax + .371f * pooled) * wet
                    - .046f * lower - .034f * relief + broad * wet * (.132f * pooled - .072f));
    // A water film on the weather side mirrors the open sky. A broad lobe
    // reads as a wet sheet at arm's length instead of isolated sparkles,
    // and the near falloff keeps the sheen on the enclosing foreground.
    // Palms and the lee get no film light, so the clump gains highlight
    // separation without lifting its shaded interior or the palm stands.
    float3 viewW = safeUnit(f.eye.xyz - i.w);
    float3 mirror = reflect(-viewW, s.normal);
    float skyUp = saturate(.5f + .5f * mirror.y);
    // A somewhat broader band than the first pass, so the mid-bright
    // blades enter the highlight tail too, but still narrow enough to keep
    // the clump's shaded interior from lifting.
    // Build17 calibration: the cloud band and grazing rim were still too
    // broad/bright (P95 109 / >90 13.7% / contrast 17.4 vs target 99 / 10.6%
    // / 12.9). Narrow both lobes and cut the tail weight so only the
    // cloud-aligned top ~10% stays hot.
    float cloud = powr(saturate(dot(mirror, breakDirection)), 4.f);
    float grazing = powr(saturate(1.f - dot(s.normal, viewW)), 3.f);
    float closeW = 1.f - smoothstep(4.5f, 9.5f, distance(i.w, f.eye.xyz));
    float broadBlade = step(.5f, abs(i.dye.x * 255.f - 6.f));
    float sheen = wet * side * broadBlade * (.62f * windward + .38f * exposed)
                * (1.f - .55f * lower)
                * (.034f * skyUp * skyUp + .28f * cloud + .22f * grazing)
                * (.2f + .8f * closeW);
    // The sealed thickness rim (layer 3) is the cut edge of the blade, not
    // lamina. It carries no cuticle and the bead path already skips it
    // (floraLeaf), so do not let it emit the broad wet-film sheen either.
    // Keep the film's absorption/roughness on the rim unchanged.
    s.emission += floraSheen * sheen * (1.f - rim) * (f.climate.z * f.skyTint.rgb + f.air.x);
    // Integrate the two lips of the blade over one pixel. Keep geometry
    // coverage for Film, but broaden glints and pass more light through
    // the thin margin even when both edges land in the same footprint.
    float span = max(.0001f, fwidth(i.uv.x));
    float2 borders = float2(i.uv.x, 1.f - i.uv.x);
    float2 fringe = saturate(.5f - borders / span);
    float partial = saturate(fringe.x + fringe.y);
    float unresolved = smoothstep(.103f, .537f, span);
    float scatter = max(unresolved, partial);
    s.rough = mix(s.rough, max(s.rough, .498f), scatter);
    s.coat *= 1.f - .518f * scatter;
    // Young blades are thin and pass a yellow-green light; leathery old
    // blades filter more. The pale underside is the more translucent face.
    // Light entering through the back first crosses the spongy mesophyll
    // and the raised bundles, so that entry path is damped; the midrib and
    // primary ribs absorb far more than the lamina between them, and inner
    // leaves wrapped in the clump transmit less than outer ones. Preserve a
    // gap around the light pass's thin-surface threshold.
    float tissue = traits.y + .176f * flush - .128f * worn + .051f * individual;
    float thin = .102f * lower + .148f * rim + .046f * (1.f - basal) + .092f * partial;
    float backEntry = mix(.84f, 1.f, lower);
    float veil = mix(.74f, 1.f, exposed);
    float bundles = max(.08f, 1.f - 2.05f * relief);
    s.transmission = clamp((tissue + thin) * bundles * backEntry * veil
                          * (1.f - .50f * damage), .11f, .843f);
    // Apply water absorption once. Occlusion belongs to the contact term
    // below and the shared visibility rays, not another dark pigment layer.
    // The final target leaf clump is brighter and much more yellow-green
    // than the cold build13 pass (and the first dark rollback): a little
    // less water absorption and a G-forward, B-cut cuticle tint. The
    // ambient lift in Light.illuminate carries the rest of the exposure so
    // dry blades follow the same hue. The weather gate keeps the exposed/lee
    // separation but no longer crushes the whole clump.
    // Build17 calibration: the lee/inner blades were crushed and the mid
    // tones lacked red (G/R 1.62 vs target 1.46, dark p10-25 R -7). Relax
    // the side gate on absorption/albedo so inner blades lift, and move the
    // cuticle tint red-forward, blue-down (R +8.7%, G +1.4%, B -9.7%).
    // A/B (broadBlade): palms keep the b21 shading, broad blades take v4
    // (and optional B55); broadBlade is 0 for species 6 (palm), 1 otherwise.
    float absorption = (.58f * rain + .42f * wet) * (.195f + .084f * basal + .037f * worn)
                     * mix(mix(1.03f, 1.00f, broadBlade), mix(.96f, .94f, broadBlade), side);
    float interlayer = smoothstep(.27f, .96f, access);
    s.albedo *= (.748f + .252f * access) * (1.f - absorption)
              * mix(float3(1.12f,1.09f,.65f), float3(1.12f,1.09f,.55f), broadBlade)
              * mix(1.f, .816f + .184f * interlayer, rain)
              * mix(mix(.95f, .99f, broadBlade), mix(1.07f, 1.12f, broadBlade), side);
    // The baked exposure estimates crowding towards the stem. On a leaf
    // arching clear of the crown, reserve most of the occlusion for the
    // actual light rays. Folds on its underside retain the contact shade.
    float open = smoothstep(.66f, .973f, s.normal.y) * smoothstep(.432f, .699f, access)
               * (1.f - lower) * (1.f - .69f * basal);
    float contact = s.ao * (.608f + .328f * exposed + .064f * access);
    s.ao = mix(contact, 1.f, .897f * open);
    return wet;
}

// Linear fibres follow the fold of each individual pinna. The contours,
// gaps and tips are modelled, including for reflected and occlusion rays.
inline void floraPalm(thread Surface &s, VertexOut i, constant Frame &f, float dist, bool fan) {
    float seed = i.dye.y, age = i.dye.z, t = i.uv.y;
    float edge = 2.f * i.uv.x - 1.f;
    float close = 1.f - smoothstep(4.f, 12.f, dist);
    float width = fwidth(edge);
    // Average the narrowest fingers across their width so that a single
    // distant pixel cannot alternate between a glint and a dry brown edge.
    float resolved = 1.f - smoothstep(.14f, .76f, width);
    float ridge = mix(1.f / 13.f, exp(-abs(edge) * 13.f), resolved);
    float streak = mix(.5f, noise2(float2(edge * 3.5f, t * 2.4f) + seed * 16.f), resolved);
    float bundle = edge * (fan ? 8.f : 3.4f) * (1.f + .55f * seed) + .37f * streak;
    float fibre = floraVein(bundle + seed * 7.f + .153f * sin(t * 6.f + seed * 9.f), .109f);
    float margin = mix(.169f, smoothstep(.662f, 1.f, abs(edge)), resolved);
    float fray = margin * smoothstep(.398f, .831f, streak) * smoothstep(.46f, .89f, age);
    float worn = smoothstep(.72f, 1.07f, age + .091f * streak) *
                 smoothstep(.56f, 1.04f, t + .129f * mix(.5f, abs(edge), resolved) + .11f * seed);
    worn = mix(worn, 1.f, .39f * fray);
    float lower = floraBack(i, s.normal);
    float3 tint = mix(float3(.132f, .286f, .207f), float3(.26f, .41f, .188f), seed);
    tint = mix(tint, float3(.348f, .507f, .24f), .76f * (1.f - smoothstep(.04f, .53f, age)));
    tint *= (.783f + .25f * t + .19f * streak) * (1.f + .091f * fibre);
    tint = mix(tint, tint.g * float3(.716f, .971f, .743f), .141f + .288f * lower);
    tint = mix(tint, float3(.457f, .352f, .193f), worn);
    tint += float3(.17f, .14f, .058f) * ridge;
    s.albedo = linearize(tint);
    s.ao = mix(.29f, 1.f, i.dye.w);
    float wet = floraCuticle(s, i, f, floraTraits(6u, 0.f, fan), lower, .47f * margin, worn,
                             .209f * ridge + .037f * fibre, streak);
    // In a feather crown the outer third of each pinna has a view of
    // the sky through neighbouring gaps. Ease the baked stem shadow there
    // while preserving the occlusion measured by the lighting pass.
    float freeTip = smoothstep(.13f, .89f, t) * smoothstep(.39f, .81f, i.dye.w)
                  * (1.f - .68f * worn);
    float skyBack = smoothstep(-.19f, .78f, -dot(s.normal, breakDirection) - .39f * s.normal.y);
    float through = freeTip * (.31f + .69f * lower) * (.37f + .63f * skyBack);
    s.ao += (1.f - s.ao) * (.31f * freeTip + .38f * through);
    s.transmission = min(.91f, s.transmission + .196f * through);
    s.albedo *= 1.f + through * float3(.231f, .276f, .149f);
    // Longitudinal wet ridges still reflect a broad strip of sky after
    // individual fibres disappear. Keep the exposed folds below mirror gloss.
    float sheen = wet * freeTip * smoothstep(.04f, .81f, s.normal.y) * (1.f - lower);
    s.rough -= sheen * max(0.f, s.rough - .361f) * .69f;
    s.coat += (1.f - s.coat) * .214f * sheen;
    if (close > .001f) {
        float3x3 frame = floraLeafFrame(i, s.normal);
        float groove = clamp(edge / (.028f + width), -1.f, 1.f) * ridge * .196f
                     + .096f * (streak - .5f) + .031f * fibre;
        float curl = edge * (.062f + .108f * fray) * margin;
        s.normal = safeUnit(s.normal + close * frame[0] * (groove - curl) * (1.f - 2.f * lower));
        if (wet > .01f)
            floraWater(s, i, f, frame, close * wet, fan ? float2(6.f, 64.f) : float2(4.f, 39.f));
    }
}

inline void floraLeaf(thread Surface &s, VertexOut i, constant Frame &f, texture2d<float> atlas,
                      uint k, uint layer, float dist) {
    float seed = i.dye.y, age = i.dye.z;
    float4 surface = floraSpecimen(atlas, i.uv, k, seed, layer);
    if (surface.a < floraAlphaCut(dist)) discard_fragment();
    float r = abs(i.uv.x - .5f) * 2.f;
    float t = i.uv.y;
    // The blade narrows to a point. Fade the raised bundles and folds with
    // it so the tip reads as thin tissue instead of a shiny plastic keel.
    float ridgeFade = 1.f - .54f * smoothstep(.56f, 1.f, t);
    // `scar` still drives the pigment damage below; the opening itself
    // comes from the shared floraLeafGap so every ray pass cuts the same
    // hole and the sealed rim stays continuous.
    float phase = k == 5u ? t * (8.f + seed * 4.f) - r * .86f + seed * 37.f
                          : t * mix(17.f, 39.f, seed) - r * (.51f + .87f * seed) + seed * 37.f;
    float scar = fract(37.f * seed + floor(phase) * .632f);
    // The footprint is reserved for 037 and not consumed yet, so do not pay
    // for its screen-space derivative on every leaf fragment.
    if (floraLeafGap(k, float(layer), i.uv, seed, age, 0.f)) discard_fragment();
    float3 pigment = floraSpecimenTint(k, surface.rgb, seed, age);
    float chlorophyll=.9f+.203f*noise2(float2(seed*43.f,age*5.f));
    float firstFlush=1.f-smoothstep(.052f,.313f,age);
    float worn=smoothstep(.652f,.997f,age);
    if ((k==3u||k==4u)&&layer>0u) {
        // Sap, age and surface mottling differ between branches. Retain
        // subtle pigment variation without painting a second midrib onto
        // every folded blade with the identical specimen photograph.
        float mottling=noise2(i.uv*float2(3.17f,5.2f)+seed*41.72f);
        // Siblings share a root phase. A shoot's colour changes gradually
        // with age while the adjacent shoot can have a cooler cast.
        float shoot = .5f + .5f * sin(267.f * i.fx.x + 4.7f * seed + 1.31f * age);
        float blush=saturate(.749f*firstFlush+.462f*seed+.183f*mottling+.178f*shoot);
        float3 native=mix(float3(.148f,.296f,.178f),float3(.302f,.455f,.159f),blush);
        native += (shoot - .5f) * float3(.062f, .017f, -.047f);
        native*=chlorophyll*(.726f+.323f*mottling+.13f*t);
        pigment=mix(pigment,native,.59f+.167f*seed);
        float ageing = smoothstep(.491f, .897f, age);
        pigment = mix(pigment, pigment.g * float3(.747f, .956f, .598f),
                      ageing * (.104f + .234f * shoot));
    }
    float damage = smoothstep(.818f, 1.f, age + .035f * scar) * smoothstep(.21f, 1.f, t + .29f * r);
    pigment = mix(pigment, pigment.g * float3(.818f, .62f, .272f), damage);
    float near = 1.f - smoothstep(4.31f, 10.89f, dist);
    // Which face is being seen is a property of the blade, not of how far
    // it has curled or drooped: the stored normal identifies the waxy
    // front, and the mirrored back shell is always the lower face. A curled
    // or hanging front is not mistaken for the underside. The sealed rim
    // between them stays neutral.
    float lower = layer == 2 ? 1.f : (layer == 3 ? .35f : floraBack(i, s.normal));
    float rim = layer == 3 ? 1.f : 0.f;
    float3x3 basis = floraLeafFrame(i, s.normal);
    float breadth = smoothstep(.023f, .146f, float(i.code) * .001f);
    float relief = 0.f, pockets = .5f;
    if (near > .001f && k > 0 && k != 2 && k < 6) {
        float ridges = floraRibPhase(i.uv, k, seed);
        float4 veins = floraVenation(i.uv, ridges, seed, age, k);
        float amplitude = near * (layer == 2 ? -1.f : 1.f) * (1.f - rim);
        s.normal = safeUnit(s.normal + amplitude * ridgeFade
                           * (basis[0] * veins.x + basis[1] * veins.y));
        float stain = noise2(i.uv * float2(5.1f, 8.56f) + float2(seed * 19.f, seed * 31.f));
        // Wide blades buckle between the midrib and the lip. These long
        // folds survive beyond the distance where the small ribs merge.
        float bend = t * (3.7f + 2.83f * seed + min(3.8f, 2.36f * i.gloss))
                   - r * (.41f + .33f * age) + seed * 19.7f;
        float visible = 1.f - smoothstep(.089f, .43f, fwidth(bend));
        float buckle = sin(tau * bend + .912f * stain);
        float slope = amplitude * visible * ridgeFade * (.022f + .081f * breadth) * (.22f + .78f * r);
        s.normal = safeUnit(s.normal + slope * (basis[1] * buckle
                          + basis[0] * sign(i.uv.x - .5f) * (.47f - stain)));
        pockets = mix(.5f, stain + .091f * veins.w + .124f * buckle * visible, near);
        if (k==1u) {
            // Corrugations divide the lobes of the skylight parallel to
            // secondary veins. Suppress them when a rib becomes subpixel.
            float coverage=1.f-smoothstep(.074f,.389f,fwidth(ridges));
            float pleat=sin(tau*ridges+.653f*stain+.23f*veins.w);
            float flute=(.019f+.059f*stain)*coverage*pleat*(.314f+.686f*r)
                       + .065f*(veins.w-.5f);
            s.normal=safeUnit(s.normal+basis[1]*amplitude*flute*ridgeFade);
            pockets += near * (.31f * (veins.w - .5f) - .13f * coverage * pleat);
        }
        pigment *= 1.f + near * ((veins.w - .5f) * .131f + (stain - .5f) * .169f);
        relief = veins.z * near;
        pigment += float3(.277f, .364f, .158f) * relief;
    } else if (near > .001f && (k == 6 || k == 7 || k == 17)) {
        // Parallel bundles on sword leaves and grass run from base to tip.
        float fibres = i.uv.x * (4.f + 13.f * breadth) + .118f * sin(t * 7.14f + seed * tau);
        float stripe = floraVein(fibres, .142f);
        float spine = exp(-r * 21.f) * (1.f - smoothstep(.07f, .38f, fwidth(r)));
        relief = near * (.164f * spine + .051f * stripe);
        float groove = .156f * spine * sign(i.uv.x - .5f) + .053f * stripe * sign(fract(fibres) - .5f);
        s.normal = safeUnit(s.normal + basis[0] * near * groove);
        pigment += relief * float3(.231f, .286f, .134f);
        pockets = mix(.5f, noise2(i.uv * float2(3.2f, 1.94f) + 21.f * seed), near);
    }
    pigment = mix(pigment, pigment.g * float3(.662f, .972f, .598f), lower * .47f);
    // Golden-green transmitted light under thin or folded blades. Young
    // leaves and the pale underside filter toward yellow-green, while the
    // leathery upper face of an old leaf stays cooler and deeper. Keep the
    // sky reflection and individual beads spectrally neutral.
    float sap = (k == 1u ? 1.f : (k == 5u ? .48f : (k == 6u ? .26f : .34f)))
              * (1.f - damage) * (1.f - rim);
    float warm = saturate(.19f + .45f * seed + .28f * lower + .16f * firstFlush
                          + .10f * (1.f - worn));
    pigment *= 1.f + sap * mix(float3(.004f, .016f, -.167f),
                               float3(.112f, -.008f, -.416f), warm);
    // A thick bright lip reads as a plastic edge. Keep a faint matte rim
    // tint; transmission already carries the thin margin.
    pigment = pigment * (1.f + lower * .103f) + rim * float3(.042f, .062f, .018f);
    s.albedo = linearize(saturate(pigment)) + float3(.0017f, .0031f, .0016f);
    s.ao = mix(.43f, 1.f, i.dye.w);
    float wet = floraCuticle(s, i, f, floraTraits(k, breadth, false), lower, rim, damage,
                             relief, pockets);
    if (near * wet > .01f && layer != 3 && ((k > 0 && k < 8) || k == 17))
        floraWater(s, i, f, basis, near * wet, k == 2 ? float2(14.f, 39.f) : float2(24.f, 57.f));
}

inline void floraStem(thread Surface &s, VertexOut i, constant Frame &f, uint k) {
    float wet = floraWetness(f);
    float seed = i.dye.y, age = i.dye.z;
    if (k == 16) {
        float clump = noise2(i.local.xz * 11.31f);
        float grit = noise2(i.local.xz * 72.1f);
        float moss = smoothstep(.56f, .87f, .62f * clump + .38f * grit);
        float stone = smoothstep(.68f, .88f, grit);
        float3 soil = mix(float3(.204f, .14f, .099f), float3(.168f, .281f, .107f), moss);
        soil = mix(soil, float3(.381f, .335f, .253f), stone);
        // Wet soil and moss darken as rain fills the pores. Before this the
        // bed only grew glossier while its albedo stayed as dry as noon.
        s.albedo = linearize(soil * (.73f + .39f * clump + .23f * grit) * (1.f - .17f * wet));
        s.rough = .94f - wet * (.18f + .263f * stone);
        s.coat = wet * (.061f + .248f * stone);
        s.ao = mix(.379f, 1.f, i.dye.w);
        return;
    }
    float2 uv = i.uv;
    float grain = noise2(uv * float2(74.f, 13.65f) + seed * 11.7f);
    float fleck = noise2(uv * float2(143.f, 301.f) + seed);
    float3 tint = mix(float3(.298f, .228f, .167f), float3(.444f, .38f, .321f), seed);
    float rough = .74f;
    if (k == 8) {
        // Curved leaf-base scars weather at different rates on the exposed
        // and sheltered sides. The carrier is periodic around the trunk.
        float theta=tau*uv.x;
        float2 around=float2(cos(theta),sin(theta));
        float2 coord=i.local.xz+float2(.148f,.319f)*i.local.y;
        float floatSeed=33.f*seed;
        float sweep=noise2(float2(uv.y*6.82f,floatSeed));
        float2 wood=float2(uv.x*34.f,uv.y*61.f)+floatSeed;
        float axis=uv.y*(43.f+22.f*seed)+1.12f*sweep+.271f*sin(uv.y*38.f+floatSeed);
        float rind=noise2(float2(around.x+2.52f*around.y+floatSeed,2.798f*axis));
        float curl=.153f*sin(2.f*theta+floatSeed+.57f*axis)+.093f*sin(5.f*theta+axis*.763f);
        float patch=noise2(coord*7.31f+floatSeed);
        float green=noise2(coord*2.3f+19.f*seed);
        float tooth=noise2(coord*38.f+13.4f*around);
        float scar=axis+curl+.118f*(rind-.5f)+.149f*(patch-.5f)+.051f*tooth;
        float seam=fract(scar)-.5f;
        float aa=fwidth(scar);
        float cover=1.f-smoothstep(.123f,.735f,aa);
        float band=hash21(float2(floor(scar),floatSeed));
        float wear=smoothstep(.19f,.73f,.49f*patch+.28f*band+.23f*rind);
        float groove=(1.f-smoothstep(.025f,.063f+.076f*wear+aa*.39f,abs(seam)))*cover;
        float ledge=exp2(-abs(seam+.119f)*23.f)*cover;
        float exposure=.174f*patch+.234f*rind+.067f*tooth+.103f*green;
        float moss=smoothstep(.52f,.8f,green*.61f+patch*.21f+tooth*.18f);
        float lichen=smoothstep(.63f,.76f,.53f*patch+.367f*tooth+.103f*fleck);
        float fibre=noise2(wood*float2(4.72f,.214f)+rind);
        float detail=1.f-smoothstep(.02f,.525f,fwidth(wood.x)+fwidth(wood.y)*.08f);
        tint=mix(tint,float3(.403f,.377f,.327f),.39f+.31f*green);
        tint*=.661f+exposure+cover*.096f*(band-.39f)+detail*.217f*(fibre-.42f);
        tint*=1.f-(.093f+.29f*wear)*groove+.121f*ledge*wear;
        tint=mix(tint,float3(.157f,.246f,.106f),moss*.721f);
        tint=mix(tint,float3(.457f,.477f,.356f),lichen*(.417f+.19f*wear));
        tint=mix(tint,float3(.213f,.341f,.124f),smoothstep(.87f,1.f,uv.y)*(.39f+.46f*seed));
        float3x3 frame=floraLeafFrame(i,s.normal);
        float2 relief=float2(.126f*(rind-.51f)+.274f*(fibre-.5f)*detail,
            -.203f*groove*sign(seam)*wear+.224f*ledge+.11f*(tooth-.49f)*detail);
        s.normal=safeUnit(s.normal+frame[0]*relief.x+frame[1]*relief.y);
        wet*=saturate(.83f+.242f*groove+.19f*(patch-.37f)-.41f*lichen);
        rough=.625f+.134f*groove+.12f*moss+.108f*lichen;
    } else if (k == 9) {
        // Flaking bark, old branch collars and the thin vertical wet
        // tracks below a fork. Stable coordinates follow the moving shoot.
        float2 q=i.local.xz+i.local.y*float2(.171f,-.143f);
        float ripple=noise2(q*12.5f);
        float old=noise2(q*31.29f+ripple);
        float fissure=floraVein(uv.x*19.f+.57f*ripple+.26f*old,.131f);
        tint*=.716f+.478f*ripple+.127f*old-.19f*fissure;
        tint=mix(tint,float3(.341f,.353f,.198f),smoothstep(.57f,.91f,old)*.334f);
        wet*=.543f+.421f*(1.f-fissure);
        rough=.714f+.138f*fissure;
    } else if (k == 10) {
        tint = float3(.258f, .417f, .14f) * (.85f + .29f * seed);
        rough = .586f;
        s.transmission = .082f;
    } else if (k == 11) {
        tint = mix(float3(.353f, .492f, .122f), float3(.426f, .29f, .108f), age);
        rough = .601f;
    }
    tint *= .794f + .268f * grain + .174f * fleck;
    s.albedo = linearize(tint * (1.f - .121f * wet));
    s.rough = rough - wet * .206f;
    s.coat = wet * (.112f + .191f * grain);
    s.ao = mix(.356f, 1.f, i.dye.w);
}

inline void floraFlower(thread Surface &s, VertexOut i, constant Frame &f,
                        uint k, uint layer, float dist) {
    float seed = i.dye.y, age = i.dye.z, v = i.uv.y;
    float u = abs(i.uv.x - .5f) * 2.f;
    float ridge = sin(i.uv.x * 73.f + .74f * sin(v * 9.f + seed)) * sin(v * 2.99f);
    float3 petal;
    if (k == 12) {
        float3 throat = float3(.992f, .541f, .108f);
        float3 open = mix(float3(.989f, .921f, .781f), float3(.983f, .644f, .556f), smoothstep(.41f, .99f, seed));
        petal = mix(throat, open, smoothstep(.036f, .543f, v + u * .27f));
        petal = mix(petal, float3(.972f, .484f, .334f),
                    .69f * smoothstep(.54f, .96f, v) * (1.f - smoothstep(.03f, .29f, age)));
    } else if (k == 13) {
        petal = mix(float3(.42f, .021f, .046f), float3(.972f, .129f, .11f), .23f + .75f * v);
        float fibers = floraVein(v * 9.f - u * (1.87f - 1.04f * v) + seed * 21.f, .126f);
        petal += float3(.063f, .184f, .064f) * powr(saturate(1.f - u), 19.f) + float3(.073f, .059f, .046f) * fibers;
        petal = mix(petal, float3(.55f, .357f, .089f), smoothstep(.81f, .96f, age) * powr(u, 4.f) * .57f);
    } else if (k == 14) {
        float2 florets = float2(i.uv.x * 14.f + v * 4.f, v * 29.f);
        florets.x += .5f * fmod(floor(florets.y), 2.f);
        float bud = 1.f - smoothstep(.21f, .58f, length(fract(florets) - .5f));
        petal = float3(.956f, .796f, .381f) * (.84f + .18f * bud + .084f * (1.f - u));
    } else {
        petal = mix(float3(.455f, .036f, .045f), float3(.982f, .353f, .084f), .18f + .82f * i.uv.x);
        petal = mix(petal, float3(.992f, .781f, .194f), smoothstep(.69f, 1.f, v));
    }
    petal = mix(petal, float3(.553f, .306f, .136f), smoothstep(.79f, 1.f, age) * .65f);
    if (layer == 2) petal *= .87f;
    if (layer == 3) petal += .071f;
    petal *= .986f + .037f * ridge;
    float wet = floraWetness(f) * (.76f + .24f * noise2(i.uv * 11.f + seed));
    s.albedo = linearize(saturate(petal));
    s.ao = .31f + .69f * i.dye.w;
    s.rough = .496f + .113f * age - .286f * wet;
    s.coat = .229f + .564f * wet;
    s.transmission = k == 14 ? .081f : .538f - .222f * age;
    if (wet > .01f && dist < 5.36f && layer != 3)
        floraWater(s, i, f, floraLeafFrame(i, s.normal), wet * (1.f - smoothstep(2.f, 5.36f, dist)),
                   float2(12.f, 21.f));
}

// Stable triplanar noise for canopy margins. The field lives in the
// undeformed coordinates so the gaps travel with the individual branches.
inline float floraMottle(float3 p) {
    float2 slice = float2(27.f, 53.f) * floor(p.z);
    return mix(noise2(p.xy + slice), noise2(p.xy + slice + float2(27.f, 53.f)),
               smoothstep(0.f, 1.f, fract(p.z)));
}

// Canopy margin openings. The field lives in undeformed world coordinates
// so the gaps travel with the branch. Raster, reflection, shadow and
// indirect rays call this same test; `n` faces the viewing ray and `view`
// points back along it, so the silhouette bite matches the camera view.
inline bool floraGroveGap(float kind, float3 stable, float seed, float flutter,
                          float3 n, float3 view, float footprint) {
    (void)footprint;
    if (kind <= .74f) return false;
    float grain = .46f * floraMottle(stable * 1.92f + seed * 17.f)
                + .37f * floraMottle(stable * 5.74f + seed * 6.1f)
                + .17f * floraMottle(stable * 14.1f);
    float twig = floraMottle(stable * float3(8.f, 13.f, 8.f));
    float trim = smoothstep(.62f, 1.f, flutter);
    float bite = 1.f - smoothstep(0.f, .65f, abs(dot(n, view)));
    return .69f * grain + .31f * twig < .422f + .157f * trim + .063f * bite;
}

inline void floraGrove(thread Surface &s, VertexOut i, constant Frame &f) {
    float3 stable = i.local;
    float seed = i.dye.y, ao = i.dye.z;
    float n = floraMottle(stable * 1.92f + seed * 17.f);
    float patch = floraMottle(stable * 5.74f + seed * 6.1f);
    float fine = floraMottle(stable * 14.1f);
    float grain = .46f * n + .37f * patch + .17f * fine;
    float twig = floraMottle(stable * float3(8.f, 13.f, 8.f));
    float wet = floraWetness(f);
    // Same opening function as the ray passes (floraLeafGap/floraGroveGap),
    // so a gap seen in the main view is also open to shadows and reflections.
    if (floraGroveGap(i.dye.x, stable, seed, i.dye.w, s.normal, safeUnit(f.eye.xyz - i.w),
                      0.f))
        discard_fragment();
    if (i.dye.x > .74f) {
        float resolved = 1.f - smoothstep(.037f, .127f, length(fwidth(stable)));
        float3 tint = mix(float3(.124f, .271f, .174f), float3(.292f, .416f, .184f), seed);
        tint *= mix(float3(.853f,.844f,.897f), float3(1.086f,1.143f,.971f), n);
        float3 lobes = float3(patch, twig, fine) - float3(.49f, .52f, .51f);
        s.normal = safeUnit(s.normal + lobes * (.467f + .426f * resolved));
        s.albedo = linearize(tint * (.561f + patch * .89f));
        s.ao = .396f + .568f * ao;
        float crown = smoothstep(-.31f, .87f, s.normal.y);
        wet *= .45f + .371f * crown + .179f * ao;
        s.rough = .716f - .366f * wet * (.53f + .47f * twig);
        s.coat = wet * (.118f + .331f * resolved * smoothstep(.51f, .882f, twig));
        s.transmission = .134f + .196f * ao + .106f * twig;
    } else if (i.dye.x > .294f) {
        float2 uv = stable.xz + stable.y * float2(.32f, -.23f);
        float bark = noise2(uv * float2(8.4f, 1.66f));
        s.albedo = linearize(float3(.266f, .227f, .174f) * (.743f + .47f * bark));
        s.rough = .807f - .197f * wet;
        s.ao = .465f + .38f * ao;
        s.coat = wet * .155f;
    } else {
        float3 tint = mix(float3(.091f, .144f, .105f), float3(.187f, .26f, .133f),
                          smoothstep(.493f, .871f, s.normal.y));
        s.albedo = linearize(tint * (.417f + .978f * grain + .141f * fine));
        s.rough = .921f - .153f * wet;
        s.ao = .665f + .21f * grain;
        s.coat = .062f * wet;
    }
}

// Cooler rain haze separates successive ridgelines and the seaward palms.
// This accounts for local vapour in addition to the coast-wide distance fog.
inline void floraHaze(thread Surface &s, float dist, constant Frame &f, bool palm) {
    // The shared atmospheric pass already integrates the air in front of
    // a crown. Reserve the additional sea mist for the deeper tree line.
    float vapour = palm ? mix(.061f, 1.f, smoothstep(27.f, 43.f, dist))
                        : mix(.32f, 1.f, smoothstep(22.f, 36.f, dist));
    float veil = 1.f - exp(-max(0.f, dist - 6.f) * (.001f + .0044f * f.climate.x) * vapour);
    s.albedo *= 1.f - veil;
    s.coat *= 1.f - veil;
    s.rough += (.74f - s.rough) * veil;
    // Light.fogMix runs after this shading, so an airlight term written here
    // is attenuated by the shared fog a second time. Deliver the extra sea
    // mist in front of that pass, at the shared fog's colour, so far crowns
    // fade toward the same horizon instead of being darkened by both veils.
    float shared = 1.f - exp(-max(0.f, dist - 6.f) * (.00285f + .0031f * f.climate.x));
    s.emission += float3(.095f, .151f, .211f) * f.climate.z * veil / max(.04f, 1.f - shared);
}

inline void finishBotany(thread Surface &s, VertexOut i, constant Frame &f, texture2d<float> botany) {
    if (i.family != 4 && i.family != 5) return;
    s.metal = 0.f;
    s.transmission = 0.f;
    s.emission = float3(0.f);
    float dist = distance(i.w, f.eye.xyz);
    if (i.family == 5) {
        floraGrove(s, i, f);
        floraHaze(s, dist, f, false);
        return;
    }
    uint species = uint(round(i.dye.x * 255.f));
    uint layer = uint(round(i.aux.w * 255.f));
    if (species == 6 && layer >= 4)
        floraPalm(s, i, f, dist, layer == 5);
    else if (species < 8 || species == 17)
        floraLeaf(s, i, f, botany, species, layer, dist);
    else if (species < 12 || species == 16)
        floraStem(s, i, f, species);
    else
        floraFlower(s, i, f, species, layer, dist);
    // First-bounce colour from warm panes and low bollards. Direct lights
    // and sky reflections are evaluated separately by the common light pass.
    float3 source = safeUnit(2.f * i.aux.xyz - 1.f);
    float incidence = dot(source, s.normal);
    float through = s.transmission * max(.0f, -incidence);
    float bounce = 1.66667f * i.fx.w * f.climate.w * (.086f + .066f * max(.0f, incidence) + .227f * through);
    s.emission += warmLED * s.albedo * bounce * s.ao;
    floraHaze(s, dist, f, (species == 6 && layer >= 4) || species == 8);
}
