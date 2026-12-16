// 046: low-frequency indoor bounce precompute for the smooth tier (q0).
//
// room-bounds.mjs calls computeRoomBounce() while certifying the room cache and
// embeds the result in room-bounds.json. The renderer uploads bounce.data as a
// small float buffer (~32 KB for the current rooms); Light.metal samples it in
// illuminate() only when lens.y < .5 (q0), replacing the analytic interior fill
// with precomputed sky / cloud-break / lamp / open-door components that are
// recombined at runtime by daylight, weather, door state and lamp intensity.
//
// Model (deterministic, no randomness, no external dependencies):
//   * Static room zones are taken from the baked scene groups (room furniture
//     shells, the Gym union, gallery corridors and stair) and are only kept
//     when their centre lies inside a certified room box.
//   * Clear panes and sliding doors become rectangular openings. For each
//     certified room, the pane rectangles are clipped to that room's footprint.
//   * The room envelope is the zone AABB; its six faces take an area-weighted
//     albedo proxy from the real family-2 triangles inside the zone (dye *
//     texture mean) and emit one diffuse bounce.
//   * Sky (cool), cloud-break sun (warm), lamp (warmLED), terrace-door and
//     entry-door components are solved separately at each 2x2x2 probe as
//     first-order spherical harmonics in the surface normal.
//   * Runtime recombination:
//       sky * daylight * skyTint
//     + sun * daylight * skyBreakPower
//     + lamp * lamplight
//     + doorT * door.x * daylight * (skyTint + .35 * skyBreakPower * sunTint)
//     + doorE * door.y * daylight * (same)
//     Weather/lightning keep acting through those live frame scalars.
//
// This is a lighting approximation only: it never changes what rays are reused
// and is not part of the moving-geometry safety certificate.

export const BOUNCE_LAYOUT = Object.freeze({
  version: 1,
  grid: [2, 2, 2],
  probesPerRoom: 8,
  components: ['sky', 'sun', 'lamp', 'doorTerrace', 'doorEntry'],
  shCoefficients: 4,
  channels: 3,
  floatsPerProbe: 60,
  headerFloats: 4,
  roomHeaderFloats: 8,
  roomBlockFloats: 488,
})

const ROOM_GROUPS = [
  ['Tea room', 'tea'],
  ['Court lounge', 'reception'],
  ['Sea suite', 'master'],
  ['Rain lounge', 'lounge'],
  ['岛台厨房', 'kitchen'],
  ['海景餐厅', 'dining'],
  ['藏书室', 'library'],
  ['雨庭浴室', 'bath'],
  ['衣帽间', 'dressing'],
  ['影音室', 'cinema'],
  ['花园客卧', 'guest'],
  ['海风画室', 'atelier'],
  ['Open stair and pendant cascade', 'stair'],
]
const GALLERIES = [
  {label: 'Gallery corridor lower', lo: [21.85, 0.86, -19.9], hi: [23.45, 4.38, 18.6]},
  {label: 'Gallery corridor upper', lo: [21.85, 4.44, -19.9], hi: [23.45, 7.45, 18.6]},
]
const BREAK = (() => { const v = [-0.8634021, 0.0705215, -0.4995633]; const l = Math.hypot(...v); return v.map(x => x / l) })()
const SUN_COLOR = [1.0, 0.86, 0.72]
const WARM_LED = [1.0, 0.472, 0.152]
const TEX_FACTOR = {0: .55, 16: .55, 1: .42, 3: .42, 9: .42, 2: .42, 10: .42, 13: .42,
  4: .18, 19: .18, 5: .60, 11: .60, 6: .25, 7: .35, 8: .25, 14: .22, 15: .22, 18: .04}

const clamp = (x, a, b) => Math.min(b, Math.max(a, x))
const sat = x => clamp(x, 0, 1)
const smoothstep = (a, b, x) => { const t = sat((x - a) / (b - a)); return t * t * (3 - 2 * t) }
const add3 = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
const addScaled = (a, b, s) => [a[0] + b[0] * s, a[1] + b[1] * s, a[2] + b[2] * s]
const mul3 = (a, b) => [a[0] * b[0], a[1] * b[1], a[2] * b[2]]
const scale3 = (a, s) => [a[0] * s, a[1] * s, a[2] * s]
const dot3 = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
const sub3 = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]]

