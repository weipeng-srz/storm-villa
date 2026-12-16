#!/usr/bin/env node
// Offline coplanar / near-surface audit for the baked Cape Rain scene.
//
// Reads scene.json + vertices.dat + triangles.dat (the same files the app
// loads) and reports surfaces that can fight for depth:
//   * coplanar overlaps   — same plane, overlapping in projection
//   * near-coplanar gaps  — parallel planes 0.2–2 mm apart with overlapping
//                           projection ("thin seam competing for depth")
//   * fabric seams        — cloth/silk layers less than 2 mm apart
//   * opposed contact     — back-to-back faces on the same plane
//
// It is deliberately independent of Metal and the app bundle: it only needs
// the baked resources directory (or $CAPE_RESOURCES). Exit codes:
//   0  scan completed; no budget / baseline regression
//   1  a --strict / --budget-* / --baseline criterion failed
//   2  usage, I/O or malformed scene data
//
// See mac/Tools/geometry-check.swift for the same audit run inside the
// GPU/AS geometry check. check.sh wiring (suggested):
//   node mac/Tools/coplanar-check.mjs "$CAPE_RESOURCES" \
//     --baseline mac/Tools/coplanar-check.baseline.json \
//     --json-out "$out/coplanar.json" | tee "$out/coplanar.txt"
// The baseline records today's gated findings (critical / major-cross /
// major-self / seam / near-cross); the run fails (exit 1) on any new or
// regressed pair so fixes are rewarded and regressions are caught. If the
// baseline is regenerated after an accepted geometry change, re-run
// --write-baseline. geometry-check also runs the same audit in-process and
// accepts --strict / --budget-* for zero-tolerance gating.

import fs from 'node:fs'
import path from 'node:path'

const TOOL_VERSION = 1
const FAMILY_NAMES = { 0: 'paving', 1: 'masonry', 2: 'interior', 3: 'stone', 4: 'foliage', 5: 'forest', 8: 'pool', 9: 'ocean', 10: 'post', 11: 'glass' }
// Joinery finish kinds (mac/Scene/interiorModel.js).
const KIND_NAMES = ['wood', 'rock', 'cloth', 'stone', 'metal', 'porcelain', 'lit', 'art', 'leaf', 'floor', 'silk', 'tea', 'paper', 'rug', 'shade', 'diffuser', 'cove']
// Architecture Blockwork styles (mac/Scene/architecture.js) and Masonry.js
// shell surface ids (11 cap, 12 cleft, 13 spill). The two namespaces share
// style values, so the label is a hint rather than a material guarantee.
const MASONRY_STYLE = ['rock', 'frame', 'teak', 'light', 'pier', 'casing', 'reveal', 'louver', 'coping', 'brass', 'nosing', 'cap', 'cleft', 'spill']
const CLOTH_KINDS = new Set([2, 10]) // cloth, silk

const DEFAULTS = {
  families: [0, 1, 2, 3, 10], // static opaque geometry; vegetation/water/glass excluded
  gapMm: 2,            // near-coplanar maximum plane separation
  coplanarMm: 0.2,     // exact-coplanar threshold
  seamMm: 0.02,        // fabric layers closer than this count as duplicated, above as seam
  minAreaCm2: 1,       // minimum triangle / overlap area
  angleDeg: 0.75,      // maximum normal deviation for "parallel"
  cellM: 0.5,          // spatial hash cell
  top: 20,             // individual warnings printed
  pairs: 15,           // clusters printed per class
  selfMajorCm2: 50,    // same-group coplanar overlap promoted to major-self
  dSlackM: 0.35,       // plane-offset prefilter slack (handles slightly tilted planes)
}

const GATED_CLASSES = ['critical', 'major-cross', 'major-self', 'seam', 'near-cross']
const CLUSTER_CLASSES = ['critical', 'seam', 'major-cross', 'major-self', 'near-cross', 'opposed-cross']
const CLASS_ORDER = ['critical', 'seam', 'major-cross', 'major-self', 'near-cross', 'opposed-cross', 'minor-self', 'near-self', 'opposed-self', 'near-opposed-cross', 'near-opposed-self', 'duplicate-self']
const CLASS_NOTE = {
  critical: 'cross-group, same-facing, coplanar, different material',
  'major-cross': 'cross-group, same-facing, coplanar, same material',
  'major-self': 'same-group, same-facing, coplanar, different material, large',
  seam: 'cloth/silk layers <2 mm apart (fabric seam)',
  'near-cross': 'cross-group, same-facing, 0.2-2 mm apart',
  'opposed-cross': 'cross-group, back-to-back, same plane',
  'minor-self': 'same-group, same-facing, coplanar, different material, small',
  'near-self': 'same-group, same-facing, 0.2-2 mm apart',
  'opposed-self': 'same-group, back-to-back, same plane',
  'near-opposed-cross': 'cross-group, back-to-back, 0.2-2 mm apart (layered interface)',
  'near-opposed-self': 'same-group, back-to-back, 0.2-2 mm apart (thin sheet / layer)',
  'duplicate-self': 'same-group, same-facing, coplanar, same material',
}
const HINTS = {
  critical: '不同材质同向共面：让其中一个面沿法向退开 ≥2 mm（或埋入墙体/台面 10-20 mm）；同一可见面只保留一个材质面。',
  'major-cross': '同材质跨组共面：若非刻意分层，沿法向错开 ≥2 mm，避免 UV/纹理在两份面上跳动。',
  'major-self': '同组不同材质共面：把装饰层/贴面/框料错开 ≥2 mm，或删除被覆盖的底面/侧面。',
  seam: '布层间距过小：外层沿法向抬起 ≥2 mm（或压入内层 1-2 mm），翻折/被头端部保持 ≥1.5 mm 间隙。',
  'near-cross': '极近表面（0.2-2 mm）：错开到 ≥3 mm，或让其中一面不可见；远距离观察时该间隙接近深度分辨率。',
  'opposed-cross': '背对背贴合：若为接触面（垫/毯/台面），保留 0.5-1 mm 或下沉 1 mm；若为两层实体，删除不可见面。',
}

