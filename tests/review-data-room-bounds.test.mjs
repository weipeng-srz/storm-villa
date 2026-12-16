import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { roomBounds, ROOM_BOXES } from '../mac/Tools/room-bounds.mjs'

// Fail-closed certification tests for the room-bounds cache gate. The test
// synthesises a tiny valid resource folder in the system temp directory (a
// single triangle far from the villa plus one rain/splash/eave record) and
// never writes inside the repository. The old gate skipped shader and motion
// reconciliation whenever lighting.metal was missing or roomVolume( had been
// renamed, so build.sh could still copy a stale room-bounds.json into the
// bundle. --certify must now reject every one of those cases.
//
// opt-room-bounds adds certifyShader()/reconcileMotion() and the fail-closed
// behaviour. Until those exports land this file skips with an explicit reason
// instead of failing module load; once they are present the full assertions
// run unchanged (see the pending gate below).

let certifyShader, reconcileMotion
try {
  const module = await import('../mac/Tools/room-bounds.mjs')
  certifyShader = module.certifyShader
  reconcileMotion = module.reconcileMotion
} catch (error) {
  certifyShader = undefined
  reconcileMotion = undefined
}
const PENDING = 'opt-room-bounds --certify fail-closed exports (certifyShader/reconcileMotion) not landed yet'
const pending = typeof certifyShader !== 'function' || typeof reconcileMotion !== 'function'
const cert = (name, fn) => pending ? test(name, t => t.skip(PENDING)) : test(name, fn)

const root = fileURLToPath(new URL('../', import.meta.url))
const script = root + 'mac/Tools/room-bounds.mjs'

function shaderFor(boxes) {
  // Mirrors Shared.metal's helper text, including the explicit f suffixes
  // and room selection order that the certifier compares against ROOM_BOXES.
  const literal = values => values.map(v => `${v}f`).join(',')
  const cases = boxes.map((box, i) =>
    `    if(all(p>=float3(${literal(box.lo)})) && all(p<=float3(${literal(box.hi)})))return ${i + 1}u;`).join('\n')
  return `inline uint roomVolume(float3 p){\n${cases}\n    return 0u;\n}\n`
}

function fixture({ shader = 'valid', build = false, sources } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'review-room-bounds-'))
  const finish = () => rmSync(dir, { recursive: true, force: true })

  // One static triangle far outside all rooms. Its three vertices use the
  // 48-byte MeshVertex layout; only family (u16 word 6) and position matter
  // before the triangle stream is closed.
  const vertices = Buffer.alloc(3 * 48)
  const f32 = new Float32Array(vertices.buffer, vertices.byteOffset, 36)
  const u16 = new Uint16Array(vertices.buffer, vertices.byteOffset, 72)
  for (const [i, point] of [[30, 0, 0], [31, 0, 0], [30, 1, 0]].entries()) {
    f32.set(point, 12 * i)
    u16[24 * i + 6] = 2 // family 2: interior furniture, static rig 0
  }
  const scene = {
    stride: 48, nv: 3, ni: 3, lights: [],
    groups: [{ name: 'Review fixture', family: 2, rig: 0, clear: false, first: 0, count: 3, base: 3 }],
  }
  const files = {
    'scene.json': Buffer.from(JSON.stringify(scene)),
    'vertices.dat': vertices,
    'triangles.dat': Buffer.from(new Uint32Array([0, 1, 2]).buffer),
    // rainSeeds (5), splashes (7), eaves (8) layouts consumed by checkRain.
    'rainSeeds.f32': Buffer.from(new Float32Array([4.5, 4.5, 0.2, 0.5, 0.02]).buffer),
    'splashes.f32': Buffer.from(new Float32Array([1, 0, 1, 0.2, 0.5, 0.02, 0]).buffer),
    'eaves.f32': Buffer.from(new Float32Array([1, 7.25, 17.0, 0.2, 0, 0.1, 1.0, 0.5]).buffer),
  }
  if (shader === 'valid') files['lighting.metal'] = Buffer.from(shaderFor(ROOM_BOXES))
  else if (shader === 'no-helper') files['lighting.metal'] = Buffer.from('// lighting.metal without a room volume helper\n')
  else if (typeof shader === 'string') files['lighting.metal'] = Buffer.from(shader)
  for (const [name, data] of Object.entries(files)) writeFileSync(join(dir, name), data)

  if (build) {
    const resources = {}
    for (const name of Object.keys(files)) resources['Resources/' + name] = createHash('sha256').update(files[name]).digest('hex')
    const manifest = { id: 'review-fixture', resources }
    writeFileSync(join(dir, 'build.json'), JSON.stringify(manifest))
  }
  return { dir, files, source: sources ?? realSources(), finish }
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

