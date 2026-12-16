import test from 'node:test'
import assert from 'node:assert/strict'
import * as T from 'three'
import * as L from '../mac/Scene/layout.js'
import * as P from '../mac/Scene/plan.js'
import { gymPlan } from '../mac/Models/GymPlan.js'
import { Joinery, kind } from '../mac/Scene/interiorModel.js'
import { furnishWing } from '../mac/Scene/wing.js'
import { createLounge, loungeWalkable, solids as loungeSolids } from '../mac/Scene/lounge.js'
import { furnishCourt } from '../mac/Scene/salon.js'

const { accessible, move, place, spots, destinations, threshold, doorway, eye, ground, upper, lower, sill, jamb, entryHalf, pier, spine, east, north, south, stair, halls, centerOf, suites } = {...L, ...P}
const fit = P.fitsFurniture
const walk = (u, v, du, dv, door = 1, entry = 1, floor = 0) => {
  const p = { u, v, floor }
  assert.ok(accessible(u, v, door, floor, entry), `start ${u},${v} floor ${floor} must be walkable`)
  move(p, du, dv, door, entry)
  assert.ok(accessible(p.u, p.v, door, p.floor, entry), `move landed unreachable at ${p.u},${p.v} floor ${p.floor}`)
  return p
}

test('outer walls, partitions, stair rails and the door reveals reject the camera and movement', () => {
  // Exterior shell: one probe just outside each face, both storeys.
  for(const [x, z, floor, what] of [
    [17.5, north + .224 - .05, 0, 'north wall, ground'],
    [17.5, north + .224 - .05, 1, 'north wall, upper'],
    [17.5, south - .22 + .02, 0, 'south wall, ground'],
    [17.5, south - .22 + .02, 1, 'south wall / gym reveal, upper'],
    [east - .21 + .02, -5, 0, 'east wall, ground'],
    [east - .21 + .02, -5, 1, 'east wall, upper'],
    [.767 - .02, -13, 0, 'west wall, ground'],
    [6.526 - .02, -13, 1, 'west wall, upper']
  ]) assert.equal(accessible(x, z, 1, floor, 1), false, what)

  // Partitions: the pier wall, the tea-room wall (closed except its arch)
  // and the wing spine wall (doorways only near each bay centre).
  for(const floor of [0, 1]){
    assert.equal(accessible(pier, -13.5, 1, floor, 1), false, `pier wall floor ${floor}`)
    assert.equal(accessible(pier, -18.5, 1, floor, 1), false, `pier wall north floor ${floor}`)
  }
  assert.equal(accessible(6.215, -13.5, 1, 0, 1), false, 'tea partition')
  assert.equal(accessible(6.215, -18.5, 1, 0, 1), false, 'tea partition north')
  assert.equal(accessible(6.215, -15.85, 1, 0, 1), true, 'tea arch opening')
  for(const floor of [0, 1])for(let bay = 0; bay < 4; bay++){
    const c = centerOf(bay)
    assert.equal(accessible(spine - .2, c + .8, 1, floor, 1), false, `spine wall room side f${floor} b${bay}`)
    assert.equal(accessible(spine + .2, c + .8, 1, floor, 1), false, `spine wall gallery side f${floor} b${bay}`)
    assert.equal(accessible(spine - .2, c, 1, floor, 1), true, `spine doorway room side f${floor} b${bay}`)
    assert.equal(accessible(spine + .2, c, 1, floor, 1), true, `spine doorway gallery side f${floor} b${bay}`)
  }
  for(const floor of [0, 1])for(const h of halls.slice(1, 4)){
    assert.equal(accessible(18.5, h, 1, floor, 1), false, `bay wall at z=${h} floor ${floor}`)
    assert.equal(accessible(22.6, h, 1, floor, 1), true, `gallery passes z=${h} floor ${floor}`)
  }

  // Stair rails, the upper landing guard and the lower void guard.
  for(const floor of [0, 1]){
    assert.equal(accessible(stair.left + .23, -15.5, 1, floor, 1), false, `left rail inside f${floor}`)
    assert.equal(accessible(stair.right - .23, -15.5, 1, floor, 1), false, `right rail inside f${floor}`)
    assert.equal(accessible(stair.left + .28, -15.5, 1, floor, 1), true, `left of flight f${floor}`)
    assert.equal(accessible(stair.right - .28, -15.5, 1, floor, 1), true, `right of flight f${floor}`)
  }
  assert.equal(accessible(19.7, stair.top - .1, 1, 0, 1), false, 'void guard at the stair foot')
  assert.equal(accessible(19.7, stair.bottom + .1, 1, 1, 1), false, 'landing guard at the stair head')
  assert.equal(accessible(19.7, stair.top + .05, 1, 0, 1), true, 'top tread, upper storey')
  assert.equal(accessible(19.7, stair.bottom + .3, 1, 1, 1), true, 'upper landing clear of guard')

  // Sliding-door threshold band: closed leaf blocks the full 2.5 m band,
  // open leaf admits only the 1.25 m half-width either side of the centre.
  assert.equal(accessible(doorway, threshold, 0, 0, 1), false, 'closed door')
  assert.equal(accessible(doorway, threshold - .2, 0, 0, 1), false, 'closed door band')
  assert.equal(accessible(doorway, threshold - .2, 1, 0, 1), true, 'open door band')
  assert.equal(accessible(doorway + 1.0, threshold, 1, 0, 1), true, 'open door edge inside')
  assert.equal(accessible(doorway + 1.06, threshold, 1, 0, 1), false, 'open door band outside')
  assert.equal(accessible(doorway + 1.1, threshold, 0, 0, 1), false, 'closed door off-centre')
  assert.equal(accessible(3, threshold, 1, 0, 1), false, 'terrace front outside the door band')

  // Rain-court glazing: a 0.87 m no-entry strip in front of the glass, open
  // only at the doorway corridor; the entry leaf narrows the corridor.
  for(const [u, v] of [[1, -10.7], [4, -10.7], [8, -10.7], [jamb + .9, -10.7], [jamb + 2, -10.7], [1, -11.1], [jamb + .9, -11.1]])
    assert.equal(accessible(u, v, 1, 0, 1), false, `glass strip ${u},${v}`)
  for(const [u, v] of [[jamb, -10.7], [jamb + .7, -10.7], [jamb - .7, -10.7], [jamb, -11.1], [jamb + .7, -11.1], [3, -10.2]])
    assert.equal(accessible(u, v, 1, 0, 1), true, `glass doorway corridor ${u},${v}`)
  assert.equal(accessible(jamb + .8, -11.15, 1, 0, 1), true, 'entry opening, leaf open')
  assert.equal(accessible(jamb + .8, -11.15, 1, 0, .5), false, 'entry opening, leaf half closed')
  assert.equal(accessible(jamb + .3, -11.15, 1, 0, .6), true, 'entry leaf width 0.6')
  assert.equal(accessible(jamb + .3, -11.15, 1, 0, .5), false, 'entry leaf width 0.5')
  assert.equal(accessible(jamb + .82, -11.15, 1, 0, 2), false, 'entry fixed jamb limit')

  // Pool, steps, upper flight and terrace limits.
  for(const [u, v, want, what] of [
    [.3, 8.85, false, 'pool shelf below .4'], [.5, 8.85, true, 'pool shelf above .4'],
    [13, 8.85, false, 'pool shelf past 12.9'], [12.8, 8.85, true, 'pool shelf inside 12.9'],
    [2.1, 10, false, 'upper steps left of 2.12'], [2.2, 10, true, 'upper steps inside'],
    [8.4, 10, true, 'upper steps right inside'], [8.6, 10, false, 'upper steps right of 8.5'],
    [11.79, 14, true, 'terrace east clear'], [11.80, 14, false, 'terrace east bound'],
    [11.81, 14, false, 'terrace east pier'], [.77, 14, true, 'terrace west clear'], [.76, 14, false, 'terrace west bound'],
    [15.0, -8, false, 'east of the wing']
  ]) assert.equal(accessible(u, v, 1, 0, 1), want, what)

  // Movement must stop at each boundary instead of crossing it.
  let p = walk(23.2, 6, 5, 0)
  assert.ok(p.u <= east - .21, `east wall crossed to ${p.u}`)
  p = walk(17.4, -19.5, 0, -5)
  assert.ok(p.v >= north + .224, `north wall crossed to ${p.v}`)
  p = walk(.7, -8, -5, 0)
  assert.ok(p.u >= .57, `west wall crossed to ${p.u}`)
  p = walk(15.0, -13.5, 3, 0)
  assert.ok(p.u <= pier - .31, `pier partition crossed to ${p.u}`)
  p = walk(5.5, -13.5, 5, 0)
  assert.ok(p.u <= 6.215 - .365, `tea partition crossed from the west to ${p.u}`)
  p = walk(7.5, -17, -5, 0)
  assert.ok(p.u >= 6.215 + .365, `tea partition crossed from the east to ${p.u}`)
  for(const floor of [0, 1])for(let bay = 0; bay < 4; bay++){
    const c = centerOf(bay)
    p = walk(22.4, c + .9, -3, 0, 1, 1, floor)
    assert.ok(p.u >= spine + .278, `spine wall crossed f${floor} b${bay} to ${p.u}`)
    p = walk(22.4, c, -3, 0, 1, 1, floor)
    assert.ok(p.u < spine - .26, `gallery doorway blocked f${floor} b${bay} at ${p.u}`)
    assert.equal(place(p.u, p.v, floor), 9 + 4 * floor + bay, `room id after entering f${floor} b${bay}`)
  }
  p = walk(19.0, -15.5, -5, 0)
  assert.ok(p.u >= stair.left + .253, `left stair rail crossed to ${p.u}`)
  p = walk(18.2, -15.5, 5, 0)
  assert.ok(p.u <= stair.left - .253, `left stair rail crossed from the hall to ${p.u}`)
  p = walk(20.4, -15.5, 5, 0)
  assert.ok(p.u <= stair.right - .253, `right stair rail crossed to ${p.u}`)
  p = walk(21.8, -15.5, -5, 0)
  assert.ok(p.u >= stair.right + .253, `right stair rail crossed from the gallery to ${p.u}`)
  p = walk(9.2, 17.5, 0, 5)
  assert.ok(p.v < threshold - .25 + .001, `threshold band crossed off-centre to ${p.v}`)
  p = walk(doorway, 17.5, 0, 5)
  assert.ok(p.v > threshold + .2, `open sliding door did not admit the camera (${p.v})`)
  assert.equal(place(p.u, p.v, 0), 5)
})

