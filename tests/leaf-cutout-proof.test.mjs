import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'

// The foliage raster split relies on one invariant: every fragment discard in
// the shared shader library is compiled out when cutoutsEnabled is false. The
// safe foliage pass is then pure opaque shading and can use hidden-surface
// removal, while the cut pass keeps the original cutouts. These source guards
// make a future discard added without the guard fail here before a release.
const root = new URL('../mac/', import.meta.url)
const read = path => readFileSync(new URL(path, root), 'utf8')
const shaders = readdirSync(new URL('Shaders/', root)).filter(name => name.endsWith('.metal'))

test('every shader discard is guarded by the cutouts function constant', () => {
  const shared = read('Shaders/Shared.metal')
  assert.match(shared, /constant bool cutoutsEnabled \[\[function_constant\(0\)\]\];/)
  let found = 0
  for (const file of shaders) {
    const lines = read(`Shaders/${file}`).split('\n')
    for (let i = 0; i < lines.length; i++) {
      if (!lines[i].includes('discard_fragment();')) continue
      found++
      const window = lines.slice(Math.max(0, i - 3), i + 1).join('\n')
      assert.match(window, /cutoutsEnabled/,
        `${file}:${i + 1} discards without the cutoutsEnabled guard`)
    }
  }
  assert.ok(found >= 6, `expected the known cutout sites, found ${found}`)
})

test('foliage raster has disjoint safe and cut vertex passes', () => {
  const pipeline = read('Shaders/Pipeline.metal')
  for (const name of ['geometryLeafSafe', 'geometryLeafCut']) {
    assert.match(pipeline, new RegExp(`vertex VertexOut ${name}\\(`), `missing ${name}`)
    assert.match(pipeline, new RegExp(`${name}\\([\\s\\S]{0,400}?leafRisk\\[idx\\]`),
      `${name} must read the per-vertex cutout proof`)
  }
  assert.match(pipeline, /if\(leafRisk\[idx\]!=0u\)return culledVertex\(\);/)
  assert.match(pipeline, /if\(leafRisk\[idx\]==0u\)return culledVertex\(\);/)

  const renderer = read('Sources/Renderer.swift')
  assert.match(renderer, /paintLeafSafe=try leafPipeline\("geometryLeafSafe",try paintFunction\(cutouts:false\)\)/)
  assert.match(renderer, /paintLeafCut=try leafPipeline\("geometryLeafCut",try paintFunction\(cutouts:true\)\)/)
  assert.match(renderer, /e\.setVertexBuffer\(world\.forest\.leafRisk,offset:0,index:4\)/)
  assert.match(renderer, /world\.forest\.draw\(e,world\.indices,safe:paintLeafSafe,cut:paintLeafCut\)/)

  const forest = read('Sources/Forest.swift')
  assert.match(forest, /func draw\([\s\S]*?safe:MTLRenderPipelineState,cut:MTLRenderPipelineState\)/)
  assert.match(read('Sources/ForestStill.swift'), /safe:MTLRenderPipelineState,cut:MTLRenderPipelineState/)
})

test('bake exports the cutout proof and keeps the shader risk rules in sync', () => {
  const bake = read('Tools/bake.mjs')
  assert.match(bake, /function leafCutoutProof\(/)
  assert.match(bake, /write\('leafcut\.bin'/)
  assert.match(bake, /\{file:'leafcut\.bin',bytes:nv,safeTriangles:leafSafeTriangles,cutTriangles:leafCutTriangles\}/)
  assert.match(read('Sources/World.swift'), /path\.appendingPathComponent\("leafcut\.bin"\)/)
  // Species/layer/age threshold mirrors: k=5 holes, k=1..4 age tears, layer-0
  // atlas alpha, and the family-5 grove openings.
  assert.match(bake, /family===5/)
  assert.match(bake, /\{risk:new Uint8Array\(n\)\.fill\(1\),safe:0,cut:ib\.length\/3\}/)
  assert.match(bake, /k===5\|\|\(k>0&&k<6&&age\/255>\.71\)\|\|\(k<=3&&layer===0\)/)
})
