import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { course } from '../mac/Scene/motion.js'
import { solids as lounge } from '../mac/Scene/lounge.js'
import { destinations, eye, bank, edge, poolLength, upper, lower, threshold, doorway } from '../mac/Scene/layout.js'
import { stair, halls, jamb, sill, entryHalf, pier, spine, east, north, south, base, rise, solids } from '../mac/Scene/plan.js'
import { gymPlan } from '../mac/Models/GymPlan.js'

// Numeric-domain contract for the generated route.json, mirrored from the
// decoder hardening in Navigation.swift (safe-capture). The route is a build
// artefact and is gitignored; when it is absent we recompute the same object
// from the scene modules in memory and validate that instead. Counts and
// navigation semantics (20 places / 28 seats / 103 obstacles / 29 tour
// points / gym place) belong to tests/review-nav*.test.mjs; this file guards
// the value domain that a decoder must be able to trust.
//
// Every bound below matches the Swift decoder: generous enough that artistic
// tuning does not trip it, tight enough that NaN/Inf, swapped fields or unit
// mistakes (degrees vs radians, centimetres vs metres) fail immediately.

const root = fileURLToPath(new URL('../', import.meta.url))
const SPAWN_GARDEN = 18
const SPAWN_GYM = 19

function recomputeRoute() {
  // Same construction as mac/Tools/export-paths.mjs; keep in step if the
  // export schema changes (safe-capture: schema/version stay at 3).
  const garden = { name: '雨庭兰影', u: 10.46, v: -6.65, yaw: 2.58, pitch: -.34 }
  const places = [...destinations, garden, gymPlan.place].map(p => ({ floor: 0, ...p }))
  const box = ([level, left, right, back, front]) => ({ level, left, right, back, front })
  const { place, solids: equipment, ...gym } = gymPlan
  const obstacles = [...solids.map(box), ...equipment.map(row => box([place.floor, ...row]))]
  return {
    version: 3,
    places,
    eye, bank, edge, poolLength, upper, lower, threshold, doorway,
    plan: {
      stair, halls, jamb, sill, entryHalf, pier, spine, east, north, south, base, rise,
      gym, solids: obstacles, lounge: lounge.map(row => box([0, ...row])),
    },
    course: course.map(([t, u, v, yaw, pitch]) => ({ t, u, v, yaw, pitch })),
  }
}

const finite = (value, path) => {
  assert.equal(typeof value, 'number', `${path} is not a number`)
  assert.ok(Number.isFinite(value), `${path} is not finite: ${value}`)
}
const within = (value, lo, hi, path) => {
  finite(value, path)
  assert.ok(value >= lo && value <= hi, `${path}=${value} is outside [${lo}, ${hi}]`)
}
const atLeast = (value, lo, path) => {
  finite(value, path)
  assert.ok(value >= lo, `${path}=${value} is below ${lo}`)
}

function checkPlace(place, path) {
  assert.equal(typeof place.name, 'string', `${path}.name must be a string`)
  assert.ok(place.name.length > 0, `${path}.name is empty`)
  assert.ok([0, 1].includes(place.floor), `${path}.floor must be 0 or 1, got ${place.floor}`)
  // Safe-capture's decoder domain.
  within(place.u, -200, 200, `${path}.u`)
  within(place.v, -200, 200, `${path}.v`)
  within(place.yaw, -8 * Math.PI, 8 * Math.PI, `${path}.yaw`)
  within(place.pitch, -Math.PI / 2, Math.PI / 2, `${path}.pitch`)
  // The authored viewpoints all live inside the modelled plot (gym front
  // 26.02, north wall -20.12, east pier 23.51). A unit or sign slip outside
  // this box is not an artistic choice.
  within(place.u, -2, 26, `${path}.u (world extent)`)
  within(place.v, -22, 28, `${path}.v (world extent)`)
}

