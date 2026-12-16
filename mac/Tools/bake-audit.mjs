#!/usr/bin/env node
// Independent auditor for the scenery exported by mac/Tools/bake.mjs.
//
// It reads the exported files only (vertices.dat, triangles.dat, deform.dat,
// light-grid.u16, scene.json, route.json, bake-report.json) and recomputes the
// invariants that matter to the renderer and the raytracer:
//   * layout / index / bounds checks against scene.json;
//   * no zero-length normals and no zero-area triangles in the final stream;
//   * zero-area filtering and tint statistics reported by the bake;
//   * the 32-byte compact wind stream is field-for-field identical to the
//     48-byte MeshVertex stream it was derived from (019);
//   * every single-sided run (022) only contains triangles from closed,
//     outward-wound, non-thin components, and the runs cover the group.
//
// Usage:
//   node mac/Tools/bake-audit.mjs [--scene DIR] [--report FILE] [--json FILE] [--quiet]
// Exit code 0 = all executed checks passed, 1 = at least one failed.
import fs from 'node:fs'
import {existsSync, readFileSync} from 'node:fs'
import {resolve} from 'node:path'

const FORCE_TWO_SIDED = new Set([7, 8, 10, 11, 14]) // art, leaf, silk, tea, shade
const WIND_STRIDE = 32
const DEGENERATE_LIMIT = 1e-20
const ZERO_NORMAL_LIMIT = 1e-4
const CULL_MIN_VOLUME = 1e-9

function h2f(h) {
  const s = (h & 0x8000) ? -1 : 1, e = (h >> 10) & 31, f = h & 1023
  return e === 0 ? s * Math.pow(2, -14) * (f / 1024)
    : e === 31 ? (f ? NaN : s * Infinity)
    : s * Math.pow(2, e - 15) * (1 + f / 1024)
}

class Audit {
  constructor() { this.failures = []; this.notes = []; this.stats = {} }
  check(ok, name, detail) {
    if (!ok) this.failures.push({name, detail: detail ?? null})
    return ok
  }
  note(text) { this.notes.push(text) }
}

