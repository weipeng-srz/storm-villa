import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, mkdtempSync, mkdirSync, copyFileSync, symlinkSync, rmSync, realpathSync, existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import * as L from '../mac/Scene/layout.js'
import * as P from '../mac/Scene/plan.js'
import { gymPlan } from '../mac/Models/GymPlan.js'
import { solids as loungeSolids } from '../mac/Scene/lounge.js'
import { course, duration } from '../mac/Scene/motion.js'

const { destinations, eye, bank, edge, poolLength, upper, lower, threshold, doorway, accessible, place, move } = L
const { stair, halls, jamb, sill, entryHalf, pier, spine, east, north, south, base, rise } = P
const GARDEN_ID = 18, GYM_ID = 19
const garden = { name: '雨庭兰影', u: 10.46, v: -6.65, yaw: 2.58, pitch: -.34 }
const expectedPlaces = [...destinations, garden, gymPlan.place].map(p => ({ floor: 0, ...p }))

function expectedRoute(){
  const box = ([level, left, right, back, front]) => ({ level, left, right, back, front })
  const { place: gymPlace, solids: equipment, ...gym } = gymPlan
  const obstacles = [...P.solids.map(box), ...equipment.map(row => box([gymPlace.floor, ...row]))]
  return {
    version: 3,
    places: expectedPlaces,
    eye, bank, edge, poolLength, upper, lower, threshold, doorway,
    plan: {
      stair, halls, jamb, sill, entryHalf, pier, spine, east, north, south, base, rise,
      gym, solids: obstacles, lounge: loungeSolids.map(row => box([0, ...row]))
    },
    course: course.map(([t, u, v, yaw, pitch]) => ({ t, u, v, yaw, pitch }))
  }
}

// Parse the single native RestSeat table so JS and Swift cannot drift apart.
function restSeats(){
  const swift = readFileSync(new URL('../mac/Sources/Rest.swift', import.meta.url), 'utf8')
  const start = swift.indexOf('static let seats')
  const table = swift.slice(start, swift.indexOf(']\n}', start))
  return [...table.matchAll(/\.init\(\s*([^)]*?)\s*\)/g)].map(m => m[1].split(',').map(s => s.trim()))
}
const num = s => {
  assert.match(s, /^[\d.+\-*/() pi]+$/i, `unexpected numeric expression in Rest.swift: ${s}`)
  return Function(`"use strict"; return (${s.replace(/\.?pi\b/gi, 'Math.PI')})`)()
}

test('the estate adds up to 20 places, 28 rest seats, 103 obstacles and 29 tour points', () => {
  // 6 outdoor spots + 12 suites, then the garden viewpoint and the gym.
  assert.equal(destinations.length, 18)
  assert.equal(L.spots.length, 6)
  assert.equal(P.suites.length, 12)
  assert.equal(expectedPlaces.length, 20)
  assert.equal(expectedPlaces[GARDEN_ID].name, '雨庭兰影')
  assert.equal(expectedPlaces[GYM_ID].name, '海景健身房')
  assert.equal(expectedPlaces[GYM_ID].floor, 1)
  // 28 RestSeat rows, none duplicated, all inside the 0..19 menu.
  const rows = restSeats()
  assert.equal(rows.length, 28)
  const ids = rows.map(r => Number(r[0]))
  assert.ok(ids.every(id => Number.isInteger(id) && id >= 0 && id < expectedPlaces.length))
  assert.equal(new Set(rows.map(r => `${num(r[1])},${num(r[2])}`)).size, 28, 'duplicate seat cushions')
  // 103 obstacles = 81 plan solids + 12 gym fixtures + 10 lounge rectangles.
  assert.equal(P.solids.length, 81)
  assert.equal(gymPlan.solids.length, 12)
  assert.equal(loungeSolids.length, 10)
  assert.equal(P.gymSolids.length, 12)
  assert.equal(P.solids.length + gymPlan.solids.length + loungeSolids.length, 103)
  // 29 tour waypoints over 82 seconds.
  assert.equal(course.length, 29)
  assert.equal(duration, 82)
  assert.equal(course[0][0], 0)
  assert.equal(course.at(-1)[0], 82)
  assert.ok(course.every((row, i) => i === 0 || row[0] > course[i - 1][0]), 'tour times strictly increase')
})

