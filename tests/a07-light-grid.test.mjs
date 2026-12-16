import test from 'node:test'
import assert from 'node:assert/strict'
import {
  GRID, RADIUS2, LOWER_ROOMS, UPPER_ROOMS, crossesFloors,
  cellRoomsAt, cellCentre, gridCellIndex, buildLightGrid, roomOf, audit
} from '../mac/Tools/light-audit.mjs'

// A07 cross-floor light-grid guard. The y origin moved from -3 to -3.10 so a
// cell boundary lands at 4.40 m: the lower rooms' ceiling band (3.97) and the
// upper floor (4.44) no longer share one 1.5 m cell. Before this change one
// 16-slot own list served both storeys and lower-room lights displaced the
// upper room's own lights (R1). The grid is rebuilt exactly as bake.mjs does.

const report = audit({ records: true })

const yCell = y => Math.floor((y - GRID.origin[1]) / GRID.cell)
const TARGET_UPPER = [4, 9, 10, 11, 12, 14]
const UPPER_OWN = [4, 9, 10, 11, 12]

test('A07 grid origin y=-3.10 puts the 4.44 m floor in the upper storey cell', () => {
  assert.deepEqual(GRID.origin, [-9, -3.10, -27], 'only the y origin may change')
  assert.deepEqual([GRID.nx, GRID.ny, GRID.nz, GRID.cell, GRID.slots], [27, 10, 36, 1.5, 16])
  assert.equal(RADIUS2, 29, 'light-grid radius must stay 29 m')
  assert.equal(yCell(3.97), 4, 'lower ceiling stays in cell 4')
  assert.equal(yCell(4.44), 5, 'upper floor must be in cell 5')
  const bottom = GRID.origin[1] + yCell(4.44) * GRID.cell
  assert.ok(bottom <= 4.44 && bottom > 3.97, `cell-5 bottom ${bottom} must be between 3.97 and 4.44`)
  assert.equal(bottom, 4.40)

  // Representative upper-room floor cells hold exactly their own room.
  for (const [x, z, rid] of [[9.6, -17.4, 4], [18.75, -6.75, 9], [18.75, .75, 10], [18.75, 8.25, 11], [18.75, 15.75, 12], [20.25, 21.75, 14]]) {
    const b = gridCellIndex(x, 4.44, z)
    assert.deepEqual(cellRoomsAt(b), [rid], `cell ${b} at (${x},4.44,${z}) must hold room ${rid} alone`)
    assert.equal(cellCentre(b)[1], 5.15)
  }
  // The old mixed slab cell centre y=3.75 now sits in cell 4 (2.90-4.40):
  // it may hold the lower room but never the upper room above it.
  const oldSlab = gridCellIndex(18.75, 3.75, -.75)
  assert.equal(cellCentre(oldSlab)[1], 3.65)
  assert.deepEqual(cellRoomsAt(oldSlab), [6])
  assert.ok(!cellRoomsAt(oldSlab).includes(10))
  assert.ok(!cellRoomsAt(oldSlab).includes(9))
})

test('A07 crossesFloors detects the historical mixed-storey pairs', () => {
  // Those are exactly the pairs the centre-classified y=4 cell could create.
  for (const pair of [[3, 4], [5, 9], [6, 10], [7, 11], [8, 12], [2, 3, 4]]) {
    assert.equal(crossesFloors(pair), true, `${pair} mixes lower-only and upper-only rooms`)
  }
  // Same-storey pairs and the two-storey lounge/stair/corridor rooms are not
  // cross-floor by this test.
  for (const rooms of [[], [9], [2, 3], [5, 6], [9, 10], [14, 15], [13, 14], [1, 13, 15]]) {
    assert.equal(crossesFloors(rooms), false, `${rooms} must not be classified cross-floor`)
  }
  assert.deepEqual(LOWER_ROOMS, [2, 3, 5, 6, 7, 8])
  assert.deepEqual(UPPER_ROOMS, [4, 9, 10, 11, 12, 14])
})

