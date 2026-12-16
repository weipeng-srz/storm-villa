import test from 'node:test'
import assert from 'node:assert/strict'
import * as L from '../mac/Scene/layout.js'
import * as P from '../mac/Scene/plan.js'
import { gymPlan } from '../mac/Models/GymPlan.js'
import { loungeSpot } from '../mac/Scene/lounge.js'

const { ground, eye, place, destinations, threshold, doorway } = L
const { sill, jamb, pier } = P
const { roomAt, visibleRooms, houseRooms, houseOpenings, houseDoors, housePlan, batchRoom, batchRoomId, roomIndex, openingOpen } = P
const ROOM_IDS = ['outdoor', 'tea', 'living', 'master', 'gallery', 'kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio', 'gym', 'lounge']

const cam = (p, extra = {}) => ({
  u: p.u, v: p.v, floor: p.floor ?? 0, y: ground(p.u, p.v, p.floor ?? 0) + eye,
  yaw: p.yaw ?? 0, pitch: p.pitch ?? 0, ...extra
})

test('the room map, openings and batches agree with the built plan', () => {
  assert.deepEqual(houseRooms.map(r => r.id), ROOM_IDS)
  const byId = Object.fromEntries(houseRooms.map(r => [r.id, r]))
  // Each room keeps its own place id, floor, human name and world cells.
  const names = {
    tea: P.suites[1].name, living: P.suites[0].name, master: P.suites[2].name, gallery: P.suites[11].name,
    kitchen: P.suites[3].name, dining: P.suites[4].name, library: P.suites[5].name, bath: P.suites[6].name,
    dressing: P.suites[7].name, cinema: P.suites[8].name, guest: P.suites[9].name, studio: P.suites[10].name,
    gym: gymPlan.place.name, lounge: loungeSpot.name
  }
  for(const [id, name] of Object.entries(names)){
    assert.equal(byId[id].name, name, `${id} name`)
    assert.ok(Array.isArray(byId[id].cells) && byId[id].cells.length > 0, `${id} cells`)
  }
  assert.equal(byId.outdoor.place, null)
  assert.equal(byId.gallery.place, 17)
  assert.equal(byId.lounge.place, 5)
  assert.equal(byId.gym.place, 19)
  for(const room of houseRooms){
    for(const cell of room.cells){
      assert.equal(cell.length, 6, `${room.id} cell shape`)
      assert.ok(cell.every(Number.isFinite), `${room.id} cell finite`)
      const [u0, y0, v0, u1, y1, v1] = cell
      assert.ok(u0 < u1 && y0 < y1 && v0 < v1, `${room.id} cell order`)
      assert.ok(u0 >= 0 && u1 <= pier + 8 && v0 >= -20.2 && v1 <= 26.1 && y0 >= .9 && y1 <= 7.5, `${room.id} cell bounds`)
    }
  }
  // roomAt returns the room for every cell centre, and outdoor elsewhere.
  for(const room of houseRooms){
    if(room.id === 'outdoor') continue
    for(const [u0, y0, v0, u1, y1, v1] of room.cells)
      assert.equal(roomAt((u0 + u1) / 2, (y0 + y1) / 2, (v0 + v1) / 2), room.id, `${room.id} centre`)
  }
  assert.equal(roomAt(5.59, 5.4, 14.03), 'outdoor', 'terrace')
  assert.equal(roomAt(7.42, 2.66, -5.493), 'outdoor', 'rain court')
  assert.equal(roomAt(0, 2.5, -15), 'outdoor', 'west cliff')
  // place() agrees with each room's declared id at its centre (gallery stair
  // and the raised lounge use place()'s ground-floor/outdoor branches).
  for(const room of houseRooms){
    if(room.id === 'outdoor') continue
    const [u0, y0, v0, u1, y1, v1] = room.cells[0]
    const floor = (room.id === 'gallery' || room.id === 'lounge') ? 0 : room.floor
    assert.equal(place((u0 + u1) / 2, (v0 + v1) / 2, floor), room.place, `${room.id} place id`)
  }
  // 023 openings: each names two rooms and lies on a shared cell boundary.
  const overlap = (a0, a1, b0, b1) => Math.min(a1, b1) - Math.max(a0, b0) > 0
  assert.equal(houseOpenings.length, 26)
  for(const o of houseOpenings){
    const ra = byId[o.a], rb = byId[o.b]
    assert.ok(ra && rb && o.a !== o.b, `opening ${o.id} rooms`)
    assert.ok(o.axis === 'u' || o.axis === 'v', `opening ${o.id} axis`)
    assert.ok(o.kind === 'glass' || o.kind === 'arch', `opening ${o.id} kind`)
    assert.ok(Number.isFinite(o.at) && o.lo < o.hi && o.y[0] < o.y[1], `opening ${o.id} extent`)
    const onWall = [ra, rb].some(room => room.cells.some(cell => {
      const [u0, y0, v0, u1, y1, v1] = cell
      if(o.axis === 'u') return (Math.abs(u0 - o.at) < .02 || Math.abs(u1 - o.at) < .02) && overlap(o.lo, o.hi, v0, v1) && overlap(o.y[0], o.y[1], y0, y1)
      return (Math.abs(v0 - o.at) < .02 || Math.abs(v1 - o.at) < .02) && overlap(o.lo, o.hi, u0, u1) && overlap(o.y[0], o.y[1], y0, y1)
    }))
    assert.ok(onWall, `opening ${o.id} is not on a shared room boundary`)
  }
  // Every indoor room has at least one opening; the outdoor node connects to
  // the court glass, terrace glass, wing bay glass and the gym glazing.
  for(const room of houseRooms){
    if(room.id === 'outdoor') continue
    assert.ok(houseOpenings.some(o => o.a === room.id || o.b === room.id), `${room.id} has no opening`)
  }
  // Sliding doors are glazed leaves of existing glass openings.
  assert.deepEqual(houseDoors.map(d => [d.id, d.state]), [['door', 'door'], ['entry', 'entry']])
  for(const d of houseDoors){
    assert.ok(houseOpenings.some(o => o.id === d.opening), `door ${d.id} opening`)
    assert.equal(d.glazing, true, `door ${d.id} glazed`)
    assert.ok(d.axis === 'v' && Number.isFinite(d.at) && d.lo === undefined)
    assert.ok(Number.isFinite(d.center) && d.half > 0 && d.leaf > 0 && d.y[0] < d.y[1], `door ${d.id} geometry`)
  }
  assert.equal(houseDoors[0].at, threshold)
  assert.equal(houseDoors[0].center, doorway)
  assert.equal(houseDoors[1].at, sill)
  assert.equal(houseDoors[1].center, jamb)
  // Glass and arches never close; door-kind openings follow their travel.
  for(const o of houseOpenings) assert.equal(openingOpen(o, { door: 0, entry: 0 }), true, `opening ${o.id} stays open`)
  const synthetic = { kind: 'door', state: 'door' }
  assert.equal(openingOpen(synthetic, { door: 0 }), false)
  assert.equal(openingOpen(synthetic, { door: .5 }), true)
  assert.equal(openingOpen(synthetic, { door: 1 }), true)
  assert.equal(openingOpen(synthetic, { door: NaN }), false)
  assert.equal(openingOpen({ kind: 'door', state: 'entry' }, { entry: 0 }), false)
  assert.equal(openingOpen(synthetic, {}), true)
  // housePlan() is the Swift-facing snapshot of the same tables.
  const plan = housePlan()
  assert.equal(plan.rooms.length, 15)
  plan.rooms.forEach((r, index) => {
    assert.equal(r.index, index)
    assert.deepEqual(r.cells, houseRooms[index].cells)
    assert.equal(r.id, houseRooms[index].id)
    assert.equal(r.place, houseRooms[index].place)
  })
  assert.deepEqual(plan.openings, houseOpenings)
  assert.deepEqual(plan.doors, houseDoors)
  // Render batches map to rooms; shared structure/glazing/water stay unowned.
  for(const [name, id] of [
    ['Rain lounge', 'lounge'], ['Tea room', 'tea'], ['Court lounge', 'living'], ['Sea suite', 'master'],
    ['Gallery 0', 'gallery'], ['Gallery 1', 'gallery'], ['岛台厨房', 'kitchen'], ['海景餐厅', 'dining'],
    ['藏书室', 'library'], ['雨庭浴室', 'bath'], ['衣帽间', 'dressing'], ['影音室', 'cinema'],
    ['花园客卧', 'guest'], ['海风画室', 'studio'], ['Gym · rack', 'gym'],
    ['Gym · limestone court and bronze lighting', 'outdoor']
  ]){
    assert.equal(batchRoom(name), id, `batch ${name}`)
    assert.equal(batchRoomId(name), roomIndex(id), `batch id ${name}`)
  }
  for(const name of ['nonsense', 'Island kitchen', '', null])
    assert.equal(batchRoom(name), null, `unknown batch ${name}`)
  assert.equal(batchRoomId('nonsense'), -1)
  assert.equal(batchRoom('Rain lounge', null, 1), null, 'non-family-2 batch is shared')
  assert.equal(batchRoom('Rain lounge', null, 2), 'lounge')
  // Bounds heuristic only claims a batch that fits one room with margin.
  assert.equal(batchRoom('unknown', [16, 4.44, 4, 21, 7.4, 10], 2), 'guest')
  assert.equal(batchRoom('unknown', [16, 1, -10, 21, 3.9, -6], 2), 'kitchen')
  assert.equal(batchRoom('unknown', [16, 1, 0, 21, 3.9, 14], 2), null, 'spans three rooms')
  assert.equal(batchRoomId('unknown', [16, 4.44, 4, 21, 7.4, 10], 2), roomIndex('guest'))
  assert.equal(roomIndex('nonsense'), -1)
})