function usage() {
  return `Usage: node mac/Tools/coplanar-check.mjs [resources] [options]

resources            baked resource dir (default: $CAPE_RESOURCES or .mac-build/scenery)
--families a,b,c     families to scan (default 0,1,2,3,10)
--gap-mm N           near-coplanar maximum plane gap (default 2)
--coplanar-mm N      exact-coplanar threshold (default 0.2)
--seam-mm N          fabric seam threshold (default 0.02)
--angle-deg N        maximum normal deviation (default 0.75)
--min-area-cm2 N     minimum triangle and overlap area (default 1)
--self-major-cm2 N   same-group coplanar diff-material 'major-self' threshold (default 50)
--top N              individual warnings to print (default 20)
--pairs N            clusters to print per class (default 15)
--strict             fail unless every gated class is zero
--budget-<class> N   fail when count exceeds N (critical, major-cross, major-self, seam, near-cross)
--budget-critical-area M2  fail when critical area exceeds M2
--baseline FILE      fail on new/regressed findings versus a baseline JSON
--write-baseline FILE  write the current gated findings as a baseline
--json               print the report as JSON instead of text
--json-out FILE      also write the JSON report
--quiet              summary and result only
--help               show this help`
}

function parseArgs(argv) {
  const opts = { ...DEFAULTS, resources: null, strict: false, baseline: null, writeBaseline: null, json: false, jsonOut: null, quiet: false, budgets: {}, budgetCriticalArea: null, familiesExplicit: false }
  const value = (i, flag) => {
    if (i + 1 >= argv.length) throw new UsageError(`${flag} needs a value`)
    return argv[i + 1]
  }
  const num = (text, flag) => {
    const n = Number(text)
    if (!Number.isFinite(n) || n < 0) throw new UsageError(`${flag} expects a non-negative number, got ${text}`)
    return n
  }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--help' || a === '-h') { opts.help = true; continue }
    if (a === '--strict') { opts.strict = true; continue }
    if (a === '--json') { opts.json = true; continue }
    if (a === '--quiet') { opts.quiet = true; continue }
    if (a === '--families') { opts.families = value(i, a).split(',').map(Number).filter(Number.isFinite); i++; opts.familiesExplicit = true; continue }
    if (a === '--gap-mm') { opts.gapMm = num(value(i, a), a); i++; continue }
    if (a === '--coplanar-mm') { opts.coplanarMm = num(value(i, a), a); i++; continue }
    if (a === '--seam-mm') { opts.seamMm = num(value(i, a), a); i++; continue }
    if (a === '--angle-deg') { opts.angleDeg = num(value(i, a), a); i++; continue }
    if (a === '--min-area-cm2') { opts.minAreaCm2 = num(value(i, a), a); i++; continue }
    if (a === '--self-major-cm2') { opts.selfMajorCm2 = num(value(i, a), a); i++; continue }
    if (a === '--top') { opts.top = Math.max(0, Math.floor(num(value(i, a), a))); i++; continue }
    if (a === '--pairs') { opts.pairs = Math.max(0, Math.floor(num(value(i, a), a))); i++; continue }
    if (a === '--cell') { opts.cellM = Math.max(0.05, num(value(i, a), a)); i++; continue }
    if (a === '--baseline') { opts.baseline = value(i, a); i++; continue }
    if (a === '--write-baseline') { opts.writeBaseline = value(i, a); i++; continue }
    if (a === '--json-out') { opts.jsonOut = value(i, a); i++; continue }
    if (a === '--budget-critical-area') { opts.budgetCriticalArea = num(value(i, a), a); i++; continue }
    if (a.startsWith('--budget-')) {
      const cls = a.slice('--budget-'.length)
      if (!GATED_CLASSES.includes(cls)) throw new UsageError(`Unknown budget class ${cls}; expected one of ${GATED_CLASSES.join(', ')}`)
      opts.budgets[cls] = Math.floor(num(value(i, a), a)); i++; continue
    }
    if (a.startsWith('--')) throw new UsageError(`Unknown option ${a}`)
    if (opts.resources) throw new UsageError(`Unexpected argument ${a}`)
    opts.resources = a
  }
  if (opts.help) return opts
  if (!opts.resources) opts.resources = process.env.CAPE_RESOURCES || '.mac-build/scenery'
  if (!opts.families || opts.families.length === 0) throw new UsageError('--families must name at least one family')
  return opts
}

class UsageError extends Error {}

// ---------------------------------------------------------------------------
// Room attribution (plan.js / layout.js conventions). Advisory only: a face
// on a party wall can belong to either neighbour, so the group name is the
// authoritative source.
// ---------------------------------------------------------------------------
function roomOf(x, y, z) {
  if (y < 0.86) return x < 0 && z < 18.7 ? '崖壁/基础' : '室外/基础'
  if (z > 18.6) {
    if (x > 14.9 && y >= 3.9) return '海景健身房'
    if (x > 12.3) return '雨庭/东侧露台'
    return y >= 3.5 ? '听雨客厅' : '观景露台'
  }
  if (x > 23.45) return 'Gallery 东侧外墙'
  if (z < -11.345) {
    if (y >= 4.33) return x < 15.9 ? '临海主卧' : (x > 18.3 && x < 21.2 ? '天井楼梯' : '西北庭院/连廊')
    if (x < 6.215) return '茗香茶室'
    if (x < 15.665) return '雨庭会客厅'
    if (x > 18.3 && x < 21.2) return '天井楼梯'
    return '西北庭院/连廊'
  }
  if (x > 21.73) return '天井楼梯'
  if (x >= 15.655) {
    const floor = y >= 4.33 ? 1 : 0
    const rows = floor ? ['衣帽间', '影音室', '花园客卧', '海风画室'] : ['岛台厨房', '海景餐厅', '藏书室', '雨庭浴室']
    const row = z < -3.87 ? 0 : z < 3.61 ? 1 : z < 11.09 ? 2 : 3
    return rows[row]
  }
  if (y >= 4.33 && x >= 0.5) return '上层露台'
  return z > 8.9 ? '观景露台/阶梯' : '露台/雨庭'
}

function hex(r, g, b) {
  return ((r << 16) | (g << 8) | b).toString(16).padStart(6, '0')
}

function materialOf(family, style, r, g, b) {
  const tinted = !(r === 255 && g === 255 && b === 255)
  let base
  if (family === 1) base = 'masonry/' + (MASONRY_STYLE[style] ?? `style${style}`)
  else if (family === 2) base = KIND_NAMES[style] ?? `kind${style}`
  else base = FAMILY_NAMES[family] ?? `family${family}`
  return tinted ? `${base}#${hex(r, g, b)}` : base
}