test('the 0.2 m walking radius is a rounded rectangle around every solid on both storeys', () => {
  const fixtures = [...P.solids, ...P.gymSolids]
  assert.equal(P.solids.length, 81)
  assert.equal(P.gymSolids.length, 12)
  const dist = (s, x, z) => Math.hypot(Math.max(s[1] - x, x - s[2], 0), Math.max(s[3] - z, z - s[4], 0))
  const blockedBySolids = (x, z, floor, r = .2) => fixtures.some(s => s[0] === floor && dist(s, x, z) < r)
  let checked = 0, corners = 0
  for(const s of fixtures){
    const [floor, l, r, a, b] = s
    const cx = (l + r) / 2, cz = (a + b) / 2
    const probes = [[cx, cz], [l, cz], [r, cz], [cx, a], [cx, b]]
    for(const [x, z] of [[l - .1, cz], [r + .1, cz], [cx, a - .1], [cx, b + .1],
      [l - .3, cz], [r + .3, cz], [cx, a - .3], [cx, b + .3]]){
      probes.push([x, z])
      if(!blockedBySolids(x, z, floor, .25)){ // only assert the free side when no neighbour blocks it too
        assert.equal(fit(x, z, floor), true, `solid ${s} should clear ${x.toFixed(3)},${z.toFixed(3)}`)
      }
    }
    for(const [dx, dz] of [[-.13, -.13], [.13, -.13], [.13, .13], [-.13, .13], [-.16, -.16], [.16, -.16], [.16, .16], [-.16, .16]]){
      const x = (dx < 0 ? l : r) + dx, z = (dz < 0 ? a : b) + dz
      probes.push([x, z])
      corners++
      // Rounded corner: 0.18 m diagonal is still inside the 0.2 m disc.
      if(Math.hypot(dx, dz) < .2 - 1e-9) assert.equal(blockedBySolids(x, z, floor, .2), true, `corner probe ${x},${z} must be blocked`)
    }
    for(const [x, z] of probes){
      const expected = !blockedBySolids(x, z, floor, .2)
      assert.equal(fit(x, z, floor), expected, `fitsFurniture ${x.toFixed(3)},${z.toFixed(3)} floor ${floor} around ${JSON.stringify(s)}`)
      checked++
    }
    assert.equal(accessible(cx, cz, 1, floor, 1), false, `accessible at solid centre ${cx},${cz} floor ${floor}`)
  }
  assert.ok(checked > 1500 && corners > 600, `matrix too small: ${checked}/${corners}`)
  // Radius parameter and rounded corners, on the reception sofa.
  const sofa = P.solids.find(s => s[0] === 0 && s[1] === 10.46)
  assert.ok(sofa, 'reception sofa footprint')
  const [, l, r, a, b] = sofa
  assert.equal(fit(r + .15, (a + b) / 2, 0, .2), false, '0.15 m from the edge is inside 0.2 m')
  assert.equal(fit(r + .15, (a + b) / 2, 0, .1), true, '0.15 m from the edge is outside 0.1 m')
  assert.equal(fit(r + .13, b + .13, 0), false, 'diagonal 0.18 m corner blocked')
  assert.equal(fit(r + .16, b + .16, 0), true, 'diagonal 0.23 m corner clear: radius is circular, not square')
  // The gym fixtures are floor 1 only.
  for(const s of P.gymSolids){
    const cx = (s[1] + s[2]) / 2, cz = (s[3] + s[4]) / 2
    assert.equal(fit(cx, cz, 1), false, `gym fixture ${s} floor 1`)
    assert.equal(accessible(cx, cz, 1, 1, 1), false, `gym fixture accessible ${s}`)
  }
})

