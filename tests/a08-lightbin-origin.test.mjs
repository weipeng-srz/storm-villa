import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { GRID } from '../mac/Tools/light-audit.mjs'

// 042/044/045 interface guard: Light.metal's lightBin must bin a world point
// into the same 27x10x36x16 grid that light-audit.mjs bakes. The shader adds
// the negated GRID.origin, so the literal in `w+float3(...)` has to equal
// -GRID.origin cell for cell. The y origin moved from -3 to -3.10 so the cell
// boundary at y=4.40 separates the lower storey (ceiling 3.97) from the upper
// floor (4.44); otherwise both storeys share one 1.5 m cell and compete for
// the same 16 light slots.

const metal = readFileSync(new URL('../mac/Shaders/Light.metal', import.meta.url), 'utf8')
const bin = /inline uint lightBin\(float3 w\)\{\s*int3 q=clamp\(int3\(\(w\+float3\(([^)]*)\)\)\/([\d.]+)f\),int3\(0\),int3\(([^)]*)\)\);\s*return uint\(\(q\.z\*(\d+)\+q\.y\*(\d+)\+q\.x\)\*(\d+)\);/.exec(metal)

test('lightBin origin, cell size, dims and slots match light-audit GRID', () => {
  assert.ok(bin, 'Light.metal lightBin signature changed; update this guard with it')
  const add = bin[1].split(',').map(Number)
  const cell = Number(bin[2])
  const max = bin[3].split(',').map(Number)
  const slots = Number(bin[6])
  assert.deepEqual(add, GRID.origin.map(v => -v), `shader adds [${add}], GRID.origin is [${GRID.origin}]`)
  assert.equal(cell, GRID.cell, 'shader cell size must match GRID.cell')
  assert.deepEqual(max, [GRID.nx - 1, GRID.ny - 1, GRID.nz - 1], 'shader clamp must match GRID dims')
  assert.equal(Number(bin[5]), GRID.nx, 'shader y stride must be GRID.nx')
  assert.equal(Number(bin[4]), GRID.nx * GRID.ny, 'shader z stride must be GRID.nx*GRID.ny')
  assert.equal(slots, GRID.slots, 'shader slot stride must match GRID.slots')
})

function yCell(y) {
  return Math.floor((y - GRID.origin[1]) / GRID.cell)
}

test('y origin -3.10 separates lower ceiling zone from upper floor', () => {
  assert.equal(GRID.origin[1], -3.10)
  // 4.44 m upper floor and 3.97 m lower ceiling must sit in different cells;
  // with the old -3 origin both were in cell 4.
  assert.notEqual(yCell(4.44), yCell(3.97), `4.44 and 3.97 share y cell ${yCell(4.44)}`)
  assert.equal(yCell(4.44), 5)
  const floorCellBottom = GRID.origin[1] + yCell(4.44) * GRID.cell
  assert.ok(floorCellBottom <= 4.44 && floorCellBottom > 3.97,
    `upper-floor cell bottom ${floorCellBottom} must sit above the lower ceiling 3.97`)
})