function hemispheric(n) {
  const t = sat(.51 + .49 * n[1])
  return [.195 + (.718 - .195) * t, .189 + (.848 - .189) * t, .187 + (1 - .187) * t]
}

function linearizeByte(c) {
  c /= 255
  return c <= .04045 ? c / 12.92 : ((c + .055) / 1.055) ** 2.4
}

function albedoProxy(code, bytes, v) {
  const f = TEX_FACTOR[code] ?? .32
  return [0, 1, 2].map(k => clamp(linearizeByte(bytes[48 * v + 32 + k]) * f, .025, .72))
}

function insideBox(p, lo, hi, eps = 0) {
  return p[0] >= lo[0] - eps && p[0] <= hi[0] + eps &&
    p[1] >= lo[1] - eps && p[1] <= hi[1] + eps &&
    p[2] >= lo[2] - eps && p[2] <= hi[2] + eps
}

// Room zones come from the baked room groups. Only zones whose centre is inside
// a certified room box are included; a zone's own AABB stays the true room
// shell so the light falloff is registered to the room, not to the ray box.
export function roomZones(groups, boxes) {
  const zones = []
  const seen = new Set()
  const push = (zone) => {
    const c = [0, 1, 2].map(k => (zone.lo[k] + zone.hi[k]) * .5)
    if (!boxes.some(b => insideBox(c, b.lo, b.hi, .05))) return
    if (zone.hi[0] - zone.lo[0] < .5 || zone.hi[1] - zone.lo[1] < .5 || zone.hi[2] - zone.lo[2] < .5) return
    if (seen.has(zone.label)) return
    seen.add(zone.label)
    zones.push(zone)
  }
  const byName = new Map(groups.map(g => [g.name, g]))
  for (const [name, label] of ROOM_GROUPS) {
    const g = byName.get(name)
    if (g && Array.isArray(g.lo) && Array.isArray(g.hi)) push({label, lo: [...g.lo], hi: [...g.hi]})
  }
  const gym = groups.filter(g => /^Gym · /.test(g.name) && !/gallery|limestone court/i.test(g.name) &&
    Array.isArray(g.lo) && Array.isArray(g.hi))
  if (gym.length) push({label: 'gym',
    lo: [0, 1, 2].map(k => Math.min(...gym.map(g => g.lo[k]))),
    hi: [0, 1, 2].map(k => Math.max(...gym.map(g => g.hi[k])))})
  if (byName.has('Gallery 0') || byName.has('Gallery 1'))
    for (const g of GALLERIES) push({label: g.label, lo: [...g.lo], hi: [...g.hi]})
  return zones
}

function collectOpenings(groups) {
  const list = []
  for (const g of groups) {
    if (!Array.isArray(g.lo) || !Array.isArray(g.hi)) continue
    const clearGlass = g.clear === true && g.family === 11
    const sliding = g.family === 1 && g.rig >= 1 && g.rig <= 4 && /sliding door/i.test(g.name || '')
    if (!clearGlass && !sliding) continue
    const ext = [0, 1, 2].map(k => g.hi[k] - g.lo[k])
    let thin = 0
    for (let k = 1; k < 3; k++) if (ext[k] < ext[thin]) thin = k
    if (ext[thin] > .5) continue
    const lateral = [0, 1, 2].filter(k => k !== thin)
    const role = sliding ? (g.rig <= 2 ? 'doorTerrace' : 'doorEntry')
      : (g.rig >= 1 && g.rig <= 4 ? 'baseDoor' : 'baseGlass')
    list.push({
      role, name: g.name, thin, lateral,
      plane: (g.lo[thin] + g.hi[thin]) * .5,
      lo: [...g.lo], hi: [...g.hi],
      transmittance: role === 'baseDoor' ? .62 : role === 'baseGlass' ? .74 : .95,
    })
  }
  return list
}