test('each storey is one connected walkable region and every place, suite and seat is reachable', () => {
  // 10 cm grid over the whole estate; flood through accessible() on each floor.
  const xs = [], zs = []
  for(let x = 23.3; x >= .5 - 1e-9; x -= .1) xs.push(+x.toFixed(1))
  for(let z = 26.1; z >= -20.1 - 1e-9; z -= .1) zs.push(+z.toFixed(1))
  const idx = (ix, iz) => iz * xs.length + ix
  const components = floor => {
    const open = new Uint8Array(xs.length * zs.length)
    for(let iz = 0; iz < zs.length; iz++)for(let ix = 0; ix < xs.length; ix++)
      if(accessible(xs[ix], zs[iz], 1, floor, 1)) open[idx(ix, iz)] = 1
    const seen = new Uint8Array(open.length)
    const comps = []
    for(let k = 0; k < open.length; k++){
      if(!open[k] || seen[k]) continue
      const stack = [k], cells = []
      seen[k] = 1
      while(stack.length){
        const q = stack.pop()
        cells.push(q)
        const ix = q % xs.length, iz = (q - ix) / xs.length
        for(const [dx, dz] of [[1, 0], [-1, 0], [0, 1], [0, -1]]){
          const nx = ix + dx, nz = iz + dz
          if(nx < 0 || nx >= xs.length || nz < 0 || nz >= zs.length) continue
          const nk = idx(nx, nz)
          if(open[nk] && !seen[nk]){ seen[nk] = 1; stack.push(nk) }
        }
      }
      comps.push(cells)
    }
    comps.sort((a, b) => b.length - a.length)
    return { open, comps }
  }
  const f0 = components(0), f1 = components(1)
  assert.ok(f0.comps[0].length > 25000, `ground floor only ${f0.comps[0].length} cells`)
  assert.ok(f1.comps[0].length > 15000, `upper floor only ${f1.comps[0].length} cells`)
  assert.equal(f0.comps.length, 1, `ground floor has ${f0.comps.length} walkable components`)
  assert.equal(f1.comps.length, 1, `upper floor has ${f1.comps.length} walkable components`)
  // Every place is standable and adjacent to the main flood instead of an
  // isolated pocket (the bath wardrobe and guest bedside table used to be).
  const places = [...destinations, { name: '雨庭兰影', u: 10.46, v: -6.65, floor: 0 }, { ...gymPlan.place }].map(p => ({ floor: 0, ...p }))
  assert.equal(places.length, 20)
  for(const p of places){
    assert.ok(accessible(p.u, p.v, 1, p.floor, 1), `${p.name} is not walkable`)
    const f = p.floor ? f1 : f0
    const main = new Set(f.comps[0])
    const ix = Math.round((23.3 - p.u) / .1), iz = Math.round((26.1 - p.v) / .1)
    let hit = false
    for(let dx = -1; dx <= 1 && !hit; dx++)for(let dz = -1; dz <= 1 && !hit; dz++){
      const nx = ix + dx, nz = iz + dz
      if(nx < 0 || nx >= xs.length || nz < 0 || nz >= zs.length) continue
      const k = idx(nx, nz)
      if(f.open[k] && main.has(k)) hit = true
    }
    assert.ok(hit, `${p.name} at ${p.u},${p.v} is cut off from the main walkable region`)
  }
  // Both storeys connect only through the stair flight: walk up and back.
  const up = { u: 19.7, v: -12.9, floor: 0 }
  move(up, 0, -6)
  assert.equal(up.floor, 1, 'stair did not reach the upper storey')
  assert.ok(up.v <= stair.top + .01 && accessible(up.u, up.v, 1, 1, 1))
  move(up, 0, 6)
  assert.equal(up.floor, 0, 'stair did not return to the ground storey')
  assert.ok(Math.abs(up.v + 12.9) < .001, `stair descent ended at ${up.v}`)
  // The two old dead pockets are now solid.
  assert.equal(accessible(21.2, 18.0, 1, 0, 1), false, 'bath dead pocket')
  assert.equal(accessible(15.91, 3.94, 1, 1, 1), false, 'guest dead pocket')
})

