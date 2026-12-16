import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, existsSync, openSync, readSync, closeSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import * as T from 'three'
import { estate } from '../mac/Scene/estate.js'
import { gallery } from '../mac/Models/Gallery.js'
import { kind } from '../mac/Scene/interiorModel.js'

// Read-only checks for the museum hanging data. The atlas pixels themselves
// are not decoded here (Gallery.png is 45 MB and there is no image decoder in
// the JS toolchain); the checks below pin the printed metadata, the shader
// rectangle table and the art vertices that actually reach the bakery. A
// pixel-level comparison belongs in an opt-in /tmp script.

const root = fileURLToPath(new URL('../', import.meta.url))
const read = path => readFileSync(root + path, 'utf8')
const ATLAS = { width: 6144, height: 4608, pad: 32 }

function atlasRectsFromMarkdown() {
  const md = read('mac/Resources/Gallery.md')
  const rects = new Map()
  for (const match of md.matchAll(/^\|\s*(\d+)\s*\|\s*\d+,\s*\d+,\s*\d+,\s*\d+\s*\|\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+)\s*\|/gm)) {
    rects.set(Number(match[1]), match.slice(2, 6).map(Number))
  }
  return { md, rects }
}

function atlasRectsFromShader() {
  const shader = read('mac/Shaders/Gallery.metal')
  return {
    shader,
    rects: [...shader.matchAll(/ushort4\(\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+)\s*\)/g)].map(m =>
      m.slice(1, 5).map(Number))
  }
}

function hangingTable() {
  // The table is a literal map; evaluating it only reads the authored data and
  // keeps this test independent of how the mesh is assembled.
  const source = read('mac/Models/Gallery.js')
  const literal = source.match(/const hangings = (\{[\s\S]*?\n\})/)?.[1]
  assert.ok(literal, 'Gallery.js no longer contains the hangings table')
  return Function('"use strict";return (' + literal + ')')()
}

test('Gallery.md and Gallery.metal describe the same 23 in-bounds atlas rectangles', () => {
  const { md, rects: mdRects } = atlasRectsFromMarkdown()
  const { shader, rects } = atlasRectsFromShader()
  assert.equal(rects.length, 23)
  assert.equal(mdRects.size, 23)
  assert.deepEqual([...mdRects.keys()].sort((a, b) => a - b), [...Array(23).keys()])
  for (let id = 0; id < 23; id++) {
    assert.deepEqual(rects[id], mdRects.get(id), `atlas rectangle ${id} drifted between Gallery.md and Gallery.metal`)
    const [x, y, w, h] = rects[id]
    // The picture rectangle excludes the 32 px replicated edge band, so the
    // band must still fit inside the atlas on all four sides.
    assert.ok(x >= ATLAS.pad && y >= ATLAS.pad && x + w <= ATLAS.width - ATLAS.pad && y + h <= ATLAS.height - ATLAS.pad,
      `atlas rectangle ${id} leaves the 32 px edge band: ${x},${y},${w},${h}`)
    // Every rectangle is mip-aligned and at least two texels wide at the
    // coarsest sampled mip (lod_clamp 5 -> 1/32 of the picture).
    for (const value of [x, y, w, h]) assert.equal(value % 32, 0, `atlas rectangle ${id} is not 32 px aligned`)
    assert.ok(w >= 64 && h >= 64, `atlas rectangle ${id} is too small for mip 5`)
  }
  // The shader clamps painting ids to 0..22; every table entry must be used.
  assert.match(shader, /museumPrints\[uint\(clamp\(round\(fx\),0\.f,22\.f\)\)\]/)
  assert.match(shader, /float2\(6144\.f,4608\.f\)/)
})

test('atlas rectangles have a 64 px guard gap and never overlap', () => {
  const { rects } = atlasRectsFromShader()
  for (let a = 0; a < rects.length; a++) {
    for (let b = a + 1; b < rects.length; b++) {
      const [x1, y1, w1, h1] = rects[a], [x2, y2, w2, h2] = rects[b]
      const dx = Math.max(x1 - (x2 + w2), x2 - (x1 + w1), 0)
      const dy = Math.max(y1 - (y2 + h2), y2 - (y1 + h1), 0)
      const gap = Math.max(dx, dy)
      // 32 px replicated padding on each side, plus 32 px of spare atlas
      // space, keeps bilinear/mip footprints of neighbouring prints apart.
      assert.ok(gap >= 64, `atlas rectangles ${a} and ${b} are only ${gap} px apart`)
    }
  }
})

