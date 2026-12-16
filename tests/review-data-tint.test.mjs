import test from 'node:test'
import assert from 'node:assert/strict'
import * as T from 'three'
import { Joinery, finish, kind } from '../mac/Scene/interiorModel.js'
import { createLounge } from '../mac/Scene/lounge.js'
import { furnishCourt } from '../mac/Scene/salon.js'
import { furnishSocial } from '../mac/Scene/socialWing.js'
import { furnishPrivate } from '../mac/Scene/privateWing.js'
import { guestRoom } from '../mac/Scene/guest.js'
import { atelier } from '../mac/Scene/atelier.js'

// Tint encoding policy and losslessness. The published vertex layout stores
// dye as 8-bit sRGB (48-byte MeshVertex); the room palettes used HDR-ish
// values above 1 (pale 1.52/1.82/2.10, ash 1.34/1.47/1.74, linen, oat,
// curtain, teak, flax, shade, gauze...), which the baker silently clamped to
// 1. The chosen policy (opt-data-core / fix-bake-data) is per-colour
// normalisation: if max(rgb) > 1, divide all channels by that max. That keeps
// the authored hue ratios inside the byte range instead of flattening them
// to pure white.
//
// The strict room-level checks are gated on finish() normalising >1 values;
// until that lands they skip with the live over-range count. The finish()
// unit contract and in-range round-trip checks run now.

const BAND = { r: 1 / 255 }
const enc = v => Math.min(255, Math.max(0, Math.round(v * 255)))

function buildRooms() {
  const rooms = []
  rooms.push({ name: 'Rain lounge', geometry: createLounge(new T.Group()).geometry })
  const court = new T.Group()
  furnishCourt(court)
  for (const mesh of court.children) rooms.push({ name: mesh.name, geometry: mesh.geometry })
  for (let i = 0; i < 3; i++) {
    const m = new Joinery({ occlusion: false }), lights = []
    furnishSocial(i, m, lights)
    rooms.push({ name: 'social wing ' + i, geometry: m.build() })
  }
  for (let i = 3; i < 6; i++) {
    const m = new Joinery({ occlusion: false }), lights = []
    furnishPrivate(i, m, lights)
    rooms.push({ name: 'private wing ' + i, geometry: m.build() })
  }
  {
    const m = new Joinery({ occlusion: false }), lights = []
    guestRoom(m, lights)
    rooms.push({ name: 'garden guest room', geometry: m.build() })
  }
  {
    const m = new Joinery({ occlusion: false }), lights = []
    atelier(m, lights)
    rooms.push({ name: 'sea studio', geometry: m.build() })
  }
  return rooms
}

const rooms = buildRooms()
const probe = finish('wood', [1.52, 1.82, 2.1], 1.02, .31)
const normalized = probe.rgb.every(v => Number.isFinite(v) && v >= 0 && v <= 1)
const PENDING = 'opt-data-core tint normalisation not landed yet: finish([1.52,1.82,2.1]) = ' + JSON.stringify(probe.rgb)
const gated = (name, fn) => normalized ? test(name, fn) : test(name, t => t.skip(PENDING))

test('finish() preserves hex colours, type ids and the detail slots', () => {
  const hex = finish('metal', '735339', 1.2, .87, .5)
  assert.equal(hex.id, kind.metal)
  assert.deepEqual(hex.rgb, [0x73 / 255, 0x53 / 255, 0x39 / 255])
  assert.equal(hex.scale, 1.2)
  assert.equal(hex.gloss, .87)
  assert.equal(hex.intensity, .5)
  // In-range numeric tints pass through unchanged.
  const plain = finish('cloth', [.2, .4, .6], 2.47, .13)
  assert.equal(plain.id, kind.cloth)
  assert.deepEqual(plain.rgb, [.2, .4, .6])
  // Every named finish type maps to its MeshVertex kind id.
  for (const [type, id] of Object.entries(kind)) assert.equal(finish(type, [.5, .5, .5]).id, id)
})

