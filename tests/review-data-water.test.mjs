import test from 'node:test'
import assert from 'node:assert/strict'
import { microField } from '../mac/Scene/swell.js'
import { humidityField } from '../mac/Scene/clouds.js'
import { shelfGeometry } from '../mac/Models/Shelf.js'

// Data contracts for the sea, wind and cloud fields consumed by the native
// shaders. The existing tests pin the 144² wind field and the shelf centre
// column; this file checks the 384² field that is actually shipped, its
// periodic seams, the cloud volume distribution and every shelf column.

const centre = values => {
  let mean = 0
  for (const v of values) mean += v
  mean /= values.length
  let variance = 0
  for (const v of values) variance += (v - mean) ** 2
  return { mean, std: Math.sqrt(variance / values.length) }
}

test('the shipped 384² wind spectrum keeps its four channel roles and amplitude band', () => {
  const n = 384
  const field = microField(n)
  assert.equal(field.image.width, n)
  assert.equal(field.image.height, n)
  const data = field.image.data
  assert.equal(data.length, n * n * 4)
  assert.ok(data instanceof Uint8Array)
  // Repeatable: two calls must produce byte-identical fields.
  assert.deepEqual(microField(n).image.data, data)

  const channels = [0, 1, 2, 3].map(k => {
    const values = new Uint8Array(n * n)
    for (let i = 0; i < n * n; i++) values[i] = data[4 * i + k]
    return { ...centre(values), distinct: new Set(values).size, sample: values }
  })
  // RG are matched signed slopes centred on the 128 midpoint.
  for (const k of [0, 1]) {
    assert.ok(Math.abs(channels[k].mean - 127.5) < 2, `channel ${k} mean ${channels[k].mean.toFixed(2)}`)
  }
  // Golden bands calibrated on the 384² field. Compressing the 61-mode
  // spectrum (the old 103 -> 55 regression) raises R/G std to 42.2 / 48.7
  // and leaves the 144² test's old min..max check green, so the band is
  // the guard that actually notices lost short-wave amplitude.
  assert.ok(channels[0].std > 34.5 && channels[0].std < 41, `R std ${channels[0].std.toFixed(2)}`)
  assert.ok(channels[1].std > 39.5 && channels[1].std < 47, `G std ${channels[1].std.toFixed(2)}`)
  // BA are one-sided foam masks: B is the 12-cell scale, A the 29-cell
  // scale, so B must stay substantially below the midpoint and below A.
  for (const k of [2, 3]) {
    assert.ok(channels[k].mean < 110, `foam channel ${k} mean ${channels[k].mean.toFixed(2)}`)
    assert.ok(channels[k].distinct > 150, `foam channel ${k} lost its gradient`)
  }
  assert.ok(channels[2].mean < channels[3].mean - 10,
    'B (12-cell) and A (29-cell) foam scales look swapped')
  for (const k of [0, 1, 2, 3]) {
    assert.ok(channels[k].std > 30, `channel ${k} is nearly flat (std ${channels[k].std.toFixed(2)})`)
    assert.ok(channels[k].distinct >= 200, `channel ${k} uses only ${channels[k].distinct} levels`)
  }
})

test('the wind spectrum tiles across both seams without a boundary discontinuity', () => {
  const n = 384, data = microField(n).image.data
  for (let k = 0; k < 4; k++) {
    let wrapX = 0, wrapY = 0, innerX = 0, innerY = 0
    let maxWrapX = 0, maxWrapY = 0, maxInnerX = 0, maxInnerY = 0
    for (let y = 0; y < n; y++) {
      const w = Math.abs(data[(y * n) * 4 + k] - data[(y * n + n - 1) * 4 + k])
      wrapX += w; maxWrapX = Math.max(maxWrapX, w)
      for (let x = 0; x < n - 1; x++) {
        const d = Math.abs(data[(y * n + x) * 4 + k] - data[(y * n + x + 1) * 4 + k])
        innerX += d; maxInnerX = Math.max(maxInnerX, d)
      }
    }
    for (let x = 0; x < n; x++) {
      const w = Math.abs(data[x * 4 + k] - data[((n - 1) * n + x) * 4 + k])
      wrapY += w; maxWrapY = Math.max(maxWrapY, w)
      for (let y = 0; y < n - 1; y++) {
        const d = Math.abs(data[(y * n + x) * 4 + k] - data[((y + 1) * n + x) * 4 + k])
        innerY += d; maxInnerY = Math.max(maxInnerY, d)
      }
    }
    const meanWrapX = wrapX / n, meanInnerX = innerX / (n * (n - 1))
    const meanWrapY = wrapY / n, meanInnerY = innerY / (n * (n - 1))
    // A periodic field has the same step statistics across the seam as in
    // its interior. A clamped/non-wrapping generator shows a large jump at
    // x=383 -> 0 or y=383 -> 0 that exceeds every interior step.
    assert.ok(meanWrapX <= 1.5 * meanInnerX + 1, `x seam step ${meanWrapX.toFixed(2)} vs interior ${meanInnerX.toFixed(2)}`)
    assert.ok(meanWrapY <= 1.5 * meanInnerY + 1, `y seam step ${meanWrapY.toFixed(2)} vs interior ${meanInnerY.toFixed(2)}`)
    assert.ok(maxWrapX <= maxInnerX, `x seam jump ${maxWrapX} exceeds interior max ${maxInnerX}`)
    assert.ok(maxWrapY <= maxInnerY, `y seam jump ${maxWrapY} exceeds interior max ${maxInnerY}`)
  }
})