// ---------------------------------------------------------------------------
// Baked scene loader
// ---------------------------------------------------------------------------
function loadScene(resources, opts) {
  const scenePath = path.join(resources, 'scene.json')
  if (!fs.existsSync(scenePath)) throw new UsageError(`Missing ${scenePath} (bake first: node mac/Tools/bake.mjs <dir>)`)
  const scene = JSON.parse(fs.readFileSync(scenePath, 'utf8'))
  if (scene.stride !== 48) throw new UsageError(`Unsupported vertex stride ${scene.stride}; expected 48`)
  const famSet = new Set(opts.families)
  const groups = scene.groups
  let vertexOffset = 0
  for (const g of groups) {
    g.voff = vertexOffset
    vertexOffset += g.base
    if (!Number.isInteger(g.first) || !Number.isInteger(g.count) || !Number.isInteger(g.base) || g.count % 3 !== 0) throw new UsageError(`Malformed group ${g.name}`)
  }
  if (vertexOffset !== scene.nv) throw new UsageError(`Vertex layout mismatch: groups sum to ${vertexOffset}, scene says ${scene.nv}`)
  const vPath = path.join(resources, 'vertices.dat')
  const iPath = path.join(resources, 'triangles.dat')
  if (!fs.existsSync(vPath) || !fs.existsSync(iPath)) throw new UsageError(`Missing vertices.dat / triangles.dat in ${resources}`)
  const vSize = fs.statSync(vPath).size, iSize = fs.statSync(iPath).size
  if (vSize < scene.nv * 48) throw new UsageError(`vertices.dat is ${vSize} bytes, need ${scene.nv * 48}`)
  if (iSize < scene.ni * 4) throw new UsageError(`triangles.dat is ${iSize} bytes, need ${scene.ni * 4}`)

  const selected = groups.filter(g => famSet.has(g.family))
  let totalTris = 0
  for (const g of selected) totalTris += g.count / 3
  const P = new Float32Array(totalTris * 9)
  const N = new Float32Array(totalTris * 3)
  const D = new Float32Array(totalTris)
  const SIDE = new Int8Array(totalTris)
  const GID = new Uint16Array(totalTris)
  const TRI = new Uint32Array(totalTris)
  const AREA = new Float32Array(totalTris)
  const BBOX = new Float32Array(totalTris * 6)
  const STYLE = new Uint16Array(totalTris)
  const TR = new Uint8Array(totalTris)
  const TG = new Uint8Array(totalTris)
  const TB = new Uint8Array(totalTris)
  const FAM = new Uint8Array(totalTris)

  const vfd = fs.openSync(vPath, 'r')
  const ifd = fs.openSync(iPath, 'r')
  const minTriArea = opts.minAreaCm2 * 1e-4
  let t = 0, skippedTiny = 0, skippedBad = 0
  try {
    for (let gi = 0; gi < selected.length; gi++) {
      const g = selected[gi]
      const vb = Buffer.alloc(g.base * 48)
      fs.readSync(vfd, vb, 0, vb.length, g.voff * 48)
      const ib = Buffer.alloc(g.count * 4)
      fs.readSync(ifd, ib, 0, ib.length, g.first * 4)
      const pos = new Float32Array(g.base * 3)
      for (let i = 0; i < g.base; i++) {
        pos[3 * i] = vb.readFloatLE(48 * i)
        pos[3 * i + 1] = vb.readFloatLE(48 * i + 4)
        pos[3 * i + 2] = vb.readFloatLE(48 * i + 8)
      }
      const idx = new Uint32Array(ib.buffer, ib.byteOffset, g.count)
      for (let k = 0; k < g.count; k += 3) {
        const ia = idx[k] - g.voff, ib2 = idx[k + 1] - g.voff, ic = idx[k + 2] - g.voff
        if (ia < 0 || ia >= g.base || ib2 < 0 || ib2 >= g.base || ic < 0 || ic >= g.base) { skippedBad++; continue }
        const ax = pos[3 * ia], ay = pos[3 * ia + 1], az = pos[3 * ia + 2]
        const bx = pos[3 * ib2], by = pos[3 * ib2 + 1], bz = pos[3 * ib2 + 2]
        const cx = pos[3 * ic], cy = pos[3 * ic + 1], cz = pos[3 * ic + 2]
        const e1x = bx - ax, e1y = by - ay, e1z = bz - az
        const e2x = cx - ax, e2y = cy - ay, e2z = cz - az
        const nx = e1y * e2z - e1z * e2y
        const ny = e1z * e2x - e1x * e2z
        const nz = e1x * e2y - e1y * e2x
        const len = Math.hypot(nx, ny, nz)
        const area = len * 0.5
        if (!Number.isFinite(area) || area < minTriArea) { skippedTiny++; continue }
        let ux = nx / len, uy = ny / len, uz = nz / len
        // Canonical normal: dominant component positive. `side` remembers
        // whether the original winding agreed with it.
        const axAbs = Math.abs(ux), ayAbs = Math.abs(uy), azAbs = Math.abs(uz)
        let side = 1
        if (axAbs >= ayAbs && axAbs >= azAbs) { if (ux < 0) { ux = -ux; uy = -uy; uz = -uz; side = -1 } }
        else if (ayAbs >= azAbs) { if (uy < 0) { ux = -ux; uy = -uy; uz = -uz; side = -1 } }
        else if (uz < 0) { ux = -ux; uy = -uy; uz = -uz; side = -1 }
        const d = ux * ax + uy * ay + uz * az
        const o = t
        P[o * 9] = ax; P[o * 9 + 1] = ay; P[o * 9 + 2] = az
        P[o * 9 + 3] = bx; P[o * 9 + 4] = by; P[o * 9 + 5] = bz
        P[o * 9 + 6] = cx; P[o * 9 + 7] = cy; P[o * 9 + 8] = cz
        N[o * 3] = ux; N[o * 3 + 1] = uy; N[o * 3 + 2] = uz
        D[o] = d; SIDE[o] = side; GID[o] = gi; TRI[o] = k / 3; AREA[o] = area
        BBOX[o * 6] = Math.min(ax, bx, cx); BBOX[o * 6 + 1] = Math.min(ay, by, cy); BBOX[o * 6 + 2] = Math.min(az, bz, cz)
        BBOX[o * 6 + 3] = Math.max(ax, bx, cx); BBOX[o * 6 + 4] = Math.max(ay, by, cy); BBOX[o * 6 + 5] = Math.max(az, bz, cz)
        STYLE[o] = vb.readUInt16LE(48 * ia + 14)
        TR[o] = vb[48 * ia + 32]; TG[o] = vb[48 * ia + 33]; TB[o] = vb[48 * ia + 34]
        FAM[o] = g.family
        t++
      }
    }
  } finally {
    fs.closeSync(vfd); fs.closeSync(ifd)
  }
  return { scene, groups, selected, totalTris, t, skippedTiny, skippedBad, P, N, D, SIDE, GID, TRI, AREA, BBOX, STYLE, TR, TG, TB, FAM }
}