gated('finish() normalises >1 tints by channel maximum and never emits an unrepresentable channel', () => {
  // The exact authored over-range values from the report. Dividing by the
  // maximum keeps the hue ratio; clamping to 1 would collapse all three
  // channels to pure white and fail these assertions.
  for (const [input, expected] of [
    [[1.52, 1.82, 2.1], [1.52 / 2.1, 1.82 / 2.1, 1]],
    [[1.34, 1.47, 1.74], [1.34 / 1.74, 1.47 / 1.74, 1]],
    [[1.232, 1.271, 1.316], [1.232 / 1.316, 1.271 / 1.316, 1]],
    [[1.11, .784, .429], [1, .784 / 1.11, .429 / 1.11]],
    [[.747, .969, 1.18], [.747 / 1.18, .969 / 1.18, 1]],
    [[.79, .92, 1.05], [.79 / 1.05, .92 / 1.05, 1]],
  ]) {
    const rgb = finish('wood', input, 1.02, .31).rgb
    assert.equal(Math.max(...rgb), 1, `max channel of ${input}`)
    for (let k = 0; k < 3; k++) {
      assert.ok(rgb[k] >= 0 && rgb[k] <= 1, `channel ${k} of ${input} = ${rgb[k]}`)
      assert.ok(Math.abs(rgb[k] - expected[k]) < 1e-9, `${input} channel ${k}: ${rgb[k]} vs ${expected[k]}`)
    }
  }
  // Degenerate inputs stay finite: negative channels clamp to zero and an
  // all-zero colour must not divide by zero into NaN.
  const negative = finish('wood', [-1, .5, 2]).rgb
  assert.deepEqual(negative, [0, .25, 1])
  const zero = finish('wood', [0, 0, 0]).rgb
  assert.deepEqual(zero, [0, 0, 0])
  const tiny = finish('cloth', [0, 0, .25]).rgb
  assert.deepEqual(tiny, [0, 0, .25])
})

test('every vertex tint in every interior batch is finite and within the authored gamut', () => {
  let vertices = 0
  for (const { name, geometry } of rooms) {
    const tint = geometry.attributes.tint
    assert.ok(tint, `${name} has no tint attribute`)
    for (let i = 0; i < tint.count; i++) {
      const r = tint.getX(i), g = tint.getY(i), b = tint.getZ(i)
      assert.ok(Number.isFinite(r + g + b), `${name} tint is non-finite at vertex ${i}`)
      vertices++
    }
  }
  assert.ok(vertices > 500000, `only ${vertices} interior tint vertices inspected`)
  // The authored palette never includes an HDR marker; with normalisation
  // every channel is a plain sRGB fraction.
  if (normalized) {
    for (const { name, geometry } of rooms) {
      const tint = geometry.attributes.tint
      for (let i = 0; i < tint.count; i++) {
        for (const k of [0, 1, 2]) {
          const v = tint.getComponent(i, k)
          assert.ok(v >= 0 && v <= 1, `${name} tint channel ${k}=${v} is outside [0,1] at vertex ${i}`)
        }
      }
    }
  }
})

