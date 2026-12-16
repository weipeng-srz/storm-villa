import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { contactAtlas, contactHeight, eaveSites, fieldSpan, seeded, sources } from '../mac/Scene/hydroAtlas.js'
import { enclosure, ground, inPool } from '../mac/Scene/layout.js'

// Rain-field / eave-stream data contracts. The 097 review found that the
// upper east eave's 164 sites fell to a hard-coded y=4.44 in mid-air, the
// upper court eave had no drip sites, lower eave drops sat under the upper
// overhang, the east planters were not reached, the gym light well stayed
// dry, and `enclosure()` missed the 47 cm upper overhang. The checks below
// (1) always pin the JS -> bake -> Rain.swift -> Rain.metal channel order and
// counts, and (2) once opt-hydro's new data lands, verify every landing
// height against the surface actually under the ballistic landing, the new
// eave rows, the sheltered/splash mask and the enclosure term.

const root = fileURLToPath(new URL('../', import.meta.url))
const read = path => readFileSync(root + path, 'utf8')
const atlas = contactAtlas()
const sites = eaveSites()

// Default weather (Player.swift: windAngle -25.53973°, wind 0.92) — the same
// reference wind opt-hydro uses when baking landing levels.
const WIND = { x: Math.cos(-25.53973 * Math.PI / 180), y: Math.sin(-25.53973 * Math.PI / 180) }
const WIND_STRENGTH = .92

// Replica of Rain.metal rainEave's drop impact with the intended outward
// rule: side eaves (gym west, east facades) throw -x, the top terrace throws
// -z, the court and south eaves throw +z.
function landing(site) {
  const [x, y, z, , level, , , scatter] = site
  const side = x > 14.8 && z < 26.05
  const street = z < 0 || z > 20
  const outx = side ? -1 : 0, outz = side ? 0 : (street ? 1 : -1)
  let px = x + outx * .012, pz = z + outz * .012
  let ax = .81 * WIND_STRENGTH * WIND.x, az = .81 * WIND_STRENGTH * WIND.y
  const add = Math.max(.052 - (ax * outx + az * outz), 0)
  ax += outx * add; az += outz * add
  const lx = outx * (.105 + .047 * scatter) + outz * .09 * (scatter - .5)
  const lz = outz * (.105 + .047 * scatter) - outx * .09 * (scatter - .5)
  const vy = -.19 - .28 * scatter
  const drop = Math.max(.001, y - level)
  const hit = (vy + Math.sqrt(vy * vy + 19.62 * drop)) / 9.81
  return { x: px + lx * hit + .5 * ax * hit * hit, z: pz + lz * hit + .5 * az * hit * hit }
}

// Height of the real horizontal surface under a landing point: the east
// planter beds / court steps, the gym light-well floor and ledges, or the
// normal exposed-surface height (contactHeight/ground).
function surfaceAt(x, z) {
  if (z > 18.84 && z < 25.98 && x >= 12.90 && x <= 14.86) {
    if (x >= 14.83) return z < 25.90 ? 4.54 : 4.44
    if (x >= 14.57) return 4.44
    if (z >= 19.07 && z <= 25.69 && x <= 14.50) return 4.64
    if (z >= 19.02 && z <= 25.72 && x <= 14.56) return 4.61
    return 4.44
  }
  if (x >= 12.90) {
    if (z < -4.98) return .96
    if (z < -2.91) return 1.01
    if (z < 0) return 0
    if (z < 9.07) return .52
    if (z < 18.675) return .197
    if (z < 18.72) return .291
  }
  return contactHeight(x, z) ?? ground(x, z)
}

const eaveRows = list => {
  const rows = []
  for (let i = 0; i < list.length; i += 8) rows.push(Array.from(list.slice(i, i + 8)))
  return rows
}
const rows = eaveRows(sites)
const near = (a, b, tol = .02) => Math.abs(a - b) <= tol

// --- always-on data contracts -------------------------------------------