// ---------------------------------------------------------------------------
// Projection helpers (2D coordinates chosen per dropped axis)
// ---------------------------------------------------------------------------
function project(o, axis, P) {
  const b = o * 9
  if (axis === 0) return [P[b + 2], P[b + 1], P[b + 5], P[b + 4], P[b + 8], P[b + 7]] // (z, y)
  if (axis === 1) return [P[b], P[b + 2], P[b + 3], P[b + 5], P[b + 6], P[b + 8]]       // (x, z)
  return [P[b], P[b + 1], P[b + 3], P[b + 4], P[b + 6], P[b + 7]]                         // (x, y)
}
function signedArea(p) { return (p[2] - p[0]) * (p[5] - p[1]) - (p[4] - p[0]) * (p[3] - p[1]) }

function clipPolygon(subject, a, b, c) {
  const out = []
  let poly = subject
  const edges = [[a, b], [b, c], [c, a]]
  for (const [p, q] of edges) {
    const ex = q[0] - p[0], ey = q[1] - p[1]
    const input = poly
    poly = []
    for (let i = 0; i < input.length; i++) {
      const cur = input[i], prev = input[(i + input.length - 1) % input.length]
      const curIn = ex * (cur[1] - p[1]) - ey * (cur[0] - p[0]) >= -1e-12
      const prevIn = ex * (prev[1] - p[1]) - ey * (prev[0] - p[0]) >= -1e-12
      if (curIn !== prevIn) {
        const dx = cur[0] - prev[0], dy = cur[1] - prev[1]
        const denom = ex * dy - ey * dx
        if (Math.abs(denom) > 1e-18) {
          const tt = ((prev[0] - p[0]) * ey - (prev[1] - p[1]) * ex) / denom
          poly.push([prev[0] + tt * dx, prev[1] + tt * dy])
        }
      }
      if (curIn) poly.push(cur)
    }
    if (poly.length === 0) return null
  }
  return poly
}

// Clip triangle o1 against triangle o2 in the plane's 2D projection.
// Returns overlap polygon area plus its 2D centroid, or null.
function overlapPolygon(o1, o2, axis, P) {
  const p1 = project(o1, axis, P), p2 = project(o2, axis, P)
  // Reverse winding by swapping the 2nd and 3rd vertices (never swap u/v,
  // which would mirror the triangle and corrupt the world-space centroid).
  const ccw = p => { if (signedArea(p) < 0) for (let k = 0; k < 2; k++) { const t = p[2 + k]; p[2 + k] = p[4 + k]; p[4 + k] = t } }
  ccw(p1); ccw(p2)
  const poly = clipPolygon([[p1[0], p1[1]], [p1[2], p1[3]], [p1[4], p1[5]]],
    [p2[0], p2[1]], [p2[2], p2[3]], [p2[4], p2[5]])
  if (!poly || poly.length < 3) return null
  let area = 0, cu = 0, cv = 0
  for (let i = 0; i < poly.length; i++) {
    const u = poly[i], v = poly[(i + 1) % poly.length]
    area += u[0] * v[1] - v[0] * u[1]
    cu += u[0]; cv += u[1]
  }
  area = Math.abs(area) * 0.5
  if (area < 1e-12) return null
  return { area, u: cu / poly.length, v: cv / poly.length }
}

// Reconstruct the 3D point on plane 1 for a projected centroid and measure
// its distance to plane 2. This is the local plane gap at the overlap, so
// slightly tilted planes are measured where they actually compete.
function localGap(info, o1, o2, axis, P, N, D) {
  const b1 = o1 * 9, b2 = o2 * 9
  const n1x = N[o1 * 3], n1y = N[o1 * 3 + 1], n1z = N[o1 * 3 + 2]
  const n2x = N[o2 * 3], n2y = N[o2 * 3 + 1], n2z = N[o2 * 3 + 2]
  const d1 = D[o1]
  let x, y, z
  if (axis === 0) { z = info.u; y = info.v; x = (d1 - n1y * y - n1z * z) / n1x }
  else if (axis === 1) { x = info.u; z = info.v; y = (d1 - n1x * x - n1z * z) / n1y }
  else { x = info.u; y = info.v; z = (d1 - n1x * x - n1y * y) / n1z }
  const a2x = P[b2], a2y = P[b2 + 1], a2z = P[b2 + 2]
  return Math.abs(n2x * (x - a2x) + n2y * (y - a2y) + n2z * (z - a2z))
}