test('the authored table has 23 prints and 33 panels with stable framing', () => {
  const table = hangingTable()
  const records = []
  for (const [room, prints] of Object.entries(table)) {
    for (const [series, id, ...panels] of prints) records.push({ room, series, id, panels })
  }
  // 23 museum works in 9 rooms: 16 single panels + 4 diptychs and 3 triptychs.
  assert.equal(Object.keys(table).length, 9)
  assert.equal(records.length, 23)
  assert.deepEqual(records.map(r => r.id).sort((a, b) => a - b), [...Array(23).keys()])
  const panels = records.flatMap(r => r.panels)
  assert.equal(panels.length, 33)
  assert.equal(records.filter(r => r.panels.length === 2).length, 4)
  assert.equal(records.filter(r => r.panels.length === 3).length, 3)
  assert.equal(records.filter(r => r.panels.length === 1).length, 16)
  // Panel tints are packed 0xRRGGBB and must be opaque 24-bit colours.
  for (const value of panels) {
    assert.ok(Number.isInteger(value) && value >= 0 && value <= 0xffffff, 'invalid panel tint 0x' + value.toString(16))
  }
  assert.equal(new Set(panels).size, 33, 'each of the 33 panels needs its own mean tint')
  // Museum.md numbering and room assignment must agree with the table.
  const md = read('mac/Resources/Gallery.md')
  for (const record of records) {
    assert.ok(md.includes(`| ${record.id} |`), `Gallery.md is missing print ${record.id}`)
  }
})

test('the baked art mesh carries 132 panel vertices, 33 tints and UVs inside the print', () => {
  const table = hangingTable()
  const palette = new Map()
  for (const prints of Object.values(table)) {
    for (const [, id, ...panels] of prints) {
      for (const rgb of panels) palette.set(rgb, (palette.get(rgb) || 0) + 4)
    }
  }
  const scene = new T.Scene(), U = { lamps: { value: [] } }
  estate(scene, U)
  gallery(scene, U)
  const rooms = Object.keys(table)
  const idCount = new Map(), tintCount = new Map()
  let vertices = 0
  for (const room of rooms) {
    const mesh = scene.getObjectByName(room)
    assert.ok(mesh?.geometry, `estate() did not build room ${room}`)
    const { detail, tint, uv } = mesh.geometry.attributes
    for (let i = 0; i < detail.count; i++) {
      if (detail.getX(i) !== kind.art) continue
      vertices++
      const id = detail.getZ(i)
      idCount.set(id, (idCount.get(id) || 0) + 1)
      assert.ok(Number.isInteger(id) && id >= 0 && id <= 22, `art vertex with invalid painting id ${id} in ${room}`)
      const rgb = [tint.getX(i), tint.getY(i), tint.getZ(i)].map(v => Math.round(v * 255))
      for (const v of rgb) assert.ok(v >= 0 && v <= 255 && Number.isFinite(v), 'tint channel out of range')
      const key = rgb.join(',')
      tintCount.set(key, (tintCount.get(key) || 0) + 1)
      // Every panel vertex is assigned UVs inside its own print.
      assert.ok(uv.getX(i) >= -1e-6 && uv.getX(i) <= 1 + 1e-6 && uv.getY(i) >= -1e-6 && uv.getY(i) <= 1 + 1e-6,
        `art UV outside [0,1] in ${room}`)
    }
  }
  assert.equal(vertices, 33 * 4, 'expected 4 corner vertices per panel')
  assert.equal(idCount.size, 23)
  for (const [id, count] of idCount) {
    const record = Object.values(table).flat().find(([, recordId]) => recordId === id)
    assert.ok(record, `painting ${id} has no authored record`)
    const panels = record.length - 2 // [series, id, ...panel colours]
    assert.equal(count, panels * 4, `painting ${id} has ${count} vertices, expected ${panels * 4}`)
  }
  // Each authored panel colour appears on exactly its four corners. A colour
  // collapsing into another (clamp/truncate) would show up as a count != 4.
  assert.equal(tintCount.size, 33, '33 panels must keep 33 distinct tints')
  for (const [rgb, count] of palette) {
    const key = [rgb >> 16, (rgb >> 8) & 255, rgb & 255].join(',')
    assert.equal(tintCount.get(key), count, `palette colour 0x${rgb.toString(16)} lost or merged`)
  }
})

test('the shipped atlas header matches the rectangle coordinate space', () => {
  const png = root + 'mac/Resources/Gallery.png'
  if (!existsSync(png)) return // assets are optional in a source-only checkout
  // Read only the PNG signature and IHDR instead of loading 45 MB of pixels.
  const header = Buffer.alloc(33)
  const fd = openSync(png, 'r')
  try { assert.equal(readSync(fd, header, 0, 33, 0), 33) } finally { closeSync(fd) }
  assert.equal(header.subarray(0, 8).toString('hex'), '89504e470d0a1a0a', 'Gallery.png is not a PNG')
  assert.equal(header.subarray(12, 16).toString('ascii'), 'IHDR')
  const width = header.readUInt32BE(16), height = header.readUInt32BE(20)
  assert.deepEqual([width, height], [ATLAS.width, ATLAS.height], 'Gallery.png dimensions disagree with Gallery.metal')
  // sRGB PNG (colour type 2 RGB or 6 RGBA); the shader samples it as sRGB.
  assert.ok([2, 6].includes(header[25]), 'Gallery.png is not an RGB/RGBA image')
})