test('the cloud humidity volume is smooth, repeatable and periodic', () => {
  const held = humidityField()
  const { data, width, height, depth } = held.image
  assert.deepEqual([width, height, depth], [96, 96, 96])
  assert.equal(data.length, width * height * depth)
  assert.ok(data instanceof Uint8Array)
  assert.deepEqual(data, humidityField().image.data)
  const stats = centre(data)
  // Baseline distribution; a flattened or saturated volume falls out of
  // the band even while it still uses many distinct byte values.
  assert.ok(stats.mean > 110 && stats.mean < 123, `humidity mean ${stats.mean.toFixed(2)}`)
  assert.ok(stats.std > 44 && stats.std < 55, `humidity std ${stats.std.toFixed(2)}`)
  assert.equal(new Set(data).size, 256, 'humidity should span the byte range')
  // Periodic in x: the wrap step is no worse than an interior step.
  let wrap = 0, inner = 0, maxWrap = 0, maxInner = 0
  for (let z = 0; z < depth; z++) {
    for (let y = 0; y < height; y++) {
      const base = (z * height + y) * width
      const w = Math.abs(data[base] - data[base + width - 1])
      wrap += w; maxWrap = Math.max(maxWrap, w)
      for (let x = 0; x < width - 1; x++) {
        const d = Math.abs(data[base + x] - data[base + x + 1])
        inner += d; maxInner = Math.max(maxInner, d)
      }
    }
  }
  const meanWrap = wrap / (depth * height), meanInner = inner / (depth * height * (width - 1))
  assert.ok(meanWrap <= 1.5 * meanInner + 1, `humidity seam ${meanWrap.toFixed(2)} vs interior ${meanInner.toFixed(2)}`)
  assert.ok(maxWrap <= maxInner + 2, `humidity seam jump ${maxWrap} exceeds interior ${maxInner}`)
  // Smoothness: the trilinear field cannot jump wildly between neighbours.
  assert.ok(meanInner > 2 && meanInner < 12, `humidity interior step ${meanInner.toFixed(2)}`)
})

test('every shelf column lies on the sea plane and follows the authored radial profile', () => {
  const geometry = shelfGeometry()
  const position = geometry.attributes.position
  const { widthSegments: cols, heightSegments: rows } = geometry.parameters
  assert.equal(position.count, (cols + 1) * (rows + 1))
  assert.equal(geometry.index.count, cols * rows * 6)
  assert.ok(geometry.index.array.every(v => v < position.count), 'shelf index outside the vertex buffer')

  // The old test only sampled the centre column, so a broken outer column
  // went unnoticed. Check all 593 columns and their ring spacing.
  for (let i = 0; i <= cols; i++) {
    const azimuth = (i / cols - .5) * 3.134
    let previous = Infinity
    for (let j = 0; j <= rows; j++) {
      const index = j * (cols + 1) + i
      const x = position.getX(index), y = position.getY(index), z = position.getZ(index)
      assert.ok(Number.isFinite(x + y + z), `shelf vertex ${index} is not finite`)
      assert.equal(y, -26, `shelf vertex ${index} left the sea plane (y=${y})`)
      const radius = Math.hypot(1 - x, z - 7)
      // Outward-to-inward rows: the radius shrinks strictly with j.
      assert.ok(radius < previous, `shelf row spacing at column ${i} row ${j} is not monotone`)
      previous = radius
      const ex = 1 - radius * Math.cos(azimuth), ez = 7 + radius * Math.sin(azimuth)
      assert.ok(Math.abs(x - ex) < 2e-3 && Math.abs(z - ez) < 2e-3,
        `shelf column ${i} row ${j} does not follow the radial profile`)
    }
    // Outer ring reaches the horizon, inner ring stays off the breakers.
    const first = j => Math.hypot(1 - position.getX(j * (cols + 1) + i), position.getZ(j * (cols + 1) + i) - 7)
    assert.ok(first(0) > 940 && first(0) < 950, `shelf outer ring at column ${i} is ${first(0).toFixed(1)} m`)
    assert.ok(first(rows) > 23 && first(rows) < 24, `shelf inner ring at column ${i} is ${first(rows).toFixed(1)} m`)
  }
  // The bounding volumes are padded by 8 m for culling and cover the patch.
  assert.ok(geometry.boundingBox.min.x < -940 && geometry.boundingBox.max.z > 950)
  assert.ok(geometry.boundingBox.min.y <= -26 && geometry.boundingBox.max.y >= -26)
  assert.ok(geometry.boundingSphere.radius > 940)
})