// ---------------------------------------------------------------------------
// Scan
// ---------------------------------------------------------------------------
function scan(data, opts) {
  const { selected, t, P, N, D, SIDE, GID, TRI, AREA, BBOX, STYLE, TR, TG, TB, FAM } = data
  const inv = 1 / opts.cellM
  const OFFSET = 1024
  const keyOf = (ix, iy, iz) => (BigInt(ix + OFFSET) << 42n) | (BigInt(iy + OFFSET) << 21n) | BigInt(iz + OFFSET)
  const decode = key => {
    const iz = Number(key & 0x1fffffn) - OFFSET
    const iy = Number((key >> 21n) & 0x1fffffn) - OFFSET
    const ix = Number((key >> 42n) & 0x1fffffn) - OFFSET
    return [ix, iy, iz]
  }
  const cells = new Map()
  const ranges = new Int32Array(t * 6)
  let inserts = 0, skippedHuge = 0
  for (let o = 0; o < t; o++) {
    const x0 = Math.floor(BBOX[o * 6] * inv), y0 = Math.floor(BBOX[o * 6 + 1] * inv), z0 = Math.floor(BBOX[o * 6 + 2] * inv)
    const x1 = Math.floor(BBOX[o * 6 + 3] * inv), y1 = Math.floor(BBOX[o * 6 + 4] * inv), z1 = Math.floor(BBOX[o * 6 + 5] * inv)
    ranges[o * 6] = x0; ranges[o * 6 + 1] = y0; ranges[o * 6 + 2] = z0
    ranges[o * 6 + 3] = x1; ranges[o * 6 + 4] = y1; ranges[o * 6 + 5] = z1
    if (x1 >= 2 ** 20 || y1 >= 2 ** 20 || z1 >= 2 ** 20) throw new UsageError('Scene exceeds spatial hash range')
    if ((x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1) > 100000) { skippedHuge++; continue }
    for (let ix = x0; ix <= x1; ix++) for (let iy = y0; iy <= y1; iy++) for (let iz = z0; iz <= z1; iz++) {
      const key = keyOf(ix, iy, iz)
      let list = cells.get(key)
      if (!list) { list = []; cells.set(key, list) }
      list.push(o); inserts++
    }
  }

  const cosAngle = Math.cos(opts.angleDeg * Math.PI / 180)
  const gapMax = opts.gapMm / 1000
  const coplanarMax = opts.coplanarMm / 1000
  const seamMax = opts.seamMm / 1000
  const minOverlap = opts.minAreaCm2 * 1e-4
  const selfMajor = opts.selfMajorCm2 * 1e-4

  const stats = { pairs: 0, planeHits: 0, overlapHits: 0, clipped: 0 }
  const findings = []
  const t0 = Date.now()
  for (const [key, list] of cells) {
    const [kx, ky, kz] = decode(key)
    for (let a = 0; a < list.length; a++) {
      const o1 = list[a], b1 = o1 * 6
      const n1x = N[o1 * 3], n1y = N[o1 * 3 + 1], n1z = N[o1 * 3 + 2], d1 = D[o1]
      const axAbs = Math.abs(n1x), ayAbs = Math.abs(n1y), azAbs = Math.abs(n1z)
      const axis = axAbs >= ayAbs && axAbs >= azAbs ? 0 : (ayAbs >= azAbs ? 1 : 2)
      const u0 = axis === 0 ? 2 : 0, v0 = axis === 0 ? 1 : (axis === 1 ? 2 : 1)
      for (let b = a + 1; b < list.length; b++) {
        const o2 = list[b], b2 = o2 * 6
        // Each pair is tested once, in the lexicographically smallest shared cell.
        const ix0 = Math.max(ranges[b1], ranges[b2]), iy0 = Math.max(ranges[b1 + 1], ranges[b2 + 1]), iz0 = Math.max(ranges[b1 + 2], ranges[b2 + 2])
        if (ix0 !== kx || iy0 !== ky || iz0 !== kz) continue
        stats.pairs++
        const dot = n1x * N[o2 * 3] + n1y * N[o2 * 3 + 1] + n1z * N[o2 * 3 + 2]
        if (dot < cosAngle) continue
        // Loose plane-offset prefilter; local gap is measured after clipping.
        if (Math.abs(d1 - D[o2]) > gapMax + opts.dSlackM) continue
        // 2D projected AABB overlap (parallel layers can be separated in depth).
        if (BBOX[b1 + u0] > BBOX[b2 + 3 + u0] + 1e-6 || BBOX[b2 + u0] > BBOX[b1 + 3 + u0] + 1e-6 ||
            BBOX[b1 + v0] > BBOX[b2 + 3 + v0] + 1e-6 || BBOX[b2 + v0] > BBOX[b1 + 3 + v0] + 1e-6) continue
        stats.planeHits++
        stats.clipped++
        const info = overlapPolygon(o1, o2, axis, P)
        if (!info || info.area < minOverlap) continue
        const gap = localGap(info, o1, o2, axis, P, N, D)
        if (gap > gapMax) continue
        stats.overlapHits++
        const sameGroup = GID[o1] === GID[o2]
        const sameFacing = SIDE[o1] * SIDE[o2] > 0
        const sameMat = FAM[o1] === FAM[o2] && STYLE[o1] === STYLE[o2] && TR[o1] === TR[o2] && TG[o1] === TG[o2] && TB[o1] === TB[o2]
        const cloth = FAM[o1] === 2 && FAM[o2] === 2 && CLOTH_KINDS.has(STYLE[o1]) && CLOTH_KINDS.has(STYLE[o2])
        const coplanar = gap <= coplanarMax
        let cls
        if (!sameGroup && sameFacing && coplanar && !sameMat) cls = 'critical'
        else if (sameFacing && cloth && (gap > seamMax || !sameMat)) cls = 'seam'
        else if (!sameGroup && sameFacing && coplanar) cls = 'major-cross'
        else if (!sameGroup && sameFacing) cls = 'near-cross'
        else if (!sameGroup && !sameFacing) cls = coplanar ? 'opposed-cross' : 'near-opposed-cross'
        else if (sameGroup && sameFacing && coplanar) cls = !sameMat && info.area >= selfMajor ? 'major-self' : (!sameMat ? 'minor-self' : 'duplicate-self')
        else if (sameGroup && sameFacing) cls = 'near-self'
        else cls = coplanar ? 'opposed-self' : 'near-opposed-self'

        // 3D overlap centroid (for reporting) and world location.
        let x, y, z
        if (axis === 0) { z = info.u; y = info.v; x = (d1 - n1y * y - n1z * z) / n1x }
        else if (axis === 1) { x = info.u; z = info.v; y = (d1 - n1x * x - n1z * z) / n1y }
        else { x = info.u; y = info.v; z = (d1 - n1x * x - n1y * y) / n1z }
        findings.push({ cls, area: info.area, gap, x, y, z, o1, o2, sameGroup, sameFacing, sameMat, cloth, coplanar, axis, dot })
      }
    }
  }
  const elapsedMs = Date.now() - t0
  return { findings, stats: { ...stats, cells: cells.size, inserts, skippedHuge, elapsedMs } }
}

// ---------------------------------------------------------------------------
// Aggregation & report
// ---------------------------------------------------------------------------
function pairKey(f, data) {
  const a = data.selected[data.GID[f.o1]].name, b = data.selected[data.GID[f.o2]].name
  return a <= b ? `${a} || ${b}` : `${b} || ${a}`
}

