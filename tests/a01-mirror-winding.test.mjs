import test from 'node:test'
import assert from 'node:assert/strict'
import {MeshBasicMaterial, Scene, Vector3} from 'three'
import {Bed, leaf} from '../mac/Scene/floraMesh.js'
import {margin} from '../mac/Models/Margin.js'

const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

function triangleNormal(position, index, offset) {
  const ia = index[offset], ib = index[offset + 1], ic = index[offset + 2]
  const ax = position[ia * 3], ay = position[ia * 3 + 1], az = position[ia * 3 + 2]
  const ux = position[ib * 3] - ax, uy = position[ib * 3 + 1] - ay, uz = position[ib * 3 + 2] - az
  const vx = position[ic * 3] - ax, vy = position[ic * 3 + 1] - ay, vz = position[ic * 3 + 2] - az
  const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
  const length = Math.hypot(nx, ny, nz)
  assert.ok(length > 1e-12, 'degenerate test triangle')
  return [nx / length, ny / length, nz / length]
}

function vertexDistance(position, a, b) {
  return Math.hypot(
    position[a * 3] - position[b * 3],
    position[a * 3 + 1] - position[b * 3 + 1],
    position[a * 3 + 2] - position[b * 3 + 2])
}

test('mirrored back shell uses the shared downward winding', () => {
  const bed = new Bed(new Scene(), new MeshBasicMaterial(), [])
  bed.root(0, 0, 0, 1)
  const half = .00031
  const emit = (u, v, depth, layer) =>
    bed.point(u * .05, depth, v * .05, u, v, leaf.banana, .5, .5, .5, 0, 0, layer)
  // 1x1 front + mirrored back: exactly two triangles per shell.
  bed.patch(1, 1, (u, v) => emit(u, v, half, 1))
  bed.patch(1, 1, (u, v) => emit(1 - u, v, -half, 2), true)
  const mesh = bed.finish('a01-mirror-probe')
  const geometry = mesh.geometry
  const position = geometry.attributes.position.array
  const flex = geometry.attributes.flex.array
  const index = geometry.index.array
  assert.equal(geometry.attributes.position.count, 8, 'mirrored patch keeps its vertex count')
  assert.equal(index.length / 3, 4, 'mirrored patch keeps its triangle count')

  const front0 = triangleNormal(position, index, 0)
  const front1 = triangleNormal(position, index, 3)
  const back0 = triangleNormal(position, index, 6)
  const back1 = triangleNormal(position, index, 9)
  assert.ok(dot(back0, front0) < -.999, 'back triangle 0 must face opposite the front')
  assert.ok(dot(back1, front1) < -.999, 'back triangle 1 must face opposite the front')

  // Front (i,j) maps to back (n-i,j); local u is reversed by emit(1-u).
  for (const [front, back] of [[0, 5], [1, 4], [2, 7], [3, 6]]) {
    const gap = vertexDistance(position, front, back)
    assert.ok(Math.abs(gap - .00062) < 2e-6, `paired thickness ${gap}`)
    for (let channel = 0; channel < 4; channel++) {
      assert.equal(flex[front * 4 + channel], flex[back * 4 + channel],
        'paired front/back must carry identical wind attributes')
    }
  }
})

test('Margin sample keeps double-sided winding, thickness and wind pairing', () => {
  const calls = []
  const original = Bed.prototype.patch
  Bed.prototype.patch = function (n, m, emit, mirrored = false) {
    const first = this.xyz.length / 3
    const result = original.call(this, n, m, emit, mirrored)
    calls.push({n, m, mirrored, first, count: (n + 1) * (m + 1)})
    return result
  }
  let meshes
  try {
    meshes = margin(new Scene(), {lamps: {value: [new Vector3(12.99, .26, 4.64)]}})
  } finally {
    Bed.prototype.patch = original
  }
  assert.equal(meshes.length, 1, 'Margin sample is one bed mesh')
  const geometry = meshes[0].geometry
  const position = geometry.attributes.position.array
  const flex = geometry.attributes.flex.array
  const index = geometry.index.array
  const vertices = calls.reduce((sum, call) => sum + (call.n + 1) * (call.m + 1), 0)
  const triangles = calls.reduce((sum, call) => sum + 2 * call.n * call.m, 0)
  assert.equal(geometry.attributes.position.count, vertices, 'sample exports every patch vertex')
  assert.equal(index.length / 3, triangles, 'mirrored winding does not change the triangle count')
  // Margin's current sampled bed, for a loud failure if the fixture drifts.
  assert.equal(geometry.attributes.position.count, 86507, 'Margin sample vertex total')
  assert.equal(index.length / 3, 135592, 'Margin sample triangle total')

  const pairs = []
  for (let i = 0; i + 1 < calls.length; i++) {
    const front = calls[i], back = calls[i + 1]
    if (front.n === 20 && front.m > 1 && !front.mirrored &&
        back.n === 20 && back.m === front.m && back.mirrored &&
        back.first === front.first + front.count) pairs.push([front, back])
  }
  assert.equal(pairs.length, 38, 'Margin sample paddle-shell pairs')
  const offsets = triangleOffsets(index)
  let cells = 0, paired = 0
  for (let pairIndex = 0; pairIndex < pairs.length; pairIndex++) {
    const [front, back] = pairs[pairIndex]
    const n = front.n, m = front.m
    for (let j = 0; j <= m; j++) for (let i = 0; i <= n; i++) {
      const fi = front.first + j * (n + 1) + i
      const bi = back.first + j * (n + 1) + (n - i)
      const gap = vertexDistance(position, fi, bi)
      assert.ok(Math.abs(gap - .00062) < 2e-6, `paired thickness ${gap}`)
      for (let channel = 0; channel < 4; channel++) {
        assert.equal(flex[fi * 4 + channel], flex[bi * 4 + channel],
          'paired Margin front/back must carry identical wind attributes')
      }
      paired++
    }
    for (let j = 0; j < m; j++) for (let i = 0; i < n; i++) {
      const af = front.first + j * (n + 1) + i
      const bf = af + n + 1
      const f0 = triangleNormal(position, index, offsetOf(offsets, af, af + 1, bf))
      const f1 = triangleNormal(position, index, offsetOf(offsets, bf, af + 1, bf + 1))
      const k = n - 1 - i
      const ab = back.first + j * (n + 1) + k
      const bb = ab + n + 1
      const b0 = triangleNormal(position, index, offsetOf(offsets, ab, ab + 1, bb + 1))
      const b1 = triangleNormal(position, index, offsetOf(offsets, ab, bb + 1, bb))
      assert.ok(dot(b0, f0) < -.99, `pair ${pairIndex} cell ${i},${j} back triangle 0`)
      assert.ok(dot(b1, f1) < -.99, `pair ${pairIndex} cell ${i},${j} back triangle 1`)
      cells++
    }
  }
  assert.equal(paired, 7854, 'Margin sample paired front/back vertices')
  assert.equal(cells, 6720, 'Margin sample mirrored back cells')
})

// The patches emit vertices in a known contiguous grid order; look triangles
// up by their exact vertex ids so each back triangle can be paired with the
// physical front triangle covered by the same cell.
function triangleOffsets(index) {
  const offsets = new Map()
  for (let offset = 0; offset < index.length; offset += 3) {
    offsets.set(`${index[offset]},${index[offset + 1]},${index[offset + 2]}`, offset)
  }
  return offsets
}

function offsetOf(offsets, a, b, c) {
  const offset = offsets.get(`${a},${b},${c}`)
  assert.notEqual(offset, undefined, `triangle ${a},${b},${c} not found`)
  return offset
}