test('the rain atlas packs the same fields the shader and Swift decoder expect', () => {
  assert.equal(fieldSpan, 9, '9 m ripple tile is hard-coded in Rain.metal (/9.f)')
  assert.equal(sources, 6350)
  // Counts follow from the generator: 12 periodic copies per source, clipped
  // to the wrap band for the wave map and to exposed surfaces for impacts.
  const random = seeded(83247)
  let expectedWaves = 0, expectedEvents = 0
  for (let i = 0; i < sources; i++) {
    const s = random(), q = random()
    random(); random() // phase, size
    for (let j = -1; j < 2; j++) for (let k = -2; k < 3; k++) {
      const u = s + j, v = q + k
      if (u > -.041 && u < 1.041 && v > -.041 && v < 1.041) expectedWaves++
      if (contactHeight(u * fieldSpan, v * fieldSpan) !== null) expectedEvents++
    }
  }
  assert.equal(atlas.waves.length, expectedWaves * 4, 'wave copies do not match the periodic atlas layout')
  assert.equal(atlas.events.length, expectedEvents * 5, 'impact events do not match the exposed mask')
  assert.equal(atlas.spread.size, sources)
  // The 9 m tile only wraps one cell either side, so the wave copy count is
  // fixed at 7,462; the third positive tile only adds impact events in the
  // open gym light well (z 18.84..25.98).
  assert.equal(atlas.waves.length / 4, 7462)
  assert.ok(atlas.events.length / 5 > 26000 && atlas.events.length / 5 < 30000,
    `unexpected impact count ${atlas.events.length / 5}`)
  // Every event carries the spread of its phase and lands on the surface
  // contactHeight reports for that tile. Pool events are flagged separately
  // by the baker (inPool -> last field 1), so their height is the waterline 0.
  for (let i = 0; i < atlas.events.length; i += 5) {
    const [x, y, z, phase, size] = atlas.events.slice(i, i + 5)
    assert.ok(Number.isFinite(x + y + z + phase + size))
    assert.equal(y, contactHeight(x, z))
    const spread = atlas.spread.get(phase)
    assert.ok(spread >= 0 && spread <= .053, `unexpected spread ${spread}`)
    assert.ok([0, .012, .026, .053].some(r => Math.abs(r - spread) < 1e-9), `spread ${spread} is not a safe radius`)
    if (inPool(x, z)) assert.equal(y, 0)
  }
  // Wave seeds live inside the wrap band so the 9 m tile has no cut rings.
  let wrapped = 0
  for (let i = 0; i < atlas.waves.length; i += 4) {
    const [u, v] = atlas.waves.slice(i, i + 2)
    assert.ok(u > -.041 && u < 1.041 && v > -.041 && v < 1.041, `wave seed ${u},${v} outside the wrap band`)
    if (u < 0 || u >= 1 || v < 0 || v >= 1) wrapped++
  }
  assert.ok(wrapped > 0, 'missing periodic wave copies across the tile seams')

  // JS -> bake.mjs -> AssetCatalog/Rain.swift -> Rain.metal channel order.
  const bake = read('mac/Tools/bake.mjs')
  const swift = read('mac/Sources/Rain.swift')
  const metal = read('mac/Shaders/Rain.metal')
  assert.match(bake, /seeds\.push\(x,z,phase,size,hydro\.spread\.get\(phase\)\?\?0\)/)
  assert.match(bake, /pattern\.push\(x,y,z,phase,size,hydro\.spread\.get\(phase\)\?\?0,inPool\(x,z\)\?1:0\)/)
  assert.match(bake, /write\('rainSeeds\.f32',new Float32Array\(seeds\)\)/)
  assert.match(bake, /write\('splashes\.f32',new Float32Array\(pattern\)\)/)
  assert.match(bake, /write\('eaves\.f32',new Float32Array\(eaveSites\(\)\)\)/)
  assert.match(swift, /elements\(world\.rainSeeds,\s*5\)/)
  assert.match(swift, /elements\(world\.splashes,\s*7\)/)
  assert.match(swift, /elements\(world\.eaves,\s*8\)/)
  // Ring seeds: [u, v, phase, size, spread]; the shader advances 5 floats per
  // instance and reads the 9 m tile coordinate from s[0..1].
  assert.match(metal, /device const float \*s=seeds\+5\*n;/)
  assert.match(metal, /float phase=s\[2\],size=s\[3\];/)
  assert.match(metal, /rainWander\(ev\.key,s\[4\]\)\)\/9\.f/)
  // Impact contacts: [x, y, z, phase, size, spread, pool].
  assert.match(metal, /float3 base=float3\(s\[0\],s\[1\],s\[2\]\);\s*\n\s*float phase=s\[3\],size=s\[4\],spread=s\[5\];\s*\n\s*bool pool=s\[6\]==1\.f;/)
  // Eave outlets: [x, y, z, phase, level, delay, size, scatter].
  assert.match(metal, /float3 outlet=float3\(s\[0\],s\[1\],s\[2\]\);\s*\n\s*float phase=s\[3\],level=s\[4\],delay=s\[5\],size=s\[6\],scatter=s\[7\];/)
})