// Analyse one rigid group (families 1/2/3): weld positions, pair edges, find
// closed outward components, and return per-triangle single-sided eligibility.
function topology(group, pos, kept, codeAt) {
  const n = group.base, m = kept.length / 3
  const weld = new Map(), wid = new Int32Array(n)
  let wn = 0
  for (let i = 0; i < n; i++) {
    const key = pos[i * 3] + ',' + pos[i * 3 + 1] + ',' + pos[i * 3 + 2]
    let id = weld.get(key)
    if (id === undefined) { id = wn++; weld.set(key, id) }
    wid[i] = id
  }
  const edges = new Map()
  for (let t = 0; t < m; t++) {
    const a = wid[kept[t * 3]], b = wid[kept[t * 3 + 1]], c = wid[kept[t * 3 + 2]]
    if (a === b || b === c || c === a) continue
    for (const [u, v] of [[a, b], [b, c], [c, a]]) {
      const lo = u < v ? u : v, hi = u < v ? v : u
      const key = lo * wn + hi
      let e = edges.get(key)
      if (!e) { e = {c: 0, t0: t, t1: -1, d0: 0, d1: 0, more: null}; edges.set(key, e) }
      e.c++
      if (e.c === 1) { e.t0 = t; e.d0 = u < v ? 1 : -1 }
      else if (e.c === 2) { e.t1 = t; e.d1 = u < v ? 1 : -1 }
      else (e.more ??= []).push(t)
    }
  }
  const parent = new Int32Array(m)
  for (let i = 0; i < m; i++) parent[i] = i
  const find = x => { while (parent[x] !== x) { parent[x] = parent[parent[x]]; x = parent[x] } return x }
  const union = (a, b) => { a = find(a); b = find(b); if (a !== b) parent[b] = a }
  const bad = new Uint8Array(m)
  for (const e of edges.values()) {
    if (e.c === 1) { bad[e.t0] = 1; continue }
    union(e.t0, e.t1)
    if (e.c === 2) {
      if (e.d0 === e.d1) { bad[e.t0] = 1; bad[e.t1] = 1 }
    } else {
      bad[e.t0] = 1; bad[e.t1] = 1
      for (const t of e.more) { bad[t] = 1; union(e.t0, t) }
    }
  }
  const comps = new Map()
  for (let t = 0; t < m; t++) {
    const r = find(t)
    let c = comps.get(r)
    if (!c) { c = {tris: [], bad: false}; comps.set(r, c) }
    c.tris.push(t)
    if (bad[t]) c.bad = true
  }
  // 1 = eligible for a single-sided run, 2 = forced double-sided material,
  // 3 = inverted/zero-volume closed shell, 0 = open/non-manifold.
  const cls = new Uint8Array(m)
  const stats = {components: comps.size, closedOutward: 0, closedInverted: 0, closedZeroVolume: 0, open: 0, forced: 0}
  for (const c of comps.values()) {
    if (c.bad) { stats.open += c.tris.length; continue }
    const i0 = kept[c.tris[0] * 3]
    const ox = pos[i0 * 3], oy = pos[i0 * 3 + 1], oz = pos[i0 * 3 + 2]
    let vol = 0
    for (const t of c.tris) {
      const a = kept[t * 3], b = kept[t * 3 + 1], d = kept[t * 3 + 2]
      const ax = pos[a * 3] - ox, ay = pos[a * 3 + 1] - oy, az = pos[a * 3 + 2] - oz
      const bx = pos[b * 3] - ox, by = pos[b * 3 + 1] - oy, bz = pos[b * 3 + 2] - oz
      const cx = pos[d * 3] - ox, cy = pos[d * 3 + 1] - oy, cz = pos[d * 3 + 2] - oz
      vol += (ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx)) / 6
    }
    if (vol > CULL_MIN_VOLUME) {
      stats.closedOutward += c.tris.length
      for (const t of c.tris) {
        if (group.family === 2 && FORCE_TWO_SIDED.has(codeAt(kept[t * 3]))) { stats.forced++; cls[t] = 2 }
        else cls[t] = 1
      }
    } else if (vol < -CULL_MIN_VOLUME) { stats.closedInverted += c.tris.length; for (const t of c.tris) cls[t] = 3 }
    else { stats.closedZeroVolume += c.tris.length; for (const t of c.tris) cls[t] = 4 }
  }
  return {cls, stats}
}