function checkBox(box, path) {
  assert.ok([0, 1].includes(box.level), `${path}.level must be 0 or 1, got ${box.level}`)
  for (const key of ['left', 'right', 'back', 'front']) within(box[key], -200, 200, `${path}.${key}`)
  assert.ok(box.left <= box.right, `${path} has left > right`)
  assert.ok(box.back <= box.front, `${path} has back > front`)
}

function checkRoute(route, label) {
  const at = key => `${label}.${key}`
  assert.equal(route.version, 3, at('version'))
  assert.ok(Array.isArray(route.places), at('places'))
  assert.equal(route.places.length, 20, at('places.length'))
  route.places.forEach((place, i) => checkPlace(place, at(`places[${i}]`)))
  assert.equal(route.places[SPAWN_GARDEN].floor, 0, 'garden spawn must stay on the ground floor')
  assert.equal(route.places[SPAWN_GYM].floor, 1, 'gym spawn must stay on the upper floor')

  assert.ok(Array.isArray(route.course), at('course'))
  assert.ok(route.course.length >= 2 && route.course.length <= 4096, at('course.length'))
  route.course.forEach((point, i) => {
    const p = at(`course[${i}]`)
    within(point.t, 0, 3600, `${p}.t`)
    within(point.u, -200, 200, `${p}.u`)
    within(point.v, -200, 200, `${p}.v`)
    within(point.u, -2, 26, `${p}.u (world extent)`)
    within(point.v, -22, 28, `${p}.v (world extent)`)
    within(point.yaw, -8 * Math.PI, 8 * Math.PI, `${p}.yaw`)
    within(point.pitch, -Math.PI / 2, Math.PI / 2, `${p}.pitch`)
    if (i) {
      const gap = point.t - route.course[i - 1].t
      assert.ok(gap >= 0.001, `${p}.t does not advance monotonically (gap ${gap})`)
    }
  })
  assert.equal(route.course[0].t, 0, 'the tour must start at t=0')

  within(route.eye, 0, 50, at('eye'))
  within(route.bank, -5, 5, at('bank'))
  within(route.edge, 0, 200, at('edge'))
  atLeast(route.edge, 0.01, at('edge'))
  within(route.poolLength, 0, 200, at('poolLength'))
  atLeast(route.poolLength, 0.01, at('poolLength'))
  within(route.threshold, -200, 200, at('threshold'))
  within(route.doorway, -200, 200, at('doorway'))

  for (const key of ['upper', 'lower']) {
    const band = route[key], p = at(key)
    assert.ok(band && typeof band === 'object', p)
    for (const field of ['start', 'end']) within(band[field], -200, 200, `${p}.${field}`)
    atLeast(band.end - band.start, 0.01, `${p}.end - ${p}.start`)
    within(band.n, 1, 1000, `${p}.n`)
    assert.ok(Number.isInteger(band.n), `${p}.n must be an integer`)
    within(band.rise, 0, 50, `${p}.rise`)
  }

  const plan = route.plan
  assert.ok(plan && typeof plan === 'object', at('plan'))
  for (const key of ['jamb', 'sill', 'entryHalf', 'pier', 'spine', 'east', 'north', 'south', 'base', 'rise']) {
    within(plan[key], -200, 200, at(`plan.${key}`))
  }
  atLeast(plan.entryHalf, 0.1, at('plan.entryHalf'))
  assert.ok(plan.east > plan.spine, at('plan.east') + ' must be east of the spine')
  assert.ok(plan.south > plan.north, at('plan.south') + ' must be south of north')

  const st = plan.stair
  for (const key of ['left', 'right', 'bottom', 'top']) within(st[key], -200, 200, at(`plan.stair.${key}`))
  assert.ok(st.left < st.right, 'stair left must be < right')
  assert.ok(st.bottom - st.top >= 0.01, 'stair bottom must be below top')
  within(st.n, 1, 1000, at('plan.stair.n'))
  assert.ok(Number.isInteger(st.n), at('plan.stair.n') + ' must be an integer')
  // The flight rise lives on plan.rise (top-level), not inside stair.
  within(plan.rise, 0, 50, at('plan.rise'))

  assert.ok(Array.isArray(plan.halls) && plan.halls.length === 5, at('plan.halls'))
  plan.halls.forEach((hall, i) => {
    within(hall, -200, 200, at(`plan.halls[${i}]`))
    if (i) assert.ok(hall - plan.halls[i - 1] >= 0.001, at(`plan.halls[${i}]`) + ' is not strictly increasing')
  })
  assert.ok(plan.halls[0] > plan.north && plan.halls[4] <= plan.south, 'halls must lie between north and south')

  for (const key of ['solids', 'lounge']) {
    assert.ok(Array.isArray(plan[key]), at(`plan.${key}`))
    assert.ok(plan[key].length <= 4096, at(`plan.${key}.length`))
    plan[key].forEach((box, i) => checkBox(box, at(`plan.${key}[${i}]`)))
  }
  assert.ok(plan.solids.length > 0 && plan.lounge.length > 0, 'the route must carry collision boxes')

  const gym = plan.gym
  assert.ok(gym && typeof gym === 'object', at('plan.gym'))
  for (const key of ['left', 'right', 'back', 'front', 'openingLeft', 'openingRight']) within(gym[key], -200, 200, at(`plan.gym.${key}`))
  assert.ok(gym.left < gym.right && gym.back < gym.front, 'gym bounds are inverted')
  assert.ok(gym.openingLeft < gym.openingRight, 'gym doorway is inverted')
  assert.ok(gym.back >= plan.south, 'gym must not start inside the residence')
  assert.ok(gym.openingLeft >= plan.spine, 'gym doorway must be east of the spine')
  assert.ok(gym.openingRight <= plan.east, 'gym doorway must stay inside the east wall')
  assert.ok(gym.openingRight - gym.openingLeft > 0.42, 'gym doorway is too narrow')
  // The spawn point must be inside the gym room (Swift gym.fits).
  const spawn = route.places[SPAWN_GYM]
  assert.ok(spawn.u > gym.left && spawn.u < gym.right && spawn.v > gym.back && spawn.v < gym.front,
    'gym spawn is outside the gym footprint')
  // The garden spawn belongs to the rain court, not the gym or a suite.
  const garden = route.places[SPAWN_GARDEN]
  assert.ok(garden.u > 0 && garden.u < 15 && garden.v > -10.1 && garden.v < 0, 'garden spawn is outside the rain court')
}