test('the lounge collision model matches accessible() and no furniture can be pushed into', () => {
  // In the lounge region (past the sliding-door band, inside the glass) the
  // public navigation test must be exactly the lounge collision predicate.
  let cells = 0, blocked = 0
  for(let x = .7; x <= 11.9; x += .1)for(let z = threshold + .3; z <= 25.4; z += .1){
    const a = accessible(x, z, 1, 0, 1), w = loungeWalkable(x, z)
    assert.equal(a, w, `accessible/loungeWalkable disagree at ${x.toFixed(2)},${z.toFixed(2)}`)
    cells++
    if(!a) blocked++
  }
  assert.ok(cells > 6000 && blocked > 1000, `lounge grid ${cells}/${blocked}`)
  for(const [l, r, a, b] of loungeSolids){
    for(const [x, z] of [[(l + r) / 2, (a + b) / 2], [l, a], [r, b], [l, b], [r, a]]){
      assert.equal(loungeWalkable(x, z), false, `solid corner ${x},${z}`)
      assert.equal(accessible(x, z, 1, 0, 1), false, `accessible solid corner ${x},${z}`)
    }
  }
  // Dining table clearance is a rounded rectangle (0.2 m radius) and the
  // corner pot is a 0.425 m disc: both sides of each boundary are tested.
  assert.equal(loungeWalkable(9.75, 20.7), false, 'table front band')
  assert.equal(loungeWalkable(9.75, 20.55), true, 'table front clear')
  assert.equal(loungeWalkable(8.22, 20.68), false, 'table rounded corner inside')
  assert.equal(loungeWalkable(8.19, 20.65), true, 'table rounded corner outside')
  const pot = [11.805, 20.301]
  for(const [dx, dz, want] of [[-.40, 0, false], [-.46, 0, true], [0, -.40, false], [0, -.46, true], [.40, 0, false], [0, .40, false]]){ // +u is wall/pot side; only check inside/outside disc
    const x = pot[0] + dx, z = pot[1] + dz
    const r = Math.hypot(dx, dz)
    if(r < .425) assert.equal(loungeWalkable(x, z), false, `pot inside r=${r}`)
    else if(x > 11.135 && z < 20.81) assert.equal(loungeWalkable(x, z), true, `pot outside r=${r} at ${x.toFixed(3)},${z}`)
    else assert.equal(loungeWalkable(x, z), false, `pot outside blocked by furniture at ${x.toFixed(3)},${z}`)
  }
  // Pushing toward a solid from a walkable spot right beside it never ends
  // inside any furniture rectangle.
  const inSolid = (x, z) => loungeSolids.some(([l, r, a, b]) => x >= l && x <= r && z >= a && z <= b)
  const grid = []
  for(let x = .7; x <= 11.9; x += .1)for(let z = threshold + .3; z <= 25.4; z += .1)
    if(accessible(x, z, 1, 0, 1)) grid.push([x, z])
  let pushes = 0
  for(const [l, r, a, b] of loungeSolids){
    const cx = (l + r) / 2, cz = (a + b) / 2
    let best = null, bestD = Infinity
    for(const [x, z] of grid){
      const d = Math.hypot(Math.max(l - x, x - r, 0), Math.max(a - z, z - b, 0))
      if(d > .01 && d < bestD){ bestD = d; best = [x, z] }
    }
    if(!best) continue
    const p = { u: best[0], v: best[1], floor: 0 }
    move(p, cx - best[0], cz - best[1])
    assert.ok(accessible(p.u, p.v, 1, 0, 1), `pushed out of walkable at ${p.u},${p.v}`)
    assert.equal(inSolid(p.u, p.v), false, `camera entered solid ${l},${r},${a},${b} at ${p.u},${p.v}`)
    pushes++
  }
  assert.ok(pushes >= 10, `only ${pushes} pushes exercised`)
  // Movement onto the door axis and back through the threshold is integrated.
  const q = { u: doorway, v: threshold - 1, floor: 0 }
  move(q, 0, 2)
  assert.ok(q.v > threshold + .2 && accessible(q.u, q.v, 1, 0, 1))
  assert.equal(place(q.u, q.v, 0), 5)
})