test('visibleRooms always keeps the camera room, follows open portals and respects the walls', () => {
  const graph = new Map(houseRooms.map(r => [r.id, new Set()]))
  for(const o of houseOpenings){ graph.get(o.a).add(o.b); graph.get(o.b).add(o.a) }
  const reach = home => {
    const seen = new Set([home]), stack = [home]
    while(stack.length){
      const c = stack.pop()
      for(const n of graph.get(c)) if(!seen.has(n)){ seen.add(n); stack.push(n) }
    }
    return seen
  }
  const check = (camera, label) => {
    const home = roomAt(camera.u, camera.y, camera.v)
    const vis = visibleRooms(camera)
    const again = visibleRooms(camera)
    assert.deepEqual(vis, again, `${label}: deterministic`)
    assert.deepEqual(vis, ROOM_IDS.filter(id => vis.includes(id)), `${label}: menu order`)
    if(home !== 'outdoor') assert.ok(vis.includes(home), `${label}: own room ${home} missing from [${vis}]`)
    const allowed = reach(home)
    for(const id of vis) assert.ok(allowed.has(id), `${label}: ${id} shown without an open portal path from ${home}`)
    return { home, vis }
  }
  // Every destination and every room cell is consistent.
  const places = [...destinations, { name: '雨庭兰影', u: 10.46, v: -6.65, floor: 0 }, { ...gymPlan.place }].map(p => ({ floor: 0, ...p }))
  const homes = new Map()
  for(const p of places){
    const c = cam(p)
    const { home } = check(c, `place ${p.name}`)
    homes.set(p.name, home)
  }
  assert.equal(homes.get('听雨客厅'), 'lounge')
  assert.equal(homes.get('岛台厨房'), 'kitchen')
  assert.equal(homes.get('临海主卧'), 'master')
  assert.equal(homes.get('海景健身房'), 'gym')
  assert.equal(homes.get('观景露台'), 'outdoor')
  assert.equal(homes.get('雨庭兰影'), 'outdoor')
  for(const room of houseRooms){
    if(room.id === 'outdoor') continue
    for(const [u0, y0, v0, u1, y1, v1] of room.cells)
      check({ u: (u0 + u1) / 2, v: (v0 + v1) / 2, y: (y0 + y1) / 2, floor: room.floor ?? 0, yaw: 0, pitch: 0 }, `${room.id} cell`)
  }

  // A wall of glass is see-through, but a wall of stone is not: facing a
  // solid wall keeps only the camera's own room.
  const one = (c, label) => {
    const { vis } = check(c, label)
    assert.deepEqual(vis, [roomAt(c.u, c.y, c.v)], `${label}: expected only the own room, got [${vis}]`)
  }
  one(cam({ u: 5.49, v: -15.74, floor: 0, yaw: Math.PI / 2 }), 'tea room facing its west wall')
  one(cam({ u: 22.62, v: 0, floor: 0, yaw: -Math.PI / 2 }), 'gallery facing the east wall')
  one(cam({ u: 22.62, v: 20.04, floor: 1, yaw: -Math.PI / 2 }), 'gym facing the east wall')
  one(cam({ u: 7.42, v: -5.493, floor: 0, yaw: Math.PI / 2 }), 'rain court facing the west cliff')

  // Court glass and the tea arch reveal the court rooms but not the wing.
  const { vis: court } = check(cam({ u: 7.42, v: -5.493, floor: 0, yaw: 0 }), 'rain court facing the house')
  for(const id of ['outdoor', 'tea', 'living']) assert.ok(court.includes(id), `rain court sees ${id}`)
  for(const id of ['kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio', 'gym', 'lounge'])
    assert.ok(!court.includes(id), `rain court must not see ${id} through opaque walls`)
  const { vis: arch } = check(cam({ u: 9.06, v: -15.74, floor: 0, yaw: Math.PI / 2 }), 'living facing the tea arch')
  for(const id of ['tea', 'living']) assert.ok(arch.includes(id), `tea arch sees ${id}`)
  for(const id of ['outdoor', 'master', 'gallery', 'kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio', 'gym', 'lounge'])
    assert.ok(!arch.includes(id), `tea arch must not show ${id}`)
  const { vis: through } = check(cam({ u: 5.49, v: -15.74, floor: 0, yaw: -Math.PI / 2 }), 'tea facing the arch')
  for(const id of ['tea', 'living', 'gallery']) assert.ok(through.includes(id), `through arch sees ${id}`)
  for(const id of ['master', 'dining', 'library', 'bath', 'cinema', 'guest', 'studio', 'gym', 'lounge'])
    assert.ok(!through.includes(id), `tea/arch must not show ${id}`)

  // Viewing terrace sees the two court rooms, the master suite above and the
  // gallery, but not the east wing or the lounge behind the camera.
  const { vis: terrace } = check(cam({ ...L.spots[0], floor: 0 }), 'terrace viewpoint')
  for(const id of ['outdoor', 'tea', 'living', 'master', 'gallery']) assert.ok(terrace.includes(id), `terrace sees ${id}`)
  for(const id of ['kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio', 'gym', 'lounge'])
    assert.ok(!terrace.includes(id), `terrace must not see ${id}`)
  // Fixed-lens scenarios agreed with the 023 owner: the rain-court camera
  // looking at the court sees exactly the three court volumes; the garden
  // viewpoint looking north sees the court and gallery; the stair landing
  // mid-flight sees across both storeys.
  assert.deepEqual(visibleRooms({ u: 7.42, v: -5.493, y: 2.66, yaw: .855, pitch: -.093 }), ['outdoor', 'tea', 'living'], 'rain-court viewpoint lens')
  assert.deepEqual(visibleRooms({ u: 10.46, v: -6.65, y: 2.66, yaw: -.10, pitch: -.15 }), ['outdoor', 'tea', 'living', 'gallery'], 'garden viewpoint looking north')
  assert.deepEqual(visibleRooms({ u: 19.7, v: -15.85, y: 4.5, yaw: Math.PI / 2, pitch: 0 }), ['tea', 'living', 'master', 'gallery'], 'stair mid-flight facing west')
  assert.deepEqual(visibleRooms({ u: 17.02, v: -15.85, y: 6.14, yaw: Math.PI / 2, pitch: 0 }), ['outdoor', 'master', 'gallery'], 'upper landing facing west')
  assert.deepEqual(visibleRooms({ u: 17.02, v: -15.85, y: 2.66, yaw: Math.PI / 2, pitch: 0 }), ['outdoor', 'tea', 'living', 'gallery'], 'lower landing facing west')
  assert.deepEqual(visibleRooms({ u: 19, v: -7.6, y: 2.66, yaw: -Math.PI / 2, pitch: 0 }), ['gallery', 'kitchen'], 'kitchen facing the east wall')
  assert.deepEqual(visibleRooms({ u: 19, v: 14.8, y: 2.66, yaw: -Math.PI / 2, pitch: 0 }), ['gallery', 'bath'], 'bath facing the east wall')
  assert.deepEqual(visibleRooms({ u: 6, v: 22, y: 5.4, yaw: Math.PI / 2, pitch: 0 }), ['outdoor', 'lounge'], 'lounge facing the west wall')
  assert.deepEqual(visibleRooms({ u: 6, v: 22, y: 5.4, yaw: Math.PI, pitch: 0 }), ['lounge'], 'lounge facing the south wall')
  // The lounge looks back through its sea-facing glazing: its own room and
  // the court are visible, the deep east wing is not.
  const { vis: lounge } = check(cam({ u: 5.86, v: 24.29, floor: 0, yaw: L.spots[5].yaw, pitch: L.spots[5].pitch }), 'lounge viewpoint')
  for(const id of ['outdoor', 'lounge', 'tea', 'living']) assert.ok(lounge.includes(id), `lounge sees ${id}`)
  for(const id of ['library', 'bath', 'guest', 'studio', 'gym']) assert.ok(!lounge.includes(id), `lounge must not see ${id}`)
  // Upper stair landing facing west: gallery and master through the pier
  // arch, the court below is hidden by the floor slab.
  const { vis: landing } = check(cam({ u: 17.02, v: -15.85, floor: 1, yaw: Math.PI / 2 }), 'upper landing facing west')
  for(const id of ['gallery', 'master', 'outdoor']) assert.ok(landing.includes(id), `landing sees ${id}`)
  for(const id of ['tea', 'living', 'kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio', 'gym', 'lounge'])
    assert.ok(!landing.includes(id), `landing must not show ${id}`)
  // Gym: own room plus the open courtyard/lounge side; no unrelated wing rooms.
  const { vis: gym } = check(cam({ ...gymPlan.place }), 'gym viewpoint')
  for(const id of ['gym', 'outdoor']) assert.ok(gym.includes(id), `gym sees ${id}`)
  for(const id of ['tea', 'living', 'master', 'kitchen', 'dining', 'library', 'bath', 'dressing', 'cinema', 'guest', 'studio'])
    assert.ok(!gym.includes(id), `gym must not see ${id}`)

  // The two sliding doors are glazed: their travel never changes the raster
  // room set (entry 0/0.5/1 at the court, door 0/0.5/1 in the lounge).
  for(const v of [0, .25, .5, .75, 1])for(const door of [0, .5, 1]){
    assert.deepEqual(visibleRooms(cam({ u: 7.42, v: -5.493, floor: 0, yaw: 0 }), { entry: v, door }), court, `entry=${v} door=${door}`)
    assert.deepEqual(visibleRooms(cam({ u: 5.86, v: 24.29, floor: 0, yaw: L.spots[5].yaw, pitch: L.spots[5].pitch }), { door: v, entry: door }), lounge, `door=${v} entry=${door}`)
  }
})