test('A07 no cell contains both storeys and upper rooms keep all own slots', () => {
  const n = GRID.nx * GRID.ny * GRID.nz
  let mixed = 0
  for (let b = 0; b < n; b++) if (crossesFloors(cellRoomsAt(b))) mixed++
  assert.equal(mixed, 0, `${mixed} cells contain both a lower-only and an upper-only room`)

  const target = report.grid.target
  assert.equal(target.crossFloorCells, 0)
  assert.equal(target.crossFloorOwnDropped, 0)
  const checks = Object.fromEntries(report.checks.map(c => [c.name, c.ok]))
  for (const name of ['grid.noCrossFloorCells', 'grid.noCrossFloorOwnDrop', 'grid.upperRoomsNoOwnPush', 'grid.upperFloorLight', 'grid.upperFloorMin']) {
    assert.equal(checks[name], true, `audit check ${name} must pass`)
  }
  assert.equal(report.ok, true, 'the target audit must be green')

  // Every upper-floor room must reach 75% of its own-room+outdoor ideal at
  // every sampled point and in the mean (the previous check only used the mean).
  for (const rid of TARGET_UPPER) {
    const room = target.upperFloor.rooms[rid]
    assert.ok(room && room.points > 0, `missing upper-floor room ${rid}`)
    assert.ok(room.minRatio >= .9, `room ${rid} worst point ${room.minRatio} < 0.9`)
    assert.ok(room.ratio >= .9, `room ${rid} mean ${room.ratio} < 0.9`)
  }

  // Rebuild the same grid from the audited light records and prove rooms
  // 4/9-12 never lose an own candidate in any cell (the R1 slot failure).
  const lights = report.records.map(a => {
    const l = {x: a[0], y: a[1], z: a[2], power: a[3], profile: a[4], radius: a[5]}
    l.room = roomOf(l.x, l.y, l.z)
    return l
  })
  assert.equal(lights.length, 313)
  const grid = buildLightGrid(lights, {detail: true})
  for (const rid of UPPER_OWN) {
    let cells = 0
    for (let b = 0; b < n; b++) {
      if (!grid.cellRooms[b].includes(rid)) continue
      cells++
      const own = grid.candidates[b].list.filter(e => grid.lightRoom[e.id] === rid).length
      const sel = []
      for (let j = 0; j < GRID.slots; j++) {
        const id = grid.bins[b * GRID.slots + j]
        if (id === 65535) break
        if (grid.lightRoom[id] === rid) sel.push(id)
        else assert.ok(grid.lightRoom[id] === 0 || grid.cellRooms[b].includes(grid.lightRoom[id]))
      }
      assert.equal(sel.length, own, `room ${rid} cell ${b} selected ${sel.length}/${own} own lights`)
    }
    assert.ok(cells > 0)
  }

  // The two old worst points (dressing and cinema, next to the wing glass)
  // used to lose most own lights to the lower room below. Their cells must
  // now select only that room's lights plus outdoor.
  for (const [x, z, rid] of [[15.9, -10.5, 9], [15.9, 1.4, 10]]) {
    const b = gridCellIndex(x, 4.44, z)
    assert.deepEqual(grid.cellRooms[b], [rid])
    let own = 0, selOwn = 0
    for (const e of grid.candidates[b].list) if (grid.lightRoom[e.id] === rid) own++
    for (let j = 0; j < GRID.slots; j++) {
      const id = grid.bins[b * GRID.slots + j]
      if (id === 65535) break
      const lr = grid.lightRoom[id]
      assert.ok(lr === rid || lr === 0, `cell ${b} selects foreign interior room ${lr}`)
      if (lr === rid) selOwn++
    }
    assert.ok(own > 0, `room ${rid} has no candidate at the old worst point`)
    assert.equal(selOwn, own, `room ${rid} at the old worst point selects ${selOwn}/${own} own lights`)
  }
})