function zoneOpenings(zone, openings) {
  const out = {baseGlass: [], baseDoor: [], doorTerrace: [], doorEntry: []}
  const zc = [0, 1, 2].map(k => (zone.lo[k] + zone.hi[k]) * .5)
  for (const o of openings) {
    const axis = o.thin, [u, v] = o.lateral
    const sign = o.plane >= zc[axis] ? 1 : -1
    const d = sign > 0 ? o.plane - zone.hi[axis] : zone.lo[axis] - o.plane
    if (d < -.3 || d > .8) continue
    // Clip to the room footprint with only a 2 cm reveal tolerance; a wider
    // pad would pull the neighbouring room's bay pane in as a sliver.
    const u0 = Math.max(o.lo[u], zone.lo[u] - .02), u1 = Math.min(o.hi[u], zone.hi[u] + .02)
    const v0 = Math.max(o.lo[v], zone.lo[v] - .02), v1 = Math.min(o.hi[v], zone.hi[v] + .02)
    if (u1 - u0 < .12 || v1 - v0 < .12) continue
    const nOut = [0, 0, 0]; nOut[axis] = sign
    const nIn = [0, 0, 0]; nIn[axis] = -sign
    const skyL = scale3(hemispheric(nOut), o.transmittance)
    const sunL = scale3(SUN_COLOR, o.transmittance * Math.max(0, dot3(nOut, BREAK)) * 1.7)
    out[o.role].push({axis, plane: o.plane, sign, u, v, u0, u1, v0, v1,
      area: (u1 - u0) * (v1 - v0), normal: nIn, skyL, sunL})
  }
  return out
}

function faceList(zone) {
  const faces = []
  for (let axis = 0; axis < 3; axis++) {
    for (const sign of [-1, 1]) {
      const plane = sign < 0 ? zone.lo[axis] : zone.hi[axis]
      const [u, v] = [0, 1, 2].filter(k => k !== axis)
      const normal = [0, 0, 0]; normal[axis] = -sign // inward
      faces.push({axis, sign, plane, u, v, u0: zone.lo[u], u1: zone.hi[u],
        v0: zone.lo[v], v1: zone.hi[v],
        area: (zone.hi[u] - zone.lo[u]) * (zone.hi[v] - zone.lo[v]), normal})
    }
  }
  return faces
}

// Uniform 3x3 midpoint quadrature over a rectangle on `axis=plane`.
function rectSamples(rect, fn) {
  let acc = [0, 0, 0], n = 0
  for (let iu = 0; iu < 3; iu++) for (let iv = 0; iv < 3; iv++) {
    const q = [0, 0, 0]
    q[rect.axis] = rect.plane
    q[rect.u] = rect.u0 + (rect.u1 - rect.u0) * (iu + .5) / 3
    q[rect.v] = rect.v0 + (rect.v1 - rect.v0) * (iv + .5) / 3
    acc = add3(acc, fn(q))
    n++
  }
  return scale3(acc, 1 / n)
}

// Irradiance at p on a surface with normal n from a Lambertian rectangle with
// radiance L. `rect.normal` points from the emitter into the room.
function rectangleIrradiance(p, n, rect, L) {
  const dA = rect.area / 9
  let acc = [0, 0, 0]
  for (let iu = 0; iu < 3; iu++) for (let iv = 0; iv < 3; iv++) {
    const q = [0, 0, 0]
    q[rect.axis] = rect.plane
    q[rect.u] = rect.u0 + (rect.u1 - rect.u0) * (iu + .5) / 3
    q[rect.v] = rect.v0 + (rect.v1 - rect.v0) * (iv + .5) / 3
    const rv = sub3(q, p)
    const r2 = dot3(rv, rv)
    if (r2 < .0004) continue
    const r = Math.sqrt(r2)
    const rhat = scale3(rv, 1 / r)
    const cosP = Math.max(0, dot3(n, rhat))
    const cosO = Math.max(0, -dot3(rect.normal, rhat))
    if (cosP <= 0 || cosO <= 0) continue
    acc = addScaled(acc, L, cosP * cosO * dA / (Math.PI * r2))
  }
  return acc
}

// Point-light irradiance used only to seed the first diffuse bounce. The direct
// lamp integral itself stays in illuminate(), so this does not double count.
function lampIrradiance(p, n, lamps) {
  let acc = [0, 0, 0]
  for (const l of lamps) {
    const to = sub3(l.pos, p)
    const r2 = dot3(to, to)
    if (r2 > 29 || r2 < 1e-6) continue
    const len = Math.sqrt(r2)
    const ldir = scale3(to, 1 / len)
    const facing = dot3(n, ldir)
    if (facing <= .001) continue
    let power = l.power
    let cone = 1
    if (l.kind === 1) {
      cone = .049 + 2.26 * Math.pow(sat(ldir[1]), 4.85)
      cone *= smoothstep(-.035, .125, ldir[1])
    }
    if (l.kind === 0 && Math.abs(l.radius - .148) < .001)
      power *= .57 + .43 * smoothstep(.27, .83, Math.abs(ldir[1]))
    const P = power * cone * facing / (r2 + .175)
    acc = addScaled(acc, WARM_LED, P)
  }
  return acc
}