function aggregate(findings, data) {
  const classes = new Map(CLASS_ORDER.map(c => [c, { n: 0, area: 0, maxArea: 0, maxGap: 0, minGap: Infinity }]))
  const pairs = new Map()
  for (const f of findings) {
    const c = classes.get(f.cls)
    c.n++; c.area += f.area; c.maxArea = Math.max(c.maxArea, f.area); c.maxGap = Math.max(c.maxGap, f.gap); c.minGap = Math.min(c.minGap, f.gap)
    const key = pairKey(f, data)
    let p = pairs.get(key)
    if (!p) { p = { pair: key, classes: {} }; pairs.set(key, p) }
    let pc = p.classes[f.cls]
    if (!pc) pc = p.classes[f.cls] = { n: 0, area: 0, maxArea: 0, maxGap: 0, sample: null }
    pc.n++; pc.area += f.area; pc.maxArea = Math.max(pc.maxArea, f.area); pc.maxGap = Math.max(pc.maxGap, f.gap)
    if (!pc.sample || f.area > pc.sample.area) pc.sample = f
  }
  for (const c of classes.values()) if (c.minGap === Infinity) c.minGap = 0
  return { classes, pairs }
}

function groupLabel(f, data) {
  return data.selected[data.GID[f.o1]].name
}
function findingRecord(f, data) {
  const g1 = data.selected[data.GID[f.o1]], g2 = data.selected[data.GID[f.o2]]
  const m1 = materialOf(data.FAM[f.o1], data.STYLE[f.o1], data.TR[f.o1], data.TG[f.o1], data.TB[f.o1])
  const m2 = materialOf(data.FAM[f.o2], data.STYLE[f.o2], data.TR[f.o2], data.TG[f.o2], data.TB[f.o2])
  const n1 = [data.N[f.o1 * 3], data.N[f.o1 * 3 + 1], data.N[f.o1 * 3 + 2]]
  const normal = f.axis === 0 ? 'x' : f.axis === 1 ? 'y' : 'z'
  const planeD = data.D[f.o1]
  return {
    class: f.cls,
    room: roomOf(f.x, f.y, f.z),
    location: [round(f.x), round(f.y), round(f.z)],
    plane: { axis: normal, d: round(planeD), normal: n1.map(round) },
    gapMm: round(f.gap * 1000, 3),
    areaCm2: round(f.area * 1e4, 2),
    a: { group: g1.name, family: FAMILY_NAMES[data.FAM[f.o1]] ?? String(data.FAM[f.o1]), material: m1, triangle: f.o1, groupTriangle: data.TRI[f.o1] },
    b: { group: g2.name, family: FAMILY_NAMES[data.FAM[f.o2]] ?? String(data.FAM[f.o2]), material: m2, triangle: f.o2, groupTriangle: data.TRI[f.o2] },
    hint: HINTS[f.cls] || '',
  }
}

function round(v, digits = 3) {
  const m = 10 ** digits
  return Math.round(v * m) / m
}

function baselineOf(pairAgg, classes, opts) {
  const pairs = {}
  for (const [pair, entry] of Object.entries(pairAgg)) {
    const out = {}
    for (const cls of GATED_CLASSES) {
      const c = entry[cls]
      if (c && c.n > 0) out[cls] = { n: c.n, areaM2: round(c.area, 4) }
    }
    if (Object.keys(out).length) pairs[pair] = out
  }
  const totals = {}
  for (const cls of GATED_CLASSES) {
    const c = classes[cls]
    if (c && c.n > 0) totals[cls] = { n: c.n, areaM2: round(c.area, 4) }
  }
  return {
    version: TOOL_VERSION,
    tool: 'coplanar-check.mjs',
    generated: new Date().toISOString(),
    thresholds: {
      families: opts.families, gapMm: opts.gapMm, coplanarMm: opts.coplanarMm,
      seamMm: opts.seamMm, angleDeg: opts.angleDeg, minAreaCm2: opts.minAreaCm2,
      selfMajorCm2: opts.selfMajorCm2,
    },
    totals,
    pairs,
  }
}

function compareBaseline(current, base) {
  const gated = new Set(GATED_CLASSES)
  const regressions = [], improvements = []
  const basePairs = base.pairs || {}
  const currentPairs = current.pairs || {}
  const keys = new Set([...Object.keys(basePairs), ...Object.keys(currentPairs)])
  for (const key of keys) {
    const bp = basePairs[key] || {}, cp = currentPairs[key] || {}
    for (const cls of gated) {
      const b = bp[cls], c = cp[cls]
      const bn = b?.n || 0, cn = c?.n || 0
      const ba = b?.areaM2 || 0, ca = c?.areaM2 || 0
      const tolerance = Math.max(0.005, ba * 0.02) / 1 // m²
      if (cn > bn || ca > ba + tolerance) {
        regressions.push({ pair: key, class: cls, before: { n: bn, area: ba }, after: { n: cn, area: ca } })
      } else if (cn < bn || ca < ba - tolerance) {
        improvements.push({ pair: key, class: cls, before: { n: bn, area: ba }, after: { n: cn, area: ca } })
      }
    }
  }
  // Global totals catch findings that move between groups (e.g. renames) but grow.
  const totals = []
  for (const cls of gated) {
    const b = base.totals?.[cls] || { n: 0, areaM2: 0 }
    const c = current.totals?.[cls] || { n: 0, areaM2: 0 }
    if (c.n > b.n || c.areaM2 > b.areaM2 + Math.max(0.01, b.areaM2 * 0.02)) {
      const already = regressions.some(r => r.class === cls)
      if (!already) totals.push({ class: cls, before: b, after: c })
    }
  }
  return { regressions, improvements, totals }
}

function priority(f, data) {
  const rank = CLASS_ORDER.indexOf(f.cls)
  return rank * 1e9 - f.area
}