test('lounge plants stay inside their non-walkable planters and behind the walls', () => {
  const room = createLounge(new T.Group())
  const { position: pos, detail } = room.geometry.attributes
  let leaves = 0, left = 0, right = 0
  for(let i = 0; i < pos.count; i++){
    if(detail.getX(i) !== kind.leaf) continue
    const x = pos.getX(i), y = pos.getY(i), z = pos.getZ(i)
    leaves++
    // All leaf vertices project to a non-walkable point, at every height:
    // the two plants are trimmed into their own footprint/circle.
    assert.equal(loungeWalkable(x, z), false, `leaf vertex projects into the walkable lounge at ${x.toFixed(2)},${y.toFixed(2)},${z.toFixed(2)}`)
    // Interior faces: west stone at x=.355, east wall at x=12.323, back wall
    // at z=25.805 and the front at z=18.6.
    assert.ok(x >= .355 - .01 && x <= 12.323 + .01, `leaf outside side walls at x=${x.toFixed(3)}`)
    assert.ok(z >= 18.6 - .01 && z <= 25.805 + .01, `leaf outside front/back walls at z=${z.toFixed(3)}`)
    if(Math.hypot(x - 1.02, z - 24.714) < .95) left++
    if(Math.hypot(x - 11.805, z - 20.301) < .6) right++
  }
  assert.ok(leaves > 1000, `only ${leaves} lounge leaves found`)
  assert.ok(left > 100 && right > 100, `plant clusters not both exercised: left=${left} right=${right}`)
})