function faceAlbedo(bins, face) {
  const bin = bins[face.axis * 2 + (face.sign > 0 ? 1 : 0)]
  if (bin && bin.area > .2) return scale3(bin.rgb, 1 / bin.area)
  if (face.axis === 1) return face.sign < 0 ? [.26, .22, .18] : [.42, .40, .36]
  return [.32, .28, .23]
}

// Collect area-weighted albedo proxies for family-2 interior triangles inside a
// zone. Bins are indexed by the nearest AABB face, independent of winding.
function zoneAlbedo(zone, groups, vertices, half, indices, bytes) {
  const bins = Array.from({length: 6}, () => ({area: 0, rgb: [0, 0, 0]}))
  const zc = [0, 1, 2].map(k => (zone.lo[k] + zone.hi[k]) * .5)
  for (const g of groups) {
    if (g.family !== 2 || g.rig !== 0 || !g.count || !Array.isArray(g.lo) || !Array.isArray(g.hi)) continue
    if (g.hi[0] < zone.lo[0] || g.lo[0] > zone.hi[0] ||
        g.hi[1] < zone.lo[1] || g.lo[1] > zone.hi[1] ||
        g.hi[2] < zone.lo[2] || g.lo[2] > zone.hi[2]) continue
    const end = g.first + g.count
    for (let j = g.first; j < end; j += 3) {
      const a = indices[j], b = indices[j + 1], c = indices[j + 2]
      const ax = vertices[12 * a], ay = vertices[12 * a + 1], az = vertices[12 * a + 2]
      const bx = vertices[12 * b], by = vertices[12 * b + 1], bz = vertices[12 * b + 2]
      const cx = vertices[12 * c], cy = vertices[12 * c + 1], cz = vertices[12 * c + 2]
      const mx = (ax + bx + cx) / 3, my = (ay + by + cy) / 3, mz = (az + bz + cz) / 3
      if (mx < zone.lo[0] || mx > zone.hi[0] || my < zone.lo[1] || my > zone.hi[1] || mz < zone.lo[2] || mz > zone.hi[2]) continue
      const ux = bx - ax, uy = by - ay, uz = bz - az
      const vx = cx - ax, vy = cy - ay, vz = cz - az
      const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
      const area = .5 * Math.hypot(nx, ny, nz)
      if (area < 1e-9) continue
      const an = [Math.abs(nx), Math.abs(ny), Math.abs(nz)]
      const axis = an[0] >= an[1] && an[0] >= an[2] ? 0 : an[1] >= an[2] ? 1 : 2
      const m = [mx, my, mz][axis]
      const sign = m < zc[axis] ? -1 : 1
      const bin = bins[axis * 2 + (sign > 0 ? 1 : 0)]
      const code = half[24 * a + 7]
      const rgb = albedoProxy(code, bytes, a)
      bin.area += area
      bin.rgb = addScaled(bin.rgb, rgb, area)
    }
  }
  return bins
}

function zoneLamps(zone, lights) {
  const out = []
  for (const l of lights || []) {
    if (!Array.isArray(l) || l.length < 6) continue
    const pos = [l[0], l[1], l[2]]
    if (!insideBox(pos, zone.lo, zone.hi, .65)) continue
    out.push({pos, power: l[3], kind: Math.round(l[4]), radius: l[5]})
  }
  return out
}

function round6(x) { return Math.round(x * 1e6) / 1e6 }