function clustersByClass(findings, data, agg) {
  const out = []
  for (const cls of CLUSTER_CLASSES) {
    const list = findings.filter(f => f.cls === cls).sort((a, b) => b.area - a.area)
    if (!list.length) continue
    const seen = new Map()
    for (const f of list) {
      const key = pairKey(f, data)
      let s = seen.get(key)
      if (!s) { s = { n: 0, area: 0, maxArea: 0, maxGap: 0, sample: f }; seen.set(key, s) }
      s.n++; s.area += f.area; s.maxArea = Math.max(s.maxArea, f.area); s.maxGap = Math.max(s.maxGap, f.gap)
      if (f.area > s.sample.area) s.sample = f
    }
    out.push({ cls, clusters: [...seen.entries()].map(([pair, s]) => ({ pair, ...s })).sort((a, b) => b.area - a.area) })
  }
  return out
}

function printReport(report, opts, stdout = process.stdout) {
  const w = s => stdout.write(s + '\n')
  if (opts.quiet) {
    w(`coplanar-check: ${report.scene.triangles.toLocaleString('en-US')} tris scanned; ` +
      GATED_CLASSES.map(c => `${c}=${report.classes[c].n}`).join(' ') + `; ${report.result.verdict}`)
    return
  }
  w(`coplanar-check ${TOOL_VERSION} — baked scene coplanar / near-surface audit`)
  w(`resources: ${report.resources}`)
  w(`scene: ${report.scene.vertices.toLocaleString('en-US')} vertices, ${report.scene.triangles.toLocaleString('en-US')} triangles, ${report.scene.batches} batches`)
  w(`scan: ${report.scene.groups} batches, ${report.scene.familyTriangles.toLocaleString('en-US')} triangles in families [${report.options.families.join(',')}] → ${report.scene.scanned.toLocaleString('en-US')} after ${report.options.minAreaCm2} cm² area filter`)
  w(`thresholds: coplanar ≤${report.options.coplanarMm} mm, near ≤${report.options.gapMm} mm, angle ≤${report.options.angleDeg}°, overlap ≥${report.options.minAreaCm2} cm², fabric seam >${report.options.seamMm} mm, major-self ≥${report.options.selfMajorCm2} cm²`)
  w(`grid: ${report.stats.cells.toLocaleString('en-US')} cells, ${report.stats.inserts.toLocaleString('en-US')} inserts${report.stats.skippedHuge ? `, ${report.stats.skippedHuge} oversized tris` : ''}; ${report.stats.pairs.toLocaleString('en-US')} candidate pairs, ${report.stats.planeHits.toLocaleString('en-US')} parallel/AABB candidates, ${report.stats.overlapHits.toLocaleString('en-US')} overlapping (${report.stats.elapsedMs} ms)`)
  w('')
  w('Classification')
  w('  class            count      area m²   max area cm²  max gap mm   meaning')
  for (const cls of CLASS_ORDER) {
    const c = report.classes[cls]
    w(`  ${cls.padEnd(16)} ${String(c.n).padStart(6)}  ${c.area.toFixed(3).padStart(10)}  ${c.maxAreaCm2.toFixed(1).padStart(11)}  ${c.maxGapMm.toFixed(3).padStart(10)}   ${CLASS_NOTE[cls]}`)
  }
  w('')
  w('Clusters (gated classes; priority order)')
  for (const { cls, clusters } of report.clusters) {
    w(`  [${cls}]`)
    for (const c of clusters.slice(0, opts.pairs)) {
      const rec = c.sample
      w(`    ${String(c.n).padStart(4)}× ${c.area.toFixed(3).padStart(8)} m² max ${(c.maxArea * 1e4).toFixed(0).padStart(6)} cm² gap ${(c.maxGap * 1000).toFixed(2).padStart(5)} mm @ ${rec.location.map(v => v.toFixed(2)).join(',')} [${rec.room}]`)
      w(`         ${c.pair}`)
      w(`         ${rec.a.material}  vs  ${rec.b.material}`)
    }
    if (clusters.length > opts.pairs) w(`    … ${clusters.length - opts.pairs} more clusters (see --json)`)
  }
  w('')
  w(`Warnings (top ${opts.top} by class priority, then area)`)
  for (let i = 0; i < report.warnings.length; i++) {
    const r = report.warnings[i]
    w(`  W${String(i + 1).padStart(2, '0')} ${r.class.padEnd(14)} area ${String(r.areaCm2).padStart(8)} cm² gap ${r.gapMm.toFixed(3)} mm @ (${r.location.map(v => v.toFixed(3)).join(', ')}) plane ${r.plane.axis}=${r.plane.d.toFixed(3)} room=${r.room}`)
    w(`      A ${r.a.group} | ${r.a.material} | tri ${r.a.triangle} (group tri ${r.a.groupTriangle})`)
    w(`      B ${r.b.group} | ${r.b.material} | tri ${r.b.triangle} (group tri ${r.b.groupTriangle})`)
    if (r.hint) w(`      → ${r.hint}`)
  }
  if (report.warnings.length === 0) w('  (none above thresholds)')
  w('')
  w('Budget / baseline')
  w(`  ${report.result.detail}`)
  w(`Result: ${report.result.verdict} (exit ${report.result.exitCode})`)
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
function main() {
  let opts
  try {
    opts = parseArgs(process.argv.slice(2))
  } catch (error) {
    process.stderr.write(`coplanar-check: ${error.message}\n\n${usage()}\n`)
    process.exit(2)
  }
  if (opts.help) { process.stdout.write(usage() + '\n'); process.exit(0) }

  const resources = path.resolve(opts.resources)
  let data
  try {
    data = loadScene(resources, opts)
  } catch (error) {
    process.stderr.write(`coplanar-check: ${error.message}\n`)
    process.exit(2)
  }
  const scanResult = scan(data, opts)
  const agg = aggregate(scanResult.findings, data)

  // Build the report object.
  const findingsByClass = new Map(CLASS_ORDER.map(c => [c, []]))
  for (const f of scanResult.findings) findingsByClass.get(f.cls).push(f)
  const classes = {}
  for (const cls of CLASS_ORDER) {
    const c = agg.classes.get(cls)
    classes[cls] = { n: c.n, area: c.area, areaM2: round(c.area, 4), maxAreaCm2: round(c.maxArea * 1e4, 2), maxGapMm: round(c.maxGap * 1000, 3) }
  }
  const sorted = [...scanResult.findings].sort((a, b) => priority(a, data) - priority(b, data))
  const warnings = sorted.slice(0, opts.top).map(f => findingRecord(f, data))
  const allGated = sorted.filter(f => GATED_CLASSES.includes(f.cls))
  const pairAgg = {}
  for (const [pair, p] of agg.pairs) {
    const entry = {}
    for (const cls of GATED_CLASSES) {
      const c = p.classes[cls]
      if (c && c.n > 0) entry[cls] = { n: c.n, area: c.area, maxArea: c.maxArea, maxGap: c.maxGap, sample: c.sample }
    }
    if (Object.keys(entry).length) pairAgg[pair] = entry
  }
  const clusters = clustersByClass(scanResult.findings, data, agg).map(({ cls, clusters }) => ({
    cls, clusters: clusters.map(c => ({
      pair: c.pair, n: c.n, area: c.area, maxArea: c.maxArea, maxGap: c.maxGap,
      sample: findingRecord(c.sample, data),
    })),
  }))

  const report = {
    version: TOOL_VERSION,
    resources,
    scene: {
      vertices: data.scene.nv, triangles: data.scene.ni / 3, batches: data.scene.groups.length,
      groups: data.selected.length, familyTriangles: data.totalTris, scanned: data.t,
      skippedTiny: data.skippedTiny, skippedBad: data.skippedBad,
    },
    options: {
      families: opts.families, gapMm: opts.gapMm, coplanarMm: opts.coplanarMm, seamMm: opts.seamMm,
      angleDeg: opts.angleDeg, minAreaCm2: opts.minAreaCm2, selfMajorCm2: opts.selfMajorCm2,
      cellM: opts.cellM, top: opts.top, pairs: opts.pairs,
    },
    stats: scanResult.stats,
    classes,
    warnings,
    clusters,
    // internal handles (stripped from JSON)
    data,
    _pairAgg: pairAgg,
  }

  // Evaluate criteria.
  const failures = []
  const notes = []
  if (opts.strict) {
    for (const cls of GATED_CLASSES) {
      const n = classes[cls].n
      if (n > 0) failures.push(`${cls}: ${n} > 0 (--strict)`)
    }
  }
  for (const [cls, budget] of Object.entries(opts.budgets)) {
    if (classes[cls].n > budget) failures.push(`${cls}: ${classes[cls].n} > budget ${budget}`)
  }
  if (opts.budgetCriticalArea !== null && classes.critical.area > opts.budgetCriticalArea) {
    failures.push(`critical area: ${classes.critical.area.toFixed(3)} m² > budget ${opts.budgetCriticalArea} m²`)
  }
  let comparison = null
  if (opts.baseline) {
    let base
    try { base = JSON.parse(fs.readFileSync(opts.baseline, 'utf8')) } catch (error) { process.stderr.write(`coplanar-check: cannot read baseline ${opts.baseline}: ${error.message}\n`); process.exit(2) }
    if (base.tool && base.tool !== 'coplanar-check.mjs') { process.stderr.write(`coplanar-check: ${opts.baseline} is not a coplanar-check baseline\n`); process.exit(2) }
    const cur = { pairs: {}, totals: {} }
    for (const [pair, entry] of Object.entries(pairAgg)) {
      cur.pairs[pair] = {}
      for (const cls of GATED_CLASSES) if (entry[cls]) cur.pairs[pair][cls] = { n: entry[cls].n, areaM2: entry[cls].area }
    }
    for (const cls of GATED_CLASSES) cur.totals[cls] = { n: classes[cls].n, areaM2: classes[cls].area }
    comparison = compareBaseline(cur, base)
    for (const r of comparison.regressions) failures.push(`baseline regression ${r.class}: ${r.pair} n ${r.before.n}→${r.after.n}, area ${r.before.area.toFixed(3)}→${r.after.area.toFixed(3)} m²`)
    for (const t of comparison.totals) failures.push(`baseline total regression ${t.class}: n ${t.before.n}→${t.after.n}, area ${t.before.areaM2}→${t.after.areaM2} m²`)
    if (comparison.improvements.length) notes.push(`${comparison.improvements.length} pair/class improvements vs baseline`)
    if (base.thresholds && JSON.stringify(base.thresholds) !== JSON.stringify({
      families: opts.families, gapMm: opts.gapMm, coplanarMm: opts.coplanarMm, seamMm: opts.seamMm,
      angleDeg: opts.angleDeg, minAreaCm2: opts.minAreaCm2, selfMajorCm2: opts.selfMajorCm2,
    })) notes.push('baseline thresholds differ from current thresholds')
  }
  if (opts.writeBaseline) {
    try {
      fs.mkdirSync(path.dirname(path.resolve(opts.writeBaseline)), { recursive: true })
      fs.writeFileSync(opts.writeBaseline, JSON.stringify(baselineOf(pairAgg, classes, opts), null, 2) + '\n')
      notes.push(`wrote baseline ${opts.writeBaseline}`)
    } catch (error) { process.stderr.write(`coplanar-check: cannot write baseline: ${error.message}\n`); process.exit(2) }
  }

  const verdict = failures.length ? 'FAIL' : 'PASS'
  const exitCode = failures.length ? 1 : 0
  const detailLines = []
  if (failures.length) {
    for (const f of failures) detailLines.push(`FAIL  ${f}`)
  } else if (opts.strict || opts.baseline || Object.keys(opts.budgets).length || opts.budgetCriticalArea !== null) {
    detailLines.push('all configured criteria satisfied')
  } else {
    detailLines.push('warning-only run (no --strict / --budget-* / --baseline); warnings above do not fail the run')
  }
  for (const n of notes) detailLines.push(`note  ${n}`)
  report.result = { verdict, exitCode, failures, notes, detail: detailLines.join('\n  ') }

  // Strip internal handles for JSON.
  const jsonReport = {
    version: report.version,
    resources: report.resources,
    scene: report.scene,
    options: report.options,
    stats: report.stats,
    classes: report.classes,
    clusters: report.clusters,
    warnings: report.warnings,
    result: report.result,
  }
  if (opts.jsonOut) {
    try {
      fs.mkdirSync(path.dirname(path.resolve(opts.jsonOut)), { recursive: true })
      fs.writeFileSync(opts.jsonOut, JSON.stringify(jsonReport, null, 2) + '\n')
    } catch (error) { process.stderr.write(`coplanar-check: cannot write ${opts.jsonOut}: ${error.message}\n`); process.exit(2) }
  }
  if (opts.json) process.stdout.write(JSON.stringify(jsonReport, null, 2) + '\n')
  else printReport(report, opts)
  process.exit(exitCode)
}

main()