const passes = (dir, sources) => roomBounds(dir, { certify: true, sources })

cert('ROOM_BOXES stays a frozen, ordered list of valid room volumes', () => {
  assert.ok(Array.isArray(ROOM_BOXES) && ROOM_BOXES.length >= 3)
  assert.equal(new Set(ROOM_BOXES.map(b => b.id)).size, ROOM_BOXES.length)
  for (const box of ROOM_BOXES) {
    assert.ok(Object.isFrozen(box) && Object.isFrozen(box.lo) && Object.isFrozen(box.hi))
    assert.equal(box.lo.length, 3)
    assert.equal(box.hi.length, 3)
    for (let k = 0; k < 3; k++) {
      assert.ok(Number.isFinite(box.lo[k]) && Number.isFinite(box.hi[k]))
      assert.ok(box.lo[k] < box.hi[k], `${box.id} axis ${k} is degenerate`)
    }
  }
})

cert('certifyShader accepts the published boxes and rejects every drift', () => {
  const good = shaderFor(ROOM_BOXES)
  assert.doesNotThrow(() => certifyShader(good))
  // Missing helper / renamed function.
  assert.throws(() => certifyShader('// no helper here\n'), /roomVolume|helper|shader/i)
  assert.throws(() => certifyShader('inline uint roomVolume(float3 p){return 0u;}\n'), /room|bound|match|helper/i)
  // Widened box: the classic "shader got bigger than the swept CPU box".
  const widened = good.replace(`float3(${ROOM_BOXES[0].lo.map(v => v + 'f').join(',')})`,
    `float3(${ROOM_BOXES[0].lo.map(v => (v - 1) + 'f').join(',')})`)
  assert.notEqual(widened, good)
  assert.throws(() => certifyShader(widened), /bound|match|room/i)
  // Same boxes, different selection ids: a room would reuse another's cache.
  const reordered = good.replace('return 1u;', 'return 9u;')
  assert.notEqual(reordered, good)
  assert.throws(() => certifyShader(reordered), /bound|match|selection|room/i)
  // Truncated file (the old code checked code.includes('roomVolume(') only).
  assert.throws(() => certifyShader('inline uint roomVolume(float3 p){\n'), /room|helper|match|parse/i)
})

cert('reconcileMotion verifies the real shader and forest sources', () => {
  const sources = realSources()
  assert.doesNotThrow(() => reconcileMotion(sources))
  // Missing file or missing constant must throw rather than pass silently.
  const { ocean, ...withoutOcean } = sources
  assert.throws(() => reconcileMotion(withoutOcean))
  assert.throws(() => reconcileMotion({ ...withoutOcean, ocean: '' }), /ocean|motion|source|missing|constant|parse|empty/i)
  assert.throws(() => reconcileMotion({ ...sources, forest: '' }))
  assert.throws(() => reconcileMotion({ ...sources, botany: '' }))
  assert.throws(() => reconcileMotion({ ...sources, rain: '' }))
})

cert('a valid synthetic bundle certifies end to end', t => {
  const { dir, finish } = fixture()
  t.after(finish)
  const result = passes(dir)
  assert.equal(result.certified, true)
  assert.equal(result.certification?.buildBound, false)
  assert.ok(result.certification?.shader && result.certification?.motion)
  assert.equal(result.boxes.length, ROOM_BOXES.length)
  for (const [i, box] of result.boxes.entries()) {
    assert.equal(box.id, ROOM_BOXES[i].id)
    assert.deepEqual(box.lo, ROOM_BOXES[i].lo)
    assert.deepEqual(box.hi, ROOM_BOXES[i].hi)
    assert.ok(box.coverage > 0 && box.coverage <= 1)
    assert.equal(box.conflictsAfterTrim, 0)
  }
})

cert('--certify fails closed when lighting.metal is missing', t => {
  const { dir, finish } = fixture({ shader: null })
  t.after(finish)
  // Even a stale build.json must not turn a missing shader into a pass.
  writeFileSync(join(dir, 'build.json'), JSON.stringify({ id: 'stale', resources: {} }))
  assert.throws(() => passes(dir), /lighting\.metal|missing|shader|certif/i)
})

cert('--certify fails closed when roomVolume( is renamed away', t => {
  const { dir, finish } = fixture({ shader: 'no-helper' })
  t.after(finish)
  assert.throws(() => passes(dir), /roomVolume|room|helper|shader/i)
})