export function computeRoomBounce({scene, vertices, half, indices, bytes, groups, boxes}) {
  const lights = scene?.lights ?? []
  const zones = Array.isArray(groups) ? roomZones(groups, boxes) : []
  const openings = collectOpenings(groups)
  const rooms = []
  // Buffer layout: [roomCount, probesPerRoom(8), floatsPerProbe(60), gridDim(2)]
  // then per room a block of roomHeaderFloats(8) + 8*60 floats:
  //   [lo.x,lo.y,lo.z,hi.x,hi.y,hi.z,enabled,reserved]
  const data = [zones.length, 8, 60, 2]
  for (const zone of zones) {
    const faces = faceList(zone)
    const bins = zoneAlbedo(zone, groups, vertices, half, indices, bytes)
    const albedos = faces.map(f => faceAlbedo(bins, f))
    const rhoAvg = faces.reduce((s, f, i) => s + f.area * albedos[i].reduce((a, b) => a + b, 0) / 3, 0) /
      faces.reduce((s, f) => s + f.area, 0)
    const inter = clamp(1 / (1 - .68 * rhoAvg), 1, 4)
    const lamps = zoneLamps(zone, lights)
    const op = zoneOpenings(zone, openings)
    const baseOpen = [...op.baseGlass, ...op.baseDoor]
    // First-bounce radiosity per face, split by component.
    const radiosity = {sky: [], sun: [], lamp: [], doorTerrace: [], doorEntry: []}
    for (let fi = 0; fi < faces.length; fi++) {
      const f = faces[fi], rho = albedos[fi]
      const avg = fn => rectSamples(f, q => fn(q, f.normal))
      const eSky = baseOpen.reduce((acc, o) => add3(acc, {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}), [0, 0, 0])
      // Sum opening irradiance at the face (quadrature over the face, then over
      // each opening; rectangleIrradiance already integrates the opening area).
      let faceSky = [0, 0, 0], faceSun = [0, 0, 0], faceDoorT = [0, 0, 0], faceDoorE = [0, 0, 0]
      const faceQuad = (fn) => {
        let acc = [0, 0, 0]
        for (let iu = 0; iu < 3; iu++) for (let iv = 0; iv < 3; iv++) {
          const q = [0, 0, 0]
          q[f.axis] = f.plane
          q[f.u] = f.u0 + (f.u1 - f.u0) * (iu + .5) / 3
          q[f.v] = f.v0 + (f.v1 - f.v0) * (iv + .5) / 3
          acc = add3(acc, fn(q))
        }
        return scale3(acc, 1 / 9)
      }
      for (const o of baseOpen) {
        const rect = {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}
        faceSky = add3(faceSky, faceQuad(q => rectangleIrradiance(q, f.normal, rect, o.skyL)))
        faceSun = add3(faceSun, faceQuad(q => rectangleIrradiance(q, f.normal, rect, o.sunL)))
      }
      for (const o of op.doorTerrace) {
        const rect = {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}
        faceDoorT = add3(faceDoorT, faceQuad(q => rectangleIrradiance(q, f.normal, rect, o.skyL)))
      }
      for (const o of op.doorEntry) {
        const rect = {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}
        faceDoorE = add3(faceDoorE, faceQuad(q => rectangleIrradiance(q, f.normal, rect, o.skyL)))
      }
      const faceLamp = faceQuad(q => lampIrradiance(q, f.normal, lamps))
      const emit = e => scale3(mul3(rho, e), inter)
      radiosity.sky.push(emit(faceSky))
      radiosity.sun.push(emit(faceSun))
      radiosity.lamp.push(emit(faceLamp))
      radiosity.doorTerrace.push(emit(faceDoorT))
      radiosity.doorEntry.push(emit(faceDoorE))
    }
    const nx = 2, ny = 2, nz = 2
    const probes = []
    const probePoint = (ix, iy, iz) => [
      zone.lo[0] + (zone.hi[0] - zone.lo[0]) * (ix + .5) / nx,
      zone.lo[1] + (zone.hi[1] - zone.lo[1]) * (iy + .5) / ny,
      zone.lo[2] + (zone.hi[2] - zone.lo[2]) * (iz + .5) / nz,
    ]
    const faceRects = faces.map((f, i) => ({axis: f.axis, plane: f.plane, u: f.u, v: f.v, u0: f.u0, u1: f.u1, v0: f.v0, v1: f.v1, area: f.area, normal: f.normal}))
    for (let iz = 0; iz < nz; iz++) for (let iy = 0; iy < ny; iy++) for (let ix = 0; ix < nx; ix++) {
      const p = probePoint(ix, iy, iz)
      // Six orientation samples -> order-1 SH (c0,cx,cy,cz).
      const fit = (component) => {
        const dirs = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
        const E = dirs.map(n => {
          let acc = [0, 0, 0]
          if (component === 'sky') {
            for (const o of baseOpen) acc = add3(acc, rectangleIrradiance(p, n, {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}, o.skyL))
          } else if (component === 'sun') {
            for (const o of baseOpen) acc = add3(acc, rectangleIrradiance(p, n, {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}, o.sunL))
          } else if (component === 'doorTerrace' || component === 'doorEntry') {
            for (const o of op[component]) acc = add3(acc, rectangleIrradiance(p, n, {axis: o.axis, plane: o.plane, u: o.u, v: o.v, u0: o.u0, u1: o.u1, v0: o.v0, v1: o.v1, area: o.area, normal: o.normal}, o.skyL))
          }
          for (let fi = 0; fi < faces.length; fi++)
            acc = add3(acc, rectangleIrradiance(p, n, faceRects[fi], radiosity[component][fi]))
          return acc
        })
        const c0 = scale3(E.reduce(add3, [0, 0, 0]), 1 / 6)
        return [c0,
          scale3(sub3(E[0], E[1]), .5),
          scale3(sub3(E[2], E[3]), .5),
          scale3(sub3(E[4], E[5]), .5)]
      }
      const comp = {}
      for (const c of BOUNCE_LAYOUT.components) comp[c] = fit(c)
      probes.push(comp)
    }
    // Header (8 floats) then 8 probes * 60 floats.
    data.push(zone.lo[0], zone.lo[1], zone.lo[2], zone.hi[0], zone.hi[1], zone.hi[2], 1, 0)
    for (let pi = 0; pi < probes.length; pi++) {
      for (const c of BOUNCE_LAYOUT.components) for (const sh of probes[pi][c]) for (const ch of sh) data.push(round6(ch))
    }
    rooms.push({
      label: zone.label, lo: zone.lo.map(round6), hi: zone.hi.map(round6),
      lights: lamps.length,
      openings: {baseGlass: op.baseGlass.length, baseDoor: op.baseDoor.length,
        doorTerrace: op.doorTerrace.length, doorEntry: op.doorEntry.length},
      albedo: {
        floor: faces.filter(f => f.axis === 1 && f.sign < 0).map(f => albedos[faces.indexOf(f)].map(round6))[0],
        ceiling: faces.filter(f => f.axis === 1 && f.sign > 0).map(f => albedos[faces.indexOf(f)].map(round6))[0],
        walls: faces.filter(f => f.axis !== 1).map(f => albedos[faces.indexOf(f)].map(round6)),
      },
      meanAlbedo: round6(rhoAvg), interreflection: round6(inter),
      probes: probes.length,
    })
  }
  return {
    ...BOUNCE_LAYOUT,
    rooms,
    data: data.map(v => typeof v === 'number' ? round6(v) : v),
    dataBytes: data.length * 4,
    shaderCost: 'per illuminated non-water pixel at q0: 16 AABB tests + 8 probes * 5 components * 4 SH * 3 channels',
  }
}