test('the route exported from the scene modules satisfies the decoder numeric domain', () => {
  const route = recomputeRoute()
  checkRoute(route, 'route')
})

test('the exported tour and spawns stay in the authored plot with finite poses', () => {
  const route = recomputeRoute()
  for (const [i, place] of route.places.entries()) {
    assert.ok(Number.isFinite(place.u + place.v + place.yaw + place.pitch), `place ${i} (${place.name}) has a non-finite pose`)
  }
  for (const [i, point] of route.course.entries()) {
    assert.ok(Number.isFinite(point.t + point.u + point.v + point.yaw + point.pitch), `course point ${i} has a non-finite pose`)
  }
  // The tour visits the rain court, the pool deck and the terrace: the
  // authored values are metres/radians, not centimetres or degrees.
  const us = route.course.map(p => p.u), vs = route.course.map(p => p.v)
  assert.ok(Math.min(...us) > 0 && Math.max(...us) < 13, 'tour u values are outside the outdoor plot')
  assert.ok(Math.min(...vs) > -7 && Math.max(...vs) < 25, 'tour v values are outside the outdoor plot')
  assert.ok(Math.max(...route.course.map(p => Math.abs(p.yaw))) > Math.PI, 'tour yaw looks like degrees, not radians')
})

test('a generated route.json on disk matches the source and the domain', t => {
  const file = root + 'mac/Resources/route.json'
  if (!existsSync(file)) {
    t.skip('mac/Resources/route.json is a build artefact and is not present')
    return
  }
  const disk = JSON.parse(readFileSync(file, 'utf8'))
  checkRoute(disk, 'route.json')
  assert.deepEqual(disk, recomputeRoute(), 'route.json is stale; run export-paths.mjs')
})