test('eave sites form deterministic 3–7 drop groups with consistent fields', () => {
  assert.deepEqual(eaveSites(), sites, 'eaveSites() must be deterministic')
  assert.ok(Array.isArray(sites))
  assert.equal(sites.length % 8, 0)
  assert.ok(rows.length >= 476, `only ${rows.length} eave drops; the four original eaves already had 476`)
  assert.ok(rows.length < 800, `unexpected eave drop count ${rows.length}`)
  assert.ok(rows.every(row => row.every(Number.isFinite)), 'non-finite eave field')
  // Group drops by the shared release clock (x,y,z,phase,level) and check the
  // member spacing/delay pattern and the drop size envelope.
  let drops = 0, groups = 0
  for (let i = 0; i < rows.length;) {
    const first = rows[i]
    const [x, y, z, phase, level] = first
    assert.ok(y > level, `eave at ${x},${y},${z} does not start above its landing height ${level}`)
    assert.ok(level >= 0 && level <= 5.5, `unexpected landing height ${level}`)
    assert.ok(phase >= 0 && phase < 1, `phase ${phase} outside [0,1)`)
    assert.equal(first[5], 0, 'first drop of a group must have zero delay')
    let members = 0
    while (i + members < rows.length) {
      const row = rows[i + members]
      if (!near(row[0], x, 1e-9) || !near(row[1], y, 1e-9) || !near(row[2], z, 1e-9) ||
          !near(row[3], phase, 1e-9) || !near(row[4], level, 1e-9)) break
      assert.ok(row[5] >= 0 && row[5] < .3, `delay ${row[5]} out of range`)
      assert.ok(row[6] >= .7 && row[6] < 1.4, `drop size ${row[6]} out of range`)
      assert.ok(row[7] >= 0 && row[7] < 1, `scatter ${row[7]} out of range`)
      members++
      drops++
    }
    assert.ok(members >= 3 && members <= 7, `eave group at ${x},${y},${z} has ${members} drops`)
    groups++
    i += members
  }
  assert.equal(drops, rows.length)
  assert.ok(groups >= 95 && groups <= 140, `unexpected eave group count ${groups}`)
})

test('contactHeight exposes only real outdoor surfaces', () => {
  // Pool waterline and known planter / overhang / out-of-bounds roofs.
  assert.equal(contactHeight(-1, 5), 0)
  for (const [x, z] of [[8, -3.9], [14.98, 1.1], [5, 23], [1, -3.5], [2.3, -10.25]]) {
    assert.equal(contactHeight(x, z), null, `sheltered/occupied point ${x},${z} accepts rain`)
  }
  for (const [x, z] of [[.65, -.31], [5.25, -3.18], [4.26, 10.5], [5.8, 16.9], [5, 17.13]]) {
    assert.equal(contactHeight(x, z), ground(x, z), `exposed point ${x},${z} does not use the ground height`)
  }
  // The function is deterministic and finite wherever it reports a surface.
  for (let x = -.2; x <= 16.4; x += .37) for (let z = -12; z <= 26.5; z += .61) {
    const y = contactHeight(x, z)
    assert.ok(y === null || Number.isFinite(y), `contactHeight(${x.toFixed(2)},${z.toFixed(2)}) = ${y}`)
  }
})