test('export-paths recomputes the route payload from the scene modules, and a generated route.json stays fresh', () => {
  const expected = expectedRoute()
  // Run the real export script in a throwaway copy: it writes its route.json
  // under the temp directory, never into the repository.
  const tmp = mkdtempSync(join(tmpdir(), 'cape-review-nav-'))
  try{
    const repoMac = fileURLToPath(new URL('../mac', import.meta.url))
    mkdirSync(join(tmp, 'mac', 'Tools'), { recursive: true })
    mkdirSync(join(tmp, 'mac', 'Resources'), { recursive: true })
    copyFileSync(fileURLToPath(new URL('../mac/Tools/export-paths.mjs', import.meta.url)), join(tmp, 'mac', 'Tools', 'export-paths.mjs'))
    symlinkSync(realpathSync(join(repoMac, 'Scene')), join(tmp, 'mac', 'Scene'))
    symlinkSync(realpathSync(join(repoMac, 'Models')), join(tmp, 'mac', 'Models'))
    const out = execFileSync(process.execPath, [join(tmp, 'mac', 'Tools', 'export-paths.mjs')], {
      env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
      encoding: 'utf8'
    })
    assert.match(out, /Route: 20 places, 103 obstacles, 29 tour points/)
    const exported = JSON.parse(readFileSync(join(tmp, 'mac', 'Resources', 'route.json'), 'utf8'))
    assert.deepEqual(exported, expected, 'export-paths payload differs from the scene modules')
    // If the build already produced route.json, it must equal the fresh export
    // (this is the same comparison as export-paths --check).
    const repoRoute = new URL('../mac/Resources/route.json', import.meta.url)
    if(existsSync(repoRoute)) assert.deepEqual(JSON.parse(readFileSync(repoRoute, 'utf8')), exported, 'mac/Resources/route.json is stale; regenerate with export-paths')
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
})

test('all 20 places are standable and place() reports their own id, including garden 18 and gym 19', () => {
  expectedPlaces.forEach((p, i) => {
    assert.ok(accessible(p.u, p.v, 1, p.floor, 1), `${i} ${p.name} is not standable`)
    assert.equal(place(p.u, p.v, p.floor), i, `${i} ${p.name} place id`)
  })
  assert.equal(place(22.62, 20.04, 1), GYM_ID)
  assert.equal(accessible(22.62, 20.04, 1, 1), true)
  assert.equal(place(10.46, -6.65, 0), GARDEN_ID)
  assert.equal(accessible(10.46, -6.65, 0), true)
  // The same viewpoint on the wrong storey keeps the old wing id, and the
  // garden clearing does not swallow the rain-court place.
  assert.equal(place(22.62, 20.04, 0), 17)
  assert.equal(accessible(22.62, 20.04, 1, 0), false)
  assert.equal(place(9.075, -6, 0), 3)
  assert.equal(place(7.42, -5.493, 0), 3)
})

test('the garden viewpoint id 18 stays stable while moving around its clearing', () => {
  const view = P.gardenView
  assert.ok(view, 'plan.js exports gardenView')
  assert.equal(P.onGardenView(view.u, view.v), true)
  assert.equal(P.onGardenView(view.u + view.r - .01, view.v), true)
  assert.equal(P.onGardenView(view.u + view.r + .01, view.v), false)
  assert.equal(P.onGardenView(view.u, view.v + view.r + .01), false)
  for(const [du, dv] of [[0, 0], [.5, 0], [-.5, 0], [0, .5], [0, -.5], [.35, .35], [-.35, -.35], [.35, -.35], [-.35, .35]]){
    const p = { u: view.u, v: view.v, floor: 0 }
    if(du || dv) move(p, du, dv)
    assert.ok(accessible(p.u, p.v, 1, 0, 1), `moved to ${p.u.toFixed(2)},${p.v.toFixed(2)}`)
    assert.equal(place(p.u, p.v, 0), GARDEN_ID, `place after move ${du},${dv} at ${p.u.toFixed(2)},${p.v.toFixed(2)}`)
  }
  // The clearing has real width: points 0.7 m around the spot still report
  // 18, while 1.3 m out has already returned to the rain-court place 3.
  for(const [du, dv] of [[.7, 0], [-.7, 0], [0, .7], [0, -.7]]){
    assert.equal(P.onGardenView(view.u + du, view.v + dv), true, `clearing at ${du},${dv}`)
    assert.equal(place(view.u + du, view.v + dv, 0), GARDEN_ID, `place 0.7 m at ${du},${dv}`)
  }
  assert.equal(place(view.u + 1.3, view.v, 0), 3)
  assert.equal(place(view.u, view.v + 1.3, 0), 3)
  // A move that crosses the edge of the clearing drops back to place 3.
  const away = { u: view.u, v: view.v, floor: 0 }
  move(away, view.r + .3, 0)
  assert.ok(!P.onGardenView(away.u, away.v))
  assert.equal(place(away.u, away.v, 0), 3)
  // No tour waypoint lies inside the clearing, so the six-stop tour keeps
  // its old place ids.
  const inside = course.filter(([, u, v]) => u > 0 && v < lower.end && P.onGardenView(u, v))
  assert.equal(inside.length, 0, 'tour waypoints must not fall inside the garden clearing')
})

test('the gym is upper-floor room 19 with a real doorway and fixture collisions', () => {
  assert.equal(typeof P.fitsGym, 'function', 'plan.js exports fitsGym')
  assert.equal(P.gymSolids.length, 12)
  const fits = P.fitsGym
  // Room envelope: 0.21 m body radius from the walls, including the reveal.
  assert.equal(fits(15.86, 20.5, south), false, 'west of gym wall')
  assert.equal(fits(15.90, 20.5, south), true)
  assert.equal(fits(23.32, 20.5, south), false, 'east of gym wall')
  assert.equal(fits(23.28, 20.5, south), true)
  assert.equal(fits(20.5, 25.83, south), false, 'past the north/garden wall')
  assert.equal(fits(20.5, 25.79, south), true)
  // Doorway: 1.5 m opening in the south wall, 0.21 m jamb clearance in the
  // 0.41 m reveal (ellipse, longitudinal radius 0.22 m at the threshold).
  assert.equal(fits(22.66, 18.66, south), true, 'centre of the gym doorway')
  assert.equal(fits(22.03, 18.66, south), false, 'near left jamb')
  assert.equal(fits(23.29, 18.66, south), false, 'near right jamb')
  assert.equal(fits(22.66, 18.62, south), true)
  assert.equal(fits(22.03, 18.62, south), false)
  assert.equal(fits(22.12, 18.66, south), true, '0.21 m clear of the left jamb')
  assert.equal(fits(22.10, 18.66, south), false, 'inside the left jamb ellipse')
  // accessible() on the upper storey delegates to the same gym envelope:
  // walls and the doorway ellipse cannot be bypassed through fitsHouse.
  assert.equal(accessible(15.86, 20.5, 1, 1, 1), false, 'accessible west of gym wall')
  assert.equal(accessible(15.90, 20.5, 1, 1, 1), true, 'accessible inside gym wall')
  assert.equal(accessible(20.5, 25.83, 1, 1, 1), false, 'accessible past gym garden wall')
  assert.equal(accessible(20.5, 25.79, 1, 1, 1), true, 'accessible inside gym garden wall')
  assert.equal(accessible(22.66, 18.66, 1, 1, 1), true, 'accessible in gym doorway')
  assert.equal(accessible(22.03, 18.66, 1, 1, 1), false, 'accessible at gym jamb')
  assert.equal(accessible(22.66, 18.7, 1, 1, 1), true, 'accessible through gym reveal')
  assert.equal(accessible(23.3, 18.7, 1, 1, 1), false, 'accessible at gym right jamb')
  assert.equal(accessible(21.8, 18.9, 1, 1, 1), false, 'accessible outside gym opening')
  assert.equal(accessible(24.5, 25.0, 1, 1, 1), false, 'accessible east of gym')
  assert.equal(accessible(22.62, 26.1, 1, 1, 1), false, 'accessible north of gym')
  assert.equal(accessible(16.5, 19.5, 1, 1, 1), false, 'accessible on gym dumbbell rack')
  assert.equal(accessible(22.0, 19.2, 1, 1, 1), true, 'accessible inside gym mat')
  assert.equal(accessible(22.62, 20.04, 1, 0, 1), false, 'gym viewpoint is not ground-floor walkable')
  // Every fixture centre is blocked on the upper storey with the walking radius.
  for(const [l, r, a, b] of gymPlan.solids){
    const cx = (l + r) / 2, cz = (a + b) / 2
    assert.equal(accessible(cx, cz, 1, 1, 1), false, `gym fixture ${l},${a}`)
  }
  // Walk through the reveal from the gallery into room 19.
  const p = { u: 22.66, v: 18.30, floor: 1 }
  assert.ok(accessible(p.u, p.v, 1, 1, 1), 'gallery outside the gym door')
  move(p, 0, 2.2, 1, 1)
  assert.ok(p.v > gymPlan.back + .2, `entered gym to v=${p.v.toFixed(2)}`)
  assert.equal(p.floor, 1)
  assert.equal(place(p.u, p.v, p.floor), GYM_ID)
  assert.ok(accessible(p.u, p.v, 1, 1, 1))
  // Pressing straight at the left jamb from the gallery is stopped outside.
  for(const x of [22.03, 22.10]){
    const q = { u: x, v: 18.30, floor: 1 }
    move(q, 0, 2.2, 1, 1)
    assert.ok(q.v < gymPlan.back, `off-axis camera at x=${x} crossed the jamb to v=${q.v.toFixed(2)}`)
  }
  // Body radius stops at the west wall of the gym once inside.
  const w = { u: 17.2, v: 20.9, floor: 1 }
  move(w, -3, 0, 1, 1)
  assert.ok(w.u >= gymPlan.left + .21 - 1e-6, `gym west wall crossed to u=${w.u}`)
  assert.ok(accessible(w.u, w.v, 1, 1, 1))
  // The gym window-bench seat: aisle walkable, cushion inside the footprint.
  assert.equal(accessible(17.99, 24.84, 1, 1, 1), true, 'gym window-bench aisle')
  assert.equal(accessible(17.99, 25.56, 1, 1, 1), false, 'gym window-bench cushion')
})

test('every Rest seat sits in the place its aisle and cushion report, with its aisle walkable', () => {
  const rows = restSeats()
  const floorOf = p => [8, 13, 14, 15, 16, 19].includes(p) ? 1 : 0
  for(const [id, a, b, h, y, e, f] of rows){
    const seat = { place: Number(id), cushion: [num(a), num(b)], height: num(h), yaw: num(y), aisle: [num(e), num(f)] }
    assert.ok(Number.isFinite(seat.height) && seat.height > .3 && seat.height < .8, `seat height ${seat.height}`)
    assert.ok(Number.isFinite(seat.yaw), `seat yaw ${y}`)
    const floor = floorOf(seat.place)
    assert.equal(place(seat.cushion[0], seat.cushion[1], floor), seat.place, `cushion place for seat ${seat.place} at ${seat.cushion}`)
    assert.equal(place(seat.aisle[0], seat.aisle[1], floor), seat.place, `aisle place for seat ${seat.place} at ${seat.aisle}`)
    assert.equal(accessible(seat.aisle[0], seat.aisle[1], 1, floor, 1), true, `seat ${seat.place} aisle must be walkable at ${seat.aisle}`)
    // The camera may not stand in the cushion itself.
    assert.equal(accessible(seat.cushion[0], seat.cushion[1], 1, floor, 1), false, `seat ${seat.place} cushion must be blocked at ${seat.cushion}`)
  }
})