// CLI: node mac/Tools/room-bounce.mjs <Contents/Resources> [out.json]
if (process.argv[1] && process.argv[1].endsWith('room-bounce.mjs')) {
  const {readFileSync} = await import('node:fs')
  const {resolve} = await import('node:path')
  const dir = process.argv[2]
  if (!dir) throw Error('Usage: node room-bounce.mjs <Contents/Resources> [out.json] (run room-bounds --certify first)')
  const scene = JSON.parse(readFileSync(resolve(dir, 'scene.json'), 'utf8'))
  // Read the certified boxes from the existing certificate instead of importing
  // room-bounds.mjs (which imports this helper; avoids a module cycle).
  const cert = JSON.parse(readFileSync(resolve(dir, 'room-bounds.json'), 'utf8'))
  if (!cert.certified || !Array.isArray(cert.boxes)) throw Error('Run room-bounds.mjs --certify for this bundle first')
  const vb = readFileSync(resolve(dir, 'vertices.dat')), ib = readFileSync(resolve(dir, 'triangles.dat'))
  const vertices = new Float32Array(vb.buffer, vb.byteOffset, vb.length / 4)
  const half = new Uint16Array(vb.buffer, vb.byteOffset, vb.length / 2)
  const indices = new Uint32Array(ib.buffer, ib.byteOffset, ib.length / 4)
  const bounce = computeRoomBounce({scene, vertices, half, indices, bytes: vb, groups: scene.groups, boxes: cert.boxes})
  const text = JSON.stringify(bounce, null, 1)
  if (process.argv[3]) { const {writeFileSync} = await import('node:fs'); writeFileSync(process.argv[3], text + '\n') }
  else console.log(text)
}