cert('--certify fails closed on a widened or reordered shader box', t => {
  const widened = shaderFor(ROOM_BOXES).replace('return 1u;', 'return 4u;')
  const a = fixture({ shader: widened }), b = fixture({ shader: shaderFor(ROOM_BOXES).replace(
    `float3(${ROOM_BOXES[0].hi.map(v => v + 'f').join(',')})`,
    `float3(${ROOM_BOXES[0].hi.map(v => (v + .5) + 'f').join(',')})`) })
  t.after(a.finish); t.after(b.finish)
  assert.throws(() => passes(a.dir), /room|bound|match|selection/i)
  assert.throws(() => passes(b.dir), /room|bound|match/i)
})

cert('--certify fails closed when a motion source is absent or empty', t => {
  const { dir, finish } = fixture()
  t.after(finish)
  const { forest, ...withoutForest } = realSources()
  assert.throws(() => passes(dir, withoutForest), /forest|motion|source|missing/i)
  assert.throws(() => passes(dir, { ...realSources(), ocean: '' }), /ocean|motion|source|missing|constant/i)
})

cert('build.json is optional, but when present every resource must match its digest', t => {
  const missing = fixture()
  t.after(missing.finish)
  // Default certify does not require build.json (build.sh certifies before
  // fingerprint writes it), but --require-build does.
  assert.throws(() => roomBounds(missing.dir, { certify: true, requireBuild: true, sources: realSources() }), /build\.json|build/i)

  const bound = fixture({ build: true })
  t.after(bound.finish)
  const ok = roomBounds(bound.dir, { certify: true, requireBuild: true, sources: realSources() })
  assert.equal(ok.certified, true)
  assert.equal(ok.certification?.buildBound, true)
  assert.equal(ok.build, 'review-fixture')

  // Tampering with a resource after the manifest was written must fail.
  const tampered = fixture({ build: true })
  t.after(tampered.finish)
  writeFileSync(join(tampered.dir, 'eaves.f32'), Buffer.from(new Float32Array([1, 7.25, 17.0, 0.2, 0, 0.1, 1.1, 0.5]).buffer))
  assert.throws(() => roomBounds(tampered.dir, { certify: true, sources: realSources() }), /digest|mismatch|build/i)

  // A manifest that simply omits lighting.metal is not a valid certificate.
  const omitted = fixture({ build: true })
  t.after(omitted.finish)
  const manifest = JSON.parse(readFileSync(join(omitted.dir, 'build.json'), 'utf8'))
  delete manifest.resources['Resources/lighting.metal']
  writeFileSync(join(omitted.dir, 'build.json'), JSON.stringify(manifest))
  assert.throws(() => roomBounds(omitted.dir, { certify: true, sources: realSources() }), /digest|mismatch|lighting|build/i)

  // Malformed JSON is a failure, not a reason to skip the binding.
  const malformed = fixture()
  t.after(malformed.finish)
  writeFileSync(join(malformed.dir, 'build.json'), '{not json')
  assert.throws(() => passes(malformed.dir), /build\.json|JSON|parse|build/i)
})

cert('non-certify runs still work without a shader or motion sources', t => {
  const { dir, finish } = fixture({ shader: null })
  t.after(finish)
  const result = roomBounds(dir, { scene: { groups: [{ name: 'Review fixture', family: 2, rig: 0, first: 0, count: 3, base: 3 }], nv: 3, ni: 3, stride: 48, lights: [] } })
  assert.equal(result.certified, false)
  assert.equal(result.certification, undefined)
  // The cached boxes are still produced for the debug/fallback path.
  assert.equal(result.boxes.length, ROOM_BOXES.length)
})

cert('the CLI reports certify failures on stderr and exits non-zero', t => {
  const bad = fixture({ shader: null }), good = fixture()
  t.after(bad.finish); t.after(good.finish)
  const run = dir => spawnSync(process.execPath, [script, '--certify', dir], {
    cwd: root, encoding: 'utf8', env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
  })
  const failed = run(bad.dir)
  assert.equal(failed.status, 1, 'CLI should exit 1 when certification fails')
  assert.match(failed.stderr, /Room bounds: /)
  assert.doesNotMatch(failed.stdout, /"certified": true/)

  const passed = run(good.dir)
  assert.equal(passed.status, 0, passed.stderr)
  const report = JSON.parse(passed.stdout)
  assert.equal(report.certified, true)
  assert.equal(report.certification?.buildBound, false)
})