test('indoor court palms stay behind their collision footprints and inside the rooms', () => {
  const group = new T.Group()
  furnishCourt(group)
  const rooms = {
    'Tea room': { floor: 0, left: .53, right: 6.04, front: -11.36 },
    'Court lounge': { floor: 0, left: 6.39, right: 15.53, front: -11.36 },
    'Sea suite': { floor: 1, left: 6.28, right: 15.53, front: -11.46 }
  }
  let total = 0
  for(const mesh of group.children){
    const spec = rooms[mesh.name]
    assert.ok(spec, `unexpected court mesh ${mesh.name}`)
    const { position: pos, detail } = mesh.geometry.attributes
    let n = 0
    for(let i = 0; i < pos.count; i++){
      if(detail.getX(i) !== kind.leaf) continue
      const x = pos.getX(i), y = pos.getY(i), z = pos.getZ(i)
      n++
      assert.ok(x >= spec.left && x <= spec.right, `${mesh.name} leaf crosses a side wall at ${x.toFixed(3)},${y.toFixed(2)},${z.toFixed(3)}`)
      assert.ok(z >= -20.1 && z <= spec.front - .02, `${mesh.name} leaf reaches the glass/curtain at ${z.toFixed(3)}`)
      assert.equal(P.fitsHouse(x, z, spec.floor, 1), false, `${mesh.name} leaf projects into walkable space at ${x.toFixed(3)},${z.toFixed(3)}`)
    }
    assert.ok(n > 500, `${mesh.name} only ${n} leaves`)
    total += n
  }
  assert.ok(total > 2500, `only ${total} court leaves`)
})