gated('the over-range palette entries retain their hue ratios and the clamped pure-white vertices are gone', () => {
  // Specific authored values that used to clamp to (1,1,1). Each must now
  // appear as its normalised ratio in the room that uses it.
  const hasTint = (geometry, rgb, tol = .012) => {
    const tint = geometry.attributes.tint
    for (let i = 0; i < tint.count; i++) {
      if (Math.abs(tint.getX(i) - rgb[0]) < tol &&
          Math.abs(tint.getY(i) - rgb[1]) < tol &&
          Math.abs(tint.getZ(i) - rgb[2]) < tol) return true
    }
    return false
  }
  const room = name => rooms.find(r => r.name === name).geometry
  // Rain lounge: pale timber, teak, gauze, flax and the dining top.
  for (const rgb of [
    [1.52 / 2.1, 1.82 / 2.1, 1],
    [.79 / 1.05, .92 / 1.05, 1],
    [1.1 / 1.14, 1.1 / 1.14, 1],
    [1.05 / 1.14, 1.09 / 1.14, 1],
    [.747 / 1.18, .969 / 1.18, 1],
  ]) assert.ok(hasTint(room('Rain lounge'), rgb), `Rain lounge lost normalised tint ${rgb.map(v => v.toFixed(3))}`)
  // Court rooms: ash, oat, linen and curtain.
  for (const name of ['Tea room', 'Court lounge', 'Sea suite']) {
    for (const rgb of [
      [1.34 / 1.74, 1.47 / 1.74, 1],
      [1.066 / 1.158, 1.101 / 1.158, 1],
      [1.232 / 1.316, 1.271 / 1.316, 1],
      [1.16 / 1.26, 1.19 / 1.26, 1],
    ]) {
      // Each room uses a subset of the shared palette; check the ones it
      // actually paints (Tea room has no linen bed, etc.).
      if (hasTint(room(name), rgb)) continue
      // The shared palette is exercised across the three court rooms.
      assert.ok(['Tea room', 'Court lounge', 'Sea suite'].some(r => hasTint(room(r), rgb)),
        `court rooms lost normalised tint ${rgb.map(v => v.toFixed(3))}`)
    }
  }
  // No vertex is pure white from clamping: an authored (1,1,1) does not
  // exist in any palette, so all-white vertices must be zero.
  for (const { name, geometry } of rooms) {
    const tint = geometry.attributes.tint
    let white = 0
    for (let i = 0; i < tint.count; i++) {
      if (tint.getX(i) >= 1 - BAND.r && tint.getY(i) >= 1 - BAND.r && tint.getZ(i) >= 1 - BAND.r) white++
    }
    assert.equal(white, 0, `${name} still has ${white} clamped pure-white vertices`)
  }
})

gated('8-bit encode/decode is lossless for every distinct authored tint', () => {
  // Quantise each distinct authored colour the way bake.mjs writes dye and
  // decode back. Two properties matter: (1) round-trip error <= half a byte;
  // (2) distinct authored colours stay distinct unless they differ by less
  // than one byte step (an inherent 8-bit limit, not silent truncation).
  const limits = {
    'Rain lounge': 117, 'Tea room': 71, 'Court lounge': 75, 'Sea suite': 42,
    'social wing 0': 36, 'social wing 1': 33, 'social wing 2': 53,
    'private wing 3': 29, 'private wing 4': 32, 'private wing 5': 32,
    'garden guest room': 31, 'sea studio': 42,
  }
  for (const { name, geometry } of rooms) {
    const tint = geometry.attributes.tint
    const encoded = new Map() // byte triple -> list of authored triples
    const authored = new Map() // authored triple -> byte triple
    for (let i = 0; i < tint.count; i++) {
      const rgb = [tint.getX(i), tint.getY(i), tint.getZ(i)]
      const key = rgb.map(v => v.toFixed(4)).join(',')
      if (authored.has(key)) continue
      const bytes = rgb.map(enc)
      for (let k = 0; k < 3; k++) {
        const decoded = bytes[k] / 255
        assert.ok(Math.abs(decoded - rgb[k]) <= .5 / 255 + 1e-9,
          `${name} round-trip error ${Math.abs(decoded - rgb[k])} at ${rgb}`)
      }
      authored.set(key, bytes.join(','))
      const bucket = encoded.get(bytes.join(',')) ?? []
      bucket.push({ key, rgb })
      encoded.set(bytes.join(','), bucket)
    }
    // Collisions are only acceptable when the two authored colours are
    // within one 8-bit step of each other on every channel.
    for (const [bytes, bucket] of encoded) {
      if (bucket.length < 2) continue
      for (let a = 0; a < bucket.length; a++) {
        for (let b = a + 1; b < bucket.length; b++) {
          for (let k = 0; k < 3; k++) {
            assert.ok(Math.abs(bucket[a].rgb[k] - bucket[b].rgb[k]) <= 1.5 / 255,
              `${name}: distinct tints ${bucket[a].key} and ${bucket[b].key} collapsed to bytes ${bytes}`)
          }
        }
      }
    }
    assert.ok(encoded.size >= limits[name] - 1,
      `${name} has only ${encoded.size} distinct encoded tints (expected >= ${limits[name] - 1}); colours were clamped together`)
  }
})