// --- gated on the 097 data landing --------------------------------------

const overhangFixed = contactHeight(8, -9.7) === null
const oldEave = rows.some(r => near(r[1], 7.45) && r[2] < 18.8 && near(r[4], 4.44))
const eaveFixed = overhangFixed && !oldEave
const PENDING_EAVE = 'opt-hydro 097 eave data not landed yet: contactHeight(8,-9.7)=' + contactHeight(8, -9.7) + ', upper-east floating 4.44=' + oldEave

test('the upper overhang shelters the court and the gym light well catches rain', t => {
  if (!overhangFixed) {
    t.skip(PENDING_EAVE)
    return
  }
  // 47 cm upper floor projection: for x in [4.06,14.82] the exposed surface
  // starts at z > -9.59; west of the overhang the old -10.02 boundary stays.
  for (const [x, z] of [[8, -9.7], [4.06, -9.7], [14.82, -9.7], [5, -10.0], [13.5, -9.8], [8, -10.03]]) {
    assert.equal(contactHeight(x, z), null, `${x},${z} is under the upper overhang`)
  }
  for (const [x, z] of [[4.0, -9.7], [3.9, -10.0], [8, -9.58], [14.7, -9.58]]) {
    assert.equal(contactHeight(x, z), ground(x, z), `${x},${z} should be exposed to the court rain`)
  }
  // The west light well (no roof) is no longer dry: it reports the gym floor
  // and ledges at 4.44..4.64 instead of null.
  const well = []
  for (let z = 18.9; z <= 25.9; z += .35) for (let x = 13.0; x <= 14.8; x += .3) well.push(contactHeight(x, z))
  assert.ok(well.every(v => v !== null && v >= 4.44 && v <= 4.64), 'gym light well still has dry / out-of-range samples')
  assert.ok(well.some(v => v === 4.44) && well.some(v => v > 4.44), 'light-well ledges missing')
  assert.equal(contactHeight(13.6, 22) > ground(13.6, 22), true, 'light well must sit above the outdoor ground height')
  // The sheltered strip must no longer generate splash events, while the
  // open gym light well now receives them.
  let wellEvents = 0
  for (let i = 0; i < atlas.events.length; i += 5) {
    const [x, , z] = atlas.events.slice(i, i + 3)
    assert.ok(!(x >= 4.06 && x <= 14.82 && z > -10.02 && z < -9.59), `splash event in the sheltered strip at ${x},${z}`)
    if (x >= 12.9 && x <= 14.86 && z > 18.84 && z < 25.98) wellEvents++
  }
  assert.ok(wellEvents > 100, `only ${wellEvents} splash events reach the gym light well`)
})