test('the terrace keeps its piers, low coping walls and door band clear of the camera', () => {
  // Built stone: tall piers at u .18-.56 and 12.0-12.56 (v 17.96-18.65), low
  // coping at u .02-.35 and 12.05-12.92 (v 13.5-18.6). (architecture.js)
  const stone = [[12.0, 12.56, 17.96, 18.65], [.18, .56, 17.96, 18.65], [12.05, 12.92, 13.5, 18.6], [.02, .35, 13.5, 18.6]]
  const dist = (r, x, z) => Math.hypot(Math.max(r[0] - x, x - r[1], 0), Math.max(r[2] - z, z - r[3], 0))
  for(let x = .5; x <= 12.5; x += .05)for(let z = upper.end; z <= 18.7; z += .05){
    if(stone.some(r => dist(r, x, z) < .2 - 1e-9))
      assert.equal(accessible(x, z, 1, 0, 1), false, `terrace camera within 0.2 m of stone at ${x.toFixed(2)},${z.toFixed(2)}`)
  }
  for(const [x, z, want, what] of [
    [spots[0].u, spots[0].v, true, 'terrace viewpoint'],
    [11.79, 14, true, 'east edge clear of the coping'],
    [11.80, 14, false, 'east coping boundary'],
    [11.81, 14, false, 'east coping inside'],
    [.77, 14, true, 'west edge clear of the low wall'],
    [.76, 14, false, 'west low wall boundary'],
    [.70, 18.3, false, 'west pier'],
    [.77, 18.3, true, 'west pier clear'],
    [11.79, 18.30, true, 'east pier corner clear'],
    [11.80, 18.30, false, 'east pier corner boundary'],
    [11.99, 18.30, false, 'east pier face'],
    [11.5, 16, true, 'deck centre']
  ]) assert.equal(accessible(x, z, 1, 0, 1), want, what)
  // The terrace viewpoint can still walk to the east edge, and pushing into
  // the north-east corner stops clear of the pier and the closed door band.
  const p = { ...spots[0] }
  move(p, 11.7 - p.u, 14 - p.v)
  assert.ok(Math.hypot(p.u - 11.7, p.v - 14) < .002, `terrace walk to east edge ended at ${p.u.toFixed(3)},${p.v.toFixed(3)}`)
  const corner = { u: 11.5, v: 17.5, floor: 0 }
  move(corner, 3, 3)
  assert.ok(corner.u <= 11.80 + 1e-9, `corner push crossed east bound to u=${corner.u}`)
  assert.ok(corner.v <= threshold - .25 + .005, `corner push crossed the door band to v=${corner.v}`)
  assert.ok(accessible(corner.u, corner.v, 1, 0, 1))
  assert.ok(stone.every(r => dist(r, corner.u, corner.v) >= .2 - 1e-6), `corner ended ${dist(stone[0], corner.u, corner.v)} m from the pier`)
})

test('rain-court planters keep the walking radius out of the stone beds and copings', () => {
  // Apron between lower.end and the planters: left block ends at u=4.262 for
  // v<-2.22; right block starts at u=6.828 for v<-2.666.
  for(let x = .2; x <= 15.5; x += .05)for(let z = lower.end; z <= -2.05; z += .05){
    if((x < 4.262 && z < -2.22) || (x > 6.828 && z < -2.666))
      assert.equal(accessible(x, z, 1, 0, 1), false, `camera within the planter clearance at ${x.toFixed(2)},${z.toFixed(2)}`)
  }
  for(const [x, z, want, what] of [
    [3.95, -2.70, false, 'left planter gap'],
    [4.03, -2.60, false, 'left coping overhang'],
    [4.24, -2.60, false, 'left coping + radius'],
    [4.27, -2.60, true, 'east of left planter'],
    [2, -2.25, false, 'left planter front clearance'],
    [2, -2.20, true, 'apron north of left planter'],
    [8.0, -2.919, false, 'right coping face'],
    [8.0, -2.70, false, 'right coping + radius'],
    [8.0, -2.65, true, 'north of right planter'],
    [6.85, -2.70, false, 'right planter west corner'],
    [6.80, -2.70, true, 'stair approach between planters'],
    [5.5, -2.70, true, 'between the planters'],
    [4.27, -2.70, true, 'gap east of the left planter']
  ]) assert.equal(accessible(x, z, 1, 0, 1), want, what)
  // Walking down into the beds is stopped at the clearance line.
  let p = walk(4.0, -1.8, 0, -3)
  assert.ok(p.v > -2.22, `walked into left planter to v=${p.v}`)
  p = walk(8.0, -1.8, 0, -3)
  assert.ok(p.v > -2.666, `walked into right planter to v=${p.v}`)
  p = walk(5.5, -1.8, 0, -3)
  assert.ok(p.v < lower.end, `stair approach from the apron blocked at v=${p.v}`)
})