function main() {
  const args = process.argv.slice(2)
  let dir = '.mac-build/scenery', reportFile = null, jsonOut = null, quiet = false
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--scene') dir = args[++i]
    else if (args[i] === '--report') reportFile = args[++i]
    else if (args[i] === '--json') jsonOut = args[++i]
    else if (args[i] === '--quiet') quiet = true
    else if (args[i] === '--help' || args[i] === '-h') { console.log('usage: bake-audit.mjs [--scene DIR] [--report FILE] [--json FILE] [--quiet]'); return }
    else throw Error('Unknown argument ' + args[i])
  }
  const A = new Audit()
  const scenePath = resolve(dir, 'scene.json')
  if (!existsSync(scenePath)) { console.error('bake-audit: missing ' + scenePath); process.exit(1) }
  const scene = JSON.parse(readFileSync(scenePath, 'utf8'))
  const vb = readFileSync(resolve(dir, 'vertices.dat'))
  const ib = readFileSync(resolve(dir, 'triangles.dat'))
  if (vb.byteOffset % 4 || ib.byteOffset % 4) throw Error('unaligned buffers')
  const f32 = new Float32Array(vb.buffer, vb.byteOffset, vb.length / 4)
  const u16 = new Uint16Array(vb.buffer, vb.byteOffset, vb.length / 2)
  const u8 = new Uint8Array(vb.buffer, vb.byteOffset, vb.length)
  const idx = new Uint32Array(ib.buffer, ib.byteOffset, ib.length / 4)

  // ---- manifest and stream layout ----------------------------------------
  A.check(scene.stride === 48, 'scene.stride is 48', scene.stride)
  A.check(scene.nv > 0 && scene.ni > 0 && scene.ni % 3 === 0, 'scene nv/ni are positive triangle counts', [scene.nv, scene.ni])
  A.check(vb.length === scene.nv * 48, 'vertices.dat length matches nv*48', [vb.length, scene.nv * 48])
  A.check(ib.length === scene.ni * 4, 'triangles.dat length matches ni*4', [ib.length, scene.ni * 4])
  A.check(Array.isArray(scene.groups) && scene.groups.length > 0, 'scene has groups', scene.groups?.length)
  const reportPath = reportFile ? resolve(reportFile)
    : (existsSync(resolve(dir, 'bake-report.json')) ? resolve(dir, 'bake-report.json') : null)
  const report = reportPath && existsSync(reportPath) ? JSON.parse(readFileSync(reportPath, 'utf8')) : null
  if (scene.version >= 2) A.check(report !== null, 'bake-report.json present for version>=2 output', reportPath ?? 'missing')
  if (!report) A.note('no bake-report.json: only structural checks and direct stream checks run')

  // ---- group ranges -------------------------------------------------------
  let vCursor = 0, iCursor = 0, lightCount = Array.isArray(scene.lights) ? scene.lights.length : 0
  const groupV = []
  for (const [gi, g] of scene.groups.entries()) {
    A.check(Number.isInteger(g.base) && g.base > 0, `group ${gi} base > 0`, g.base)
    A.check(g.first === iCursor, `group ${gi} first is contiguous`, [g.first, iCursor])
    A.check(g.count > 0 && g.count % 3 === 0, `group ${gi} count is a triangle count`, g.count)
    A.check(Array.isArray(g.lo) && g.lo.length === 3 && Array.isArray(g.hi) && g.hi.length === 3, `group ${gi} lo/hi`, [g.lo, g.hi])
    A.check(g.rig >= 0 && g.rig <= 5, `group ${gi} rig in 0...5`, g.rig)
    if (g.rig === 5) A.check(g.family === 4 || g.family === 5, `group ${gi} vegetation family`, g.family)
    if (g.family === 4 || g.family === 5) A.check(g.rig === 5, `group ${gi} foliage rig`, g.rig)
    groupV.push({gi, g, vStart: vCursor})
    vCursor += g.base
    iCursor += g.count
  }
  A.check(vCursor === scene.nv, 'group base sum equals nv', [vCursor, scene.nv])
  A.check(iCursor === scene.ni, 'group count sum equals ni', [iCursor, scene.ni])
  // Global index range and NaN scan on the final stream.
  let badIndex = 0
  for (let k = 0; k < idx.length; k++) if (idx[k] >= scene.nv) badIndex++
  A.check(badIndex === 0, 'all indices are inside the vertex stream', badIndex)

  // ---- per-group: degenerate, normals, tint, wind compact -----------------
  const windMeta = scene.wind ?? null
  let windBuf = null
  if (windMeta) {
    A.check(windMeta.version === 1 && windMeta.stride === WIND_STRIDE, 'wind metadata version/stride', windMeta)
    A.check(Number.isInteger(windMeta.first) && Number.isInteger(windMeta.count) && windMeta.count > 0, 'wind first/count', windMeta)
    const wp = resolve(dir, windMeta.file ?? 'deform.dat')
    A.check(existsSync(wp), 'wind stream file exists', wp)
    if (existsSync(wp)) {
      windBuf = readFileSync(wp)
      A.check(windBuf.length === windMeta.count * WIND_STRIDE, 'wind stream length = count*32', [windBuf.length, windMeta.count * WIND_STRIDE])
    }
  }
  let degenerate = 0, zeroNormals = 0, tintOver = 0, tintChannelsOver = 0, badTint = 0
  let leafFirst = null, leafCount = 0
  const groupReport = []
  let cullChecked = 0, singleTotal = 0, doubleTotal = 0
  for (const {gi, g, vStart} of groupV) {
    const n = g.base
    const pos = new Float32Array(n * 3)
    let localZeroNormals = 0, localTintOver = 0, localDegenerate = 0
    for (let i = 0; i < n; i++) {
      const f = (vStart + i) * 12, u = (vStart + i) * 24, b = (vStart + i) * 48
      pos[i * 3] = f32[f]; pos[i * 3 + 1] = f32[f + 1]; pos[i * 3 + 2] = f32[f + 2]
      if (!Number.isFinite(pos[i * 3] + pos[i * 3 + 1] + pos[i * 3 + 2])) A.check(false, `group ${gi} finite positions`, [i])
      const nx = h2f(u16[u + 8]), ny = h2f(u16[u + 9]), nz = h2f(u16[u + 10])
      if (!(nx * nx + ny * ny + nz * nz >= ZERO_NORMAL_LIMIT) || !Number.isFinite(nx + ny + nz)) localZeroNormals++
    }
    if (g.family === 4 || g.family === 5) {
      if (leafFirst === null) leafFirst = vStart
      if (vStart !== leafFirst + leafCount) A.check(false, `foliage stream contiguous at group ${gi}`)
      leafCount += n
    } else if (leafFirst !== null && !g.clear && g.family !== 8 && g.family !== 9) A.check(false, `rigid group ${gi} after foliage stream`)
    // triangles of this group (indices are local to [vStart, vStart+n))
    let groupDegenerate = 0
    const kept = []
    for (let k = g.first; k < g.first + g.count; k += 3) {
      const a = idx[k] - vStart, b = idx[k + 1] - vStart, c = idx[k + 2] - vStart
      if (a < 0 || b < 0 || c < 0 || a >= n || b >= n || c >= n) { A.check(false, `group ${gi} index inside its vertex window`, [a, b, c]); continue }
      const ax = pos[a * 3], ay = pos[a * 3 + 1], az = pos[a * 3 + 2]
      const ux = pos[b * 3] - ax, uy = pos[b * 3 + 1] - ay, uz = pos[b * 3 + 2] - az
      const vx = pos[c * 3] - ax, vy = pos[c * 3 + 1] - ay, vz = pos[c * 3 + 2] - az
      const nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
      if (nx * nx + ny * ny + nz * nz < DEGENERATE_LIMIT) { groupDegenerate++; continue }
      kept.push(a, b, c)
    }
    degenerate += groupDegenerate
    zeroNormals += localZeroNormals
    if (groupDegenerate && g.family !== 4 && g.family !== 5) localDegenerate = groupDegenerate
    // Zero normals are only tolerated in the foliage stream; the rigid
    // interiors must have been repaired at the source.
    if (g.family !== 4 && g.family !== 5) A.check(localZeroNormals === 0, `group ${gi} (${g.name}) has no zero-length normals`, localZeroNormals)
    // cull metadata
    const passes = []
    if (g.cullRuns !== undefined) {
      A.check(g.family >= 1 && g.family <= 3 && !g.clear, `group ${gi} cullRuns only on rigid families 1/2/3`, [g.family, g.clear])
      A.check(Array.isArray(g.cullRuns) && g.cullRuns.length >= 1 && g.cullRuns.length <= 2, `group ${gi} cullRuns has 1..2 runs`, g.cullRuns)
      let cur = 0
      for (const run of g.cullRuns) {
        A.check(run.first === cur && Number.isInteger(run.count) && run.count > 0 && (run.count % 6 === 0 || run.back === false),
          `group ${gi} cullRuns contiguous at ${cur}`, run)
        A.check(run.first + run.count <= g.count, `group ${gi} cullRuns inside count`, run)
        cur = run.first + run.count
        passes.push(run)
      }
      A.check(cur === g.count, `group ${gi} cullRuns cover the whole group`, [cur, g.count])
      A.check(g.cull === 1, `group ${gi} cull flag set with runs`, g.cull)
      cullChecked++
    } else {
      if (g.cull !== undefined) A.check(g.cull === 0, `group ${gi} cull flag without runs`, g.cull)
    }
    // Recompute topology for rigid groups with cullRuns and verify each
    // back-face run only contains closed-outward non-thin triangles.
    if (passes.length && g.family >= 1 && g.family <= 3 && !g.clear) {
      const codeAt = local => u16[(vStart + local) * 24 + 7]
      // The exported stream is the reordered stream; classify its triangles
      // directly in exported order.
      const exported = []
      for (let k = g.first; k < g.first + g.count; k += 3) exported.push(idx[k] - vStart, idx[k + 1] - vStart, idx[k + 2] - vStart)
      const {cls: eCls} = topology(g, pos, exported, codeAt)
      for (const run of passes) {
        if (!run.back) continue
        for (let k = run.first; k < run.first + run.count; k += 3) {
          const t = k / 3
          if (!A.check(eCls[t] === 1, `group ${gi} (${g.name}) single-sided tri ${t} is closed/outward/non-thin`, eCls[t])) break
        }
      }
      // All double-sided runs must not lose eligible triangles that ended up
      // in a back run (a square/6-block check is enforced by the bake).
      let backTris = 0, frontTris = 0
      for (const run of passes) (run.back ? (backTris += run.count / 3) : (frontTris += run.count / 3))
      singleTotal += backTris
      doubleTotal += frontTris
      // Quad-atomic runs may hold back the single triangle of a mixed quad
      // (the trailing triangle when the group has an odd triangle count is
      // always double-sided). No other eligible triangle may be left out.
      const tailStart = Math.floor(eCls.length / 2) * 2
      let missing = 0
      for (let t = 0; t < eCls.length; t++) {
        if (eCls[t] !== 1) continue
        if (passes.some(r => r.back && t * 3 >= r.first && t * 3 < r.first + r.count)) continue
        if (t >= tailStart) continue
        if (eCls[t ^ 1] === 1) missing++
      }
      A.check(missing === 0, `group ${gi} (${g.name}) every eligible quad is in a single-sided run`, missing)
    }
    groupReport.push({gi, name: g.name, family: g.family, vertices: n, triangles: g.count / 3, degenerate: groupDegenerate, zeroNormals: localZeroNormals, cullRuns: passes.length ? passes : undefined})
  }
  A.check(degenerate === 0, 'final triangles.dat contains no zero-area triangles', degenerate)
  if (scene.version >= 2) A.check(windMeta !== null, 'version 2 scene declares the compact wind stream', windMeta)
  if (windMeta) {
    A.check(leafFirst === windMeta.first, 'wind.first equals the foliage stream start', [leafFirst, windMeta.first])
    A.check(leafCount === windMeta.count, 'wind.count equals the foliage vertex count', [leafCount, windMeta.count])
    // Field-for-field comparison with the 48-byte MeshVertex stream.
    if (windBuf && windBuf.length === windMeta.count * WIND_STRIDE) {
      const wf = new Float32Array(windBuf.buffer, windBuf.byteOffset, windBuf.length / 4)
      const wh = new Uint16Array(windBuf.buffer, windBuf.byteOffset, windBuf.length / 2)
      const wb8 = new Uint8Array(windBuf.buffer, windBuf.byteOffset, windBuf.length)
      let mismatch = 0
      const base = windMeta.first
      for (let k = 0; k < windMeta.count; k++) {
        const v = base + k, f = v * 12, u = v * 24, b = v * 48
        // p
        if (wf[k * 8] !== f32[f] || wf[k * 8 + 1] !== f32[f + 1] || wf[k * 8 + 2] !== f32[f + 2]) mismatch++
        // normals + fx keep the exact f16 bits
        if (wh[k * 16 + 6] !== u16[u + 8] || wh[k * 16 + 7] !== u16[u + 9] || wh[k * 16 + 8] !== u16[u + 10]) mismatch++
        if (wh[k * 16 + 9] !== u16[u + 20] || wh[k * 16 + 10] !== u16[u + 21] || wh[k * 16 + 11] !== u16[u + 22]) mismatch++
        // kind/seed/layer-family/flutter from dye/aux
        const family = u16[u + 6]
        const layerFam = u8[b + 39] | (family === 5 ? 0x80 : 0)
        if (wb8[k * 32 + 24] !== u8[b + 32] || wb8[k * 32 + 25] !== u8[b + 33] ||
            wb8[k * 32 + 26] !== layerFam || wb8[k * 32 + 27] !== u8[b + 35]) mismatch++
        // uv.y
        if (wf[k * 8 + 7] !== f32[f + 7]) mismatch++
      }
      A.check(mismatch === 0, 'compact wind stream matches MeshVertex field-for-field', mismatch)
    }
  }
  if (report) {
    // Source-side zero-area triangles must be gone; triangles that only
    // collapse after the float32 world translate may be filtered and counted
    // separately (thin rounded boxes), and the final stream is checked above.
    A.check(report.geometry?.sourceDegenerate === 0, 'bake-report: no zero-area triangles in source geometry', report.geometry?.sourceDegenerate)
    A.check(report.geometry?.trianglesDropped === (report.geometry?.sourceDegenerate ?? 0) + (report.geometry?.worldRoundedDropped ?? 0),
      'bake-report: trianglesDropped = sourceDegenerate + worldRoundedDropped', report.geometry)
    A.check((report.geometry?.worldRoundedDropped ?? 0) >= 0, 'bake-report: worldRoundedDropped is non-negative', report.geometry?.worldRoundedDropped)
    A.check(report.geometry?.zeroNormalsReplaced === 0, 'bake-report: zeroNormalsReplaced is 0 (source repaired)', report.geometry?.zeroNormalsReplaced)
    A.check(report.tint?.overVertices === 0 && report.tint?.overChannels === 0, 'bake-report: no tint channel above 1', report.tint)
    A.check(report.geometry?.nonFinite === 0, 'bake-report: no non-finite attribute rows', report.geometry?.nonFinite)
    A.check(report.lights?.dropped === 0, 'bake-report: no dropped lights', report.lights?.dropped)
    A.check(report.scene?.nv === scene.nv && report.scene?.ni === scene.ni, 'bake-report: scene totals match scene.json', [report.scene?.nv, report.scene?.ni])
    A.check(report.scene?.lights === lightCount, 'bake-report: light count matches scene.json', [report.scene?.lights, lightCount])
    A.check(report.geometry?.negativeScaleMeshes === 0, 'bake-report: no negative-scale meshes', report.geometry?.negativeScaleMeshes)
  }

  // ---- lights / light grid -------------------------------------------------
  if (lightCount > 0) {
    A.check(Array.isArray(scene.lights) && scene.lights.every(r => Array.isArray(r) && r.length === 8 && r.every(Number.isFinite) && r[3] > 0 && r[5] >= 0),
      'every light row is 8 finite floats with power > 0 and radius >= 0', lightCount)
    const gridPath = resolve(dir, 'light-grid.u16')
    if (existsSync(gridPath)) {
      const gb = readFileSync(gridPath)
      const cells = 27 * 10 * 36
      A.check(gb.length === cells * 16 * 2, 'light-grid.u16 has 27*10*36*16 u16 slots', gb.length)
      if (gb.length === cells * 16 * 2) {
        const grid = new Uint16Array(gb.buffer, gb.byteOffset, gb.length / 2)
        let bad = 0, full = 0
        for (let c = 0; c < cells; c++) {
          for (let j = 0; j < 16; j++) {
            const id = grid[c * 16 + j]
            if (id !== 65535 && id >= lightCount) bad++
          }
          if (grid[c * 16 + 15] !== 65535) full++
        }
        A.check(bad === 0, 'light grid only references existing lights', bad)
        A.stats.lightGrid = {cells, fullCells: full}
      }
    }
    if (scene.lightTable) {
      A.check(scene.lightTable.radius2 === 29 && scene.lightTable.slots === 16, 'lightTable declares radius2=29 / 16 slots', scene.lightTable)
    }
  }

  // ---- route -----------------------------------------------------------------
  const routePath = resolve(dir, 'route.json')
  if (existsSync(routePath)) {
    const route = JSON.parse(readFileSync(routePath, 'utf8'))
    A.check(route.version === 3, 'route.json version is 3', route.version)
    A.check(Array.isArray(route.places) && route.places.length === 20, 'route.json has 20 places', route.places?.length)
    A.check(Array.isArray(scene.locations) && scene.locations.length === 20, 'scene.locations has 20 places', scene.locations?.length)
    if (Array.isArray(scene.locations) && scene.locations.length === 20) {
      A.check(scene.locations[19]?.name?.includes('健身'), 'scene.locations[19] is the gym', scene.locations[19]?.name)
      A.check(scene.locations.every((p, i) => p?.name === route.places?.[i]?.name), 'scene.locations mirror route.places', null)
    }
  }

  // ---- report ---------------------------------------------------------------
  A.stats.vertices = scene.nv
  A.stats.triangles = scene.ni / 3
  A.stats.groups = scene.groups.length
  A.stats.lights = lightCount
  A.stats.degenerate = degenerate
  A.stats.zeroNormals = zeroNormals
  A.stats.wind = windMeta ? {file: windMeta.file, stride: windMeta.stride, first: windMeta.first, count: windMeta.count} : null
  A.stats.cull = {groupsChecked: cullChecked, singleSidedTriangles: singleTotal, doubleSidedTriangles: doubleTotal}
  if (scene.cull) {
    A.check(scene.cull.singleSidedTriangles === singleTotal, 'scene.cull single-sided count matches cullRuns', [scene.cull.singleSidedTriangles, singleTotal])
    A.check(scene.cull.doubleSidedTriangles === doubleTotal, 'scene.cull double-sided count matches cullRuns', [scene.cull.doubleSidedTriangles, doubleTotal])
  } else {
    A.check(singleTotal === 0, 'no cullRuns without scene.cull summary', singleTotal)
  }
  const result = {ok: A.failures.length === 0, scene: dir, failures: A.failures, notes: A.notes, stats: A.stats, groups: groupReport}
  if (jsonOut) fs.writeFileSync(resolve(jsonOut), JSON.stringify(result, null, 1))
  if (!quiet) {
    console.log(`bake-audit: ${result.ok ? 'PASS' : 'FAIL'}  ${scene.nv.toLocaleString()} vertices, ${(scene.ni / 3).toLocaleString()} triangles, ${scene.groups.length} groups, ${lightCount} lights`)
    if (A.stats.lightGrid) console.log(`  light grid: ${A.stats.lightGrid.cells} cells, ${A.stats.lightGrid.fullCells} full`)
    if (windMeta) console.log(`  wind: ${windMeta.file} ${windMeta.count.toLocaleString()} x ${windMeta.stride}B = ${(windMeta.count * windMeta.stride / 1048576).toFixed(1)} MiB`)
    console.log(`  cull: ${singleTotal.toLocaleString()} single-sided / ${doubleTotal.toLocaleString()} double-sided triangles in ${cullChecked} groups`)
    for (const n of A.notes) console.log('  note: ' + n)
    for (const f of A.failures.slice(0, 20)) console.log(`  FAIL ${f.name}` + (f.detail !== null && f.detail !== undefined ? '  ' + JSON.stringify(f.detail) : ''))
    if (A.failures.length > 20) console.log(`  ... ${A.failures.length - 20} more failures`)
  }
  process.exitCode = result.ok ? 0 : 1
}
main()