test('every eave drop lands on a real surface and new eaves reach the court, planters and light well', t => {
  if (!eaveFixed) {
    t.skip(PENDING_EAVE)
    return
  }
  // Expected roof rows (outlet heights and lines) from Masonry/Gym geometry.
  const hasRow = (test, name) => assert.ok(rows.some(test), 'missing eave row: ' + name)
  hasRow(r => near(r[1], 7.25) && near(r[2], 17.151, .02), 'top terrace eave')
  hasRow(r => near(r[1], 4.046) && near(r[2], -10.026, .02), 'lower court eave')
  hasRow(r => near(r[1], 7.53) && near(r[2], -9.564, .02), 'upper court eave')
  hasRow(r => near(r[1], 3.97) && r[0] > 14.8, 'lower east eave')
  hasRow(r => near(r[1], 7.45) && r[0] > 14.8 && r[2] < 18.8, 'upper east eave')
  hasRow(r => near(r[1], 7.52) && near(r[0], 14.93, .02), 'gym west eave')
  hasRow(r => near(r[1], 7.45) && near(r[2], 26.165, .02), 'gym south eave')
  // The lower court row must stop at x=4.06 so no low drop starts under the
  // upper overhang.
  for (const row of rows) if (near(row[1], 4.046) && near(row[2], -10.026, .02)) {
    assert.ok(row[0] < 4.06, `lower court eave site ${row[0]} sits under the upper overhang`)
  }
  // No upper-east drop may be baked to the old mid-air 4.44; every landing
  // height must equal the surface under the reference-wind impact point.
  const levels = new Set()
  let upperEast = 0
  for (const row of rows) {
    const [x, y, z, , level] = row
    const hit = landing(row)
    const surface = surfaceAt(hit.x, hit.z)
    assert.ok(Math.abs(level - surface) <= .06,
      `eave at ${x.toFixed(2)},${y},${z.toFixed(2)} lands at ${hit.x.toFixed(2)},${hit.z.toFixed(2)} on ${surface.toFixed(2)} but was baked at ${level}`)
    assert.ok(y - level >= 1, `eave at ${x},${y},${z} falls only ${(y - level).toFixed(2)} m`)
    levels.add(Math.round(level * 1000) / 1000)
    if (near(y, 7.45) && x > 14.8 && z < 18.8) {
      upperEast++
      assert.notEqual(level, 4.44, 'upper east eave still lands at the floating y=4.44')
      assert.ok(level <= 1.01, `upper east eave at z=${z} lands on ${level}, expected court/planter surface`)
    }
  }
  assert.ok(upperEast >= 150, `only ${upperEast} upper-east eave drops found`)
  // East planter beds: z 0..9.07 -> 0.52, z 9.07..18.675 -> 0.197; court steps
  // and paving (0, 0.96, 1.01) and the gym floor (4.44) are all covered.
  for (const level of [0, .197, .52, .96, 1.01, 3.7, 4.44]) {
    assert.ok(levels.has(level), `no eave drop lands on the ${level} surface`)
  }
  // No drop lands in the old floating band between the lower eave (3.97)
  // and the upper floor except the gym floor at 4.44.
  for (const level of levels) assert.ok(level <= 3.97 || level >= 4.44, `floating landing height ${level}`)
})

test('enclosure() accounts for the 47 cm upper overhang above the rain court', t => {
  if (!(enclosure(8, -9.7).shelter > 0)) {
    t.skip('pending opt-hydro/opt-plan: enclosure() upper overhang term not landed yet (enclosure(8,-9.7).shelter=' + enclosure(8, -9.7).shelter + ')')
    return
  }
  assert.ok(enclosure(8, -9.7).shelter > .02, 'upper overhang should shelter the court')
  assert.ok(enclosure(8, -10.0).shelter >= enclosure(8, -9.7).shelter, 'shelter should not drop deeper under the overhang')
  assert.ok(enclosure(12, -9.7).shelter > .02, 'overhang spans the court width')
  assert.ok(enclosure(3, -9.7).shelter <= .02, 'west of the overhang is exposed')
  assert.ok(enclosure(8, -9.5).shelter <= .02, 'south of the overhang edge is exposed')
})

test('the native shader and Swift enclosure copy agree with the new eave directions', t => {
  const metal = read('mac/Shaders/Rain.metal')
  const swift = read('mac/Sources/Navigation.swift')
  const shaderOk = !/street\s*=\s*outlet\.z\s*<\s*-10(?:\.0*)?f?\s*;/.test(metal)
  if (!shaderOk) {
    t.skip('pending vis-water/opt-hydro: Rain.metal rainEave still uses street=outlet.z<-10; new upper-court (z=-9.564) and gym south (z=26.165) rows need z<0||z>20')
    return
  }
  assert.match(metal, /outlet\.z\s*<\s*0(?:\.0*)?f?\s*\|\|/, 'rainEave street test does not cover z<0 (upper court)')
  assert.match(metal, /outlet\.z\s*>\s*20(?:\.0*)?f?/, 'rainEave street test does not cover z>20 (gym south)')
  assert.match(metal, /side\s*=\s*outlet\.x\s*>\s*14\.8f?\s*&&\s*outlet\.z\s*<\s*26\.05f?/, 'side eaves must exclude the gym south row')
  if (!/9\.59/.test(swift)) {
    t.skip('pending safe-capture/opt-hydro: Navigation.swift enclosure() has no upper-overhang (9.59) term yet')
    return
  }
  assert.match(swift, /4\.06/, 'Swift enclosure copy lacks the 4.06 west edge of the upper overhang')
})