test('guest room and studio geometry matches their collision footprints', () => {
  for(const i of [6, 7]){
    const m = new Joinery({ occlusion: false }), lights = []
    furnishWing(i, m, lights)
    const geo = m.build()
    const { position: pos, detail } = geo.attributes
    const bay = i % 4, floor = i >> 2, center = centerOf(bay)
    const zones = P.footprints[i]
    const name = suites[3 + i].name
    assert.ok(pos.count > 10000, `${name} geometry ${pos.count}`)
    for(const attr of Object.values(geo.attributes)) assert.equal(attr.count, pos.count, `${name} ${attr.name} length`)
    assert.ok(geo.index.array.every(v => v < pos.count), `${name} index range`)
    assert.ok(geo.index.count % 3 === 0)
    const halfZ = (halls[bay + 1] - halls[bay]) / 2
    for(let v = 0; v < pos.count; v++){
      const x = pos.getX(v), y = pos.getY(v), z = pos.getZ(v)
      assert.ok(Number.isFinite(x) && Number.isFinite(y) && Number.isFinite(z))
      assert.ok(x >= pier - 1e-6 && x <= spine - .085 + 1e-6, `${name} mesh exceeds x bounds at ${x}`)
      assert.ok(y >= -.01 && y <= 3.0, `${name} mesh exceeds y bounds at ${y}`)
      assert.ok(Math.abs(z) <= halfZ + .04, `${name} mesh exceeds bay depth at z=${z}`)
    }
    // Lights are local to the bay and inside the room shell.
    assert.ok(lights.length >= 4 && lights.length <= 16, `${name} lights ${lights.length}`)
    for(const [x, y, z, power] of lights){
      assert.ok(x > pier && x < spine - .085 && Math.abs(z) < halfZ && y > 0 && y < 2.96 && power > 0, `${name} light ${[x, y, z]}`)
    }
    // Forward: every body-height vertex in the walkable band is within 13 cm
    // of its room footprint (guest's headboard wall is bridged by the bed and
    // bedside tables; atelier edges at the trim stay under 5 cm).
    const n = halls[bay] - center + .304, s = halls[bay + 1] - center - .304
    const covered = new Set()
    let uncovered = 0, maxD = 0
    for(let v = 0; v < pos.count; v++){
      const x = pos.getX(v), y = pos.getY(v), z = pos.getZ(v)
      if(y < .04 || y > 2.17 || x <= pier + .224 || x >= spine + .279 || z < n || z > s) continue
      let d = Infinity, k = -1
      zones.forEach(([l, r, a, b], index) => {
        const dd = Math.hypot(Math.max(0, l - x, x - r), Math.max(0, a - z, z - b))
        if(dd < d){ d = dd; k = index }
      })
      maxD = Math.max(maxD, d)
      if(d > .13) uncovered++
      else covered.add(k)
    }
    assert.equal(uncovered, 0, `${name} has ${uncovered} furniture vertices outside footprints (max ${maxD.toFixed(3)} m)`)
    assert.ok(maxD <= .13, `${name} footprint overshoot ${maxD.toFixed(3)} m`)
    assert.equal(covered.size, zones.length, `${name} only ${covered.size}/${zones.length} footprints have furniture`)
    // Reverse: every footprint contains modelled furniture.
    for(let k = 0; k < zones.length; k++){
      const [l, r, a, b] = zones[k]
      let hits = 0
      for(let v = 0; v < pos.count; v++){
        const x = pos.getX(v), y = pos.getY(v), z = pos.getZ(v)
        if(y < .04 || y > 2.17 || x < l - .03 || x > r + .03 || z < a - .03 || z > b + .03) continue
        hits++
      }
      assert.ok(hits > 0, `${name} footprint ${k} ${JSON.stringify(zones[k])} has no modelled geometry`)
    }
  }
})