test('a full turn around a viewpoint never flickers a room on and off', () => {
  const points = [
    ['lounge', cam({ u: 5.86, v: 24.29, floor: 0 })],
    ['kitchen', cam({ u: 21.32, v: -7.611, floor: 0 })],
    ['rain court', cam({ u: 7.42, v: -5.493, floor: 0 })],
    ['terrace', cam({ u: 5.59, v: 14.03, floor: 0 })]
  ]
  for(const [label, base] of points){
    const home = roomAt(base.u, base.y, base.v)
    const transitions = new Map()
    let previous = null, seenRooms = new Set()
    for(let i = 0; i <= 72; i++){
      const yaw = i * Math.PI / 36
      const vis = visibleRooms({ ...base, yaw })
      const current = new Set(vis)
      for(const id of vis) seenRooms.add(id)
      if(home !== 'outdoor') assert.ok(current.has(home), `${label} yaw ${i}: own room dropped`)
      if(previous) for(const id of new Set([...current, ...previous]))
        if(current.has(id) !== previous.has(id)) transitions.set(id, (transitions.get(id) || 0) + 1)
      previous = current
    }
    // A room that is visible from a fixed point is visible over one
    // contiguous arc of the turn (no popping back in through another wall).
    for(const [id, n] of transitions) assert.ok(n <= 2, `${label}: ${id} flickers ${n} times in one turn`)
    // The turn actually exercises culling.
    assert.ok(transitions.size >= 3, `${label}: only ${transitions.size} rooms crossed the frustum`)
    assert.ok(seenRooms.size >= 4, `${label}: only ${seenRooms.size} rooms visible in the whole turn`)
  }
})
