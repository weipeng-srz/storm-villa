import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { ROOM_BOXES, roomBounds } from '../mac/Tools/room-bounds.mjs'

// A11 / 048: the lounge light-path cache box is inset 6 cm on its south edge.
// The room-bounds certifier derives clearance from the baked triangle stream,
// so this test does not need a GPU build: it checks the published box list and
// runs the same certification through a tiny synthetic resource fixture.

const root = fileURLToPath(new URL('../', import.meta.url))

function shaderFor(boxes) {
  const literal = values => values.map(v => `${v}f`).join(',')
  const cases = boxes.map((box, i) =>
    `    if(all(p>=float3(${literal(box.lo)})) && all(p<=float3(${literal(box.hi)})))return ${i + 1}u;`).join('\n')
  return `inline uint roomVolume(float3 p){\n${cases}\n    return 0u;\n}\n`
}

function realSources() {
  return {
    shared: readFileSync(root + 'mac/Shaders/Shared.metal', 'utf8'),
    botany: readFileSync(root + 'mac/Shaders/Botany.metal', 'utf8'),
    forest: readFileSync(root + 'mac/Sources/Forest.swift', 'utf8'),
    rain: readFileSync(root + 'mac/Shaders/Rain.metal', 'utf8'),
    ocean: readFileSync(root + 'mac/Shaders/Ocean.metal', 'utf8'),
  }
}

function fixture() {
  const dir = mkdtempSync(join(tmpdir(), 'a11-lounge-cache-inset-'))
  // One static triangle far outside every room. MeshVertex is 48 bytes; only
  // the position and family word are consumed before the stream is closed.
  const vertices = Buffer.alloc(3 * 48)
  const f32 = new Float32Array(vertices.buffer, vertices.byteOffset, 36)
  const u16 = new Uint16Array(vertices.buffer, vertices.byteOffset, 72)
  for (const [i, point] of [[30, 0, 0], [31, 0, 0], [30, 1, 0]].entries()) {
    f32.set(point, 12 * i)
    u16[24 * i + 6] = 2 // family 2: interior furniture, static rig 0
  }
  const scene = {
    stride: 48, nv: 3, ni: 3, lights: [],
    groups: [{ name: 'A11 cache fixture', family: 2, rig: 0, clear: false, first: 0, count: 3, base: 3 }],
  }
  const files = {
    'scene.json': Buffer.from(JSON.stringify(scene)),
    'vertices.dat': vertices,
    'triangles.dat': Buffer.from(new Uint32Array([0, 1, 2]).buffer),
    'rainSeeds.f32': Buffer.from(new Float32Array([4.5, 4.5, 0.2, 0.5, 0.02]).buffer),
    'splashes.f32': Buffer.from(new Float32Array([1, 0, 1, 0.2, 0.5, 0.02, 0]).buffer),
    'eaves.f32': Buffer.from(new Float32Array([1, 7.25, 17.0, 0.2, 0, 0.1, 1.0, 0.5]).buffer),
    'lighting.metal': Buffer.from(shaderFor(ROOM_BOXES)),
  }
  for (const [name, data] of Object.entries(files)) writeFileSync(join(dir, name), data)
  return dir
}

test('A11 048: the lounge cache box is inset to z=18.82; every other bound is unchanged', () => {
  assert.deepEqual(ROOM_BOXES.map(box => [box.id, ...box.lo, ...box.hi]), [
    ['lounge', .54, 3.60, 18.82, 12.1, 7.50, 26],
    ['court', 2.55, .86, -19.90, 15.1, 7.78, -11.65],
    ['tea', .54, .96, -19.87, 2.55, 3.97, -11.55],
    ['wing', 15.7, .86, -20, 23.45, 7.78, 26],
  ])
  const lounge = ROOM_BOXES.find(box => box.id === 'lounge')
  assert.ok(lounge, 'lounge cache box is missing')
  assert.equal(lounge.lo[2], 18.82, 'lounge south edge must be inset by 6 cm')
})

test('A11 048: room-bounds self-check certifies the inset and keeps the documented 0.04 m floor', t => {
  const dir = fixture()
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const result = roomBounds(dir, { certify: true, sources: realSources() })
  assert.equal(result.certified, true)
  assert.equal(result.limits.clearanceM, 0.04, 'documented clearance floor changed')
  assert.equal(result.limits.floatGuardM, 0.003, 'float guard changed')
  assert.ok(result.limits.clearanceM + result.limits.floatGuardM >= 0.043,
    'pad + float guard must stay at least 43 mm')
  assert.equal(result.certification?.shader?.bounds.find(box => box.id === 'lounge')?.lo[2], 18.82)
  const lounge = result.boxes.find(box => box.id === 'lounge')
  assert.ok(lounge, 'certified lounge box is missing')
  assert.deepEqual(lounge.lo, ROOM_BOXES.find(box => box.id === 'lounge').lo)
  assert.equal(lounge.lo[2], 18.82)
  for (const box of result.boxes)
    assert.ok(box.clearanceAtLeastM >= 0.04,
      `${box.id} documented clearance floor fell below 0.04 m: ${box.clearanceAtLeastM}`)
})
