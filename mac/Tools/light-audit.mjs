#!/usr/bin/env node
// Read-only audit of the baked light table, the 16-slot light grid and the
// match between lamp positions and the fixtures that are actually drawn.
//
//   node mac/Tools/light-audit.mjs [--json] [--out file] [--legacy]
//                                  [--dump] [--quiet]
//
// Default mode audits the current source (lounge lights come from
// `Rain lounge` fittings once lounge.js exports them, otherwise the legacy
// 13 hand-written entries are reported). `--legacy` applies the old
// extraction rules to the current fixtures (13 hand-written lounge entries,
// local-y type inference, 43 m global weight grid); fixture positions and the
// two new court lanterns still come from today's scene, so exact pre-fix
// numbers (309 lights, 1,724 full cells, 1,019 mixed cells) are pinned in
// /tmp/caperain-opt/light-placement/audit-baseline.json from before the
// migration. Use --legacy to compare extraction/grid policy, not as a
// byte-exact baseline.
//
// The light-table contract implemented here is also the contract bake.mjs
// emits: `scene.json.lights` stays an array of 8 floats
//   [x, y, z, power, profile, radius, 0, 0]
// where `power` is the final lamp power, `profile` is 0 wide/omni (fabric
// shade, bare lamp, linear strip, wall band), 1 recessed downlight and 2
// path light, and `radius` is the effective emitting radius in metres.
// A room's `userData.fittings` tuple may be `[x,y,z,power]` (legacy, type is
// inferred from local y and power is multiplied by 1.58/1.72) or
// `[x,y,z,power,profile,radius]` (explicit, power is final).
//
// The grid is 27 x 10 x 36 cells of 1.5 m with 16 slots per cell. Every
// selected light is within 29 m of the cell centre (same R^2 as Light.metal)
// and interior cells list lights of their own room first, then exterior
// lights; lights of another interior room are never placed in the bin.

import * as T from 'three'
import fs from 'node:fs'
import {fileURLToPath} from 'node:url'
import {dirname, resolve} from 'node:path'
import {estate} from '../Scene/estate.js'
import {gym} from '../Models/Gym.js'
import {masonry} from '../Models/Masonry.js'
import {halls, floorY, pier, spine, east, north, south, sill, stair} from '../Scene/plan.js'

const here = dirname(fileURLToPath(import.meta.url))

// Grid geometry shared with Light.metal. x/z cells are not aligned with the
// house walls, so a cell near a vertical wall still touches the rooms on both
// sides. y = -3.10 puts a cell boundary at 4.40 m: the 4.44 m upper floor lies
// 4 cm inside the upper cell, so no cell spans the two storeys. (With y = -3
// the 3.00-4.50 cell held both the lower room's ceiling band and the upper
// floor; resolving that with a room union made one 16-slot own list serve both
// floors and let lower-room lights displace the upper room's own lights.)
export const GRID = {nx: 27, ny: 10, nz: 36, slots: 16, cell: 1.5, origin: [-9, -3.10, -27]}
export const RADIUS2 = 29
export const PROFILES = Object.freeze({omni: 0, downlight: 1, path: 2})
export const LEGACY = Object.freeze({
  omniRadius: .148, downlightRadius: .066,
  omniGain: 1.58, downlightGain: 1.72,
  height: 2.82, bakeRadius2: 43
})
export const SHADE_KINDS = Object.freeze(new Set(['shade', 'diffuser', 'cove']))
// Drawn light sources a lamp position is expected to sit on. `cove` is an
// architectural recessed strip, not a lamp fixture, so a downlight next to
// one still counts as a ghost light.
export const FIXTURE_KINDS = Object.freeze(new Set(['lit', 'shade', 'diffuser', 'lens']))

// Fine-grained rooms. `roomOf` uses estate coordinates and is the single
// classification shared by the grid builder and the audit.
export const ROOMS = Object.freeze({
  0: 'outdoor', 1: '听雨客厅', 2: '茗香茶室', 3: '雨庭会客厅', 4: '临海主卧',
  5: '岛台厨房', 6: '海景餐厅', 7: '藏书室', 8: '雨庭浴室', 9: '衣帽间',
  10: '影音室', 11: '花园客卧', 12: '海风画室', 13: '天井楼梯',
  14: '海景健身房', 15: '上层走廊'
})

export function roomOf(x, y, z) {
  if (x < pier) {
    // Rain court: tea room on the west, reception on the east, master
    // bedroom above the reception only (the tea room has a roof, not a room).
    if (z >= north && z <= sill) {
      if (y >= 4.44 && y <= 7.45) return x >= 6.28 && x <= 15.53 ? 4 : 0
      if (y >= .96 && y <= 3.97) return x >= .54 && x <= 15.53 ? (x < 6.215 ? 2 : 3) : 0
      return 0
    }
    if (z >= 18.6 && z <= 26.02 && x > .54 && x < 12.56 && y >= 3.6 && y <= 7.5) return 1
    return 0
  }
  if (x > east || z > 26.02 || z < north) return 0
  if (z >= 18.6) return y >= 4.44 && y <= 7.45 ? 14 : 0 // gym bay
  if (z < sill) return y >= .96 && y <= 7.45 ? 13 : 0 // stair hall and void
  if (x >= spine) return z <= 18.58 && ((y >= .96 && y <= 3.97) || (y >= 4.44 && y <= 7.45)) ? 15 : 0
  if (y >= .96 && y <= 3.97) {
    for (let r = 0; r < 4; r++) if (z >= halls[r] + .083 && z <= halls[r + 1] - .083) return 5 + r
  }
  if (y >= 4.44 && y <= 7.45) {
    for (let r = 0; r < 4; r++) if (z >= halls[r] + .083 && z <= halls[r + 1] - .083) return 9 + r
  }
  return 0
}

// Vertical extent (floor .. ceiling) of each room, in world y. The stair hall
// and the upper gallery span both storeys.
const ROOM_FLOOR = Object.freeze({
  1: [3.6, 7.5], 2: [.96, 3.97], 3: [.96, 3.97], 4: [4.44, 7.45],
  5: [.96, 3.97], 6: [.96, 3.97], 7: [.96, 3.97], 8: [.96, 3.97],
  9: [4.44, 7.45], 10: [4.44, 7.45], 11: [4.44, 7.45], 12: [4.44, 7.45],
  13: [.96, 7.45], 14: [4.44, 7.45], 15: [.96, 7.45]
})

// Rooms that occupy exactly one storey. Rooms 1, 13 and 15 span bands that
// cross the 4.44 m floor line (lounge / open stair / corridor), so they are
// not used to decide whether a cell mixes two storeys. A cell must never hold
// a lower-only room here together with an upper-only room.
export const LOWER_ROOMS = Object.freeze([2, 3, 5, 6, 7, 8])
export const UPPER_ROOMS = Object.freeze([4, 9, 10, 11, 12, 14])
export function crossesFloors(rooms) {
  return rooms.some(r => LOWER_ROOMS.includes(r)) && rooms.some(r => UPPER_ROOMS.includes(r))
}

// x/z cells are wider than the wall bands and do not line up with the wing
// partitions, so a cell near a vertical wall can touch the rooms on both
// sides. The cell's rooms are the union of the non-zero `roomOf` results at
// its centre and at its eight inset corners; the grid builder lists every
// room in that union, own first then outdoor. With the y origin at -3.10 the
// union never mixes the two storeys; `crossesFloors` lets the audit report a
// regression if a cell ever holds a lower-only and an upper-only room.
export const CELL_ROOM_INSET = .005
export function cellRoomsAt(b) {
  const [cx, cy, cz] = cellCentre(b)
  const h = GRID.cell / 2 - CELL_ROOM_INSET
  const set = new Set()
  for (const dx of [-h, h]) for (const dy of [-h, h]) for (const dz of [-h, h]) {
    const r = roomOf(cx + dx, cy + dy, cz + dz)
    if (r) set.add(r)
  }
  const r0 = roomOf(cx, cy, cz)
  if (r0) set.add(r0)
  return [...set].sort((a, b) => a - b)
}

// Weight reference height for a room inside a multi-room cell: the midpoint
// of the room's vertical overlap with the cell. Wall-adjacent cells can pair
// the stair well with rooms of a different vertical extent, so each room's
// lights are ranked against the surface they actually light.
function cellRoomRefY(rid, cy) {
  const bounds = ROOM_FLOOR[rid]
  if (!bounds) return cy
  const lo = Math.max(bounds[0], cy - GRID.cell / 2)
  const hi = Math.min(bounds[1], cy + GRID.cell / 2)
  return lo < hi ? (lo + hi) / 2 : cy
}

// The 45 architectural downlights whose fixtures are built by Masonry.js
// soffits()/steps() but whose effective sources still live in bake.mjs.
// They already sit 3-7 cm below a drawn lens; keep them here until Masonry
// exports them itself.
const ARCH_ROWS = [
  // [z, y, xs, power, radius]
  [17.54, 7.124, [1.7, 3.94, 5.55, 6.84, 8.43, 10.5], .93, .067],
  [-10.86, 3.911, [1.34, 4.61, 6.235, 8.74, 11.43, 13.94, 15.47], .93, .067],
  [-10.04, 7.41, Array.from({length: 8}, (_, j) => 6.36 + j * 1.207), 1.26, .067]
]
function archDownlights() {
  const out = []
  for (const [z, y, xs, power, radius] of ARCH_ROWS) {
    for (const x of xs) out.push({x, y, z, power, profile: 1, radius, source: 'arch-soffit'})
  }
  for (let z = -10.35; z < 18.58; z += 2.46) {
    for (const y of [3.93, 7.417]) out.push({x: 15.27, y, z, power: 1.316, profile: 1, radius: .065, source: 'arch-eave'})
  }
  return out
}

// The 13 hand-written Rain lounge lamps that the legacy baker emits instead
// of reading the lounge fittings. Kept only for --legacy and for the
// transition before opt-data-core exports them from lounge.js.
const LEGACY_LOUNGE = [
  [1.12, 1.49, 23.28, .95], [4.62, 1.31, 25.28, .67], [3.38, 3.36, 21.78, 2.4],
  [6.19, 3.38, 20.36, 1.92], [6.19, 3.38, 24.77, 1.93], [9.75, 2.04, 21.94, 1.22],
  [8.72, 1.92, 21.94, .95], [10.78, 1.92, 21.94, .95], [10.28, 3.33, 24.26, 2.21],
  [.89, 3.19, 20.97, .78], [.89, 3.19, 23.52, .88], [11.82, 3.19, 23.96, 1.1],
  [11.82, 3.19, 20.12, .89]
].map(([x, y, z, w]) => ({x, y: y + 3.7, z, power: w, profile: y > 1.9 ? 1 : 0, radius: y > 3 ? .067 : .18, source: 'lounge-hardcoded'}))

function classifyMesh(m) {
  const g = m.geometry, a = g?.attributes
  if (!m.isMesh || !m.visible || !a?.position) return null
  if (m.userData.pane) return {family: 11, code: null}
  if (a.style) return {family: 1, code: i => a.style.getX(i)}
  if (a.tint) return {family: 2, code: i => a.detail?.getX(i)}
  return {family: 3, code: null}
}

const EMISSIVE_CODES = {2: {6: 'lit', 14: 'shade', 15: 'diffuser', 16: 'cove'}, 1: {3: 'lens'}}

export function buildScene({withMasonry = true} = {}) {
  const scene = new T.Scene(), U = {lamps: {value: []}}
  estate(scene, U)
  gym(scene, U)
  if (!withMasonry) return {scene, U, facadeLights: []}
  const facadeLights = masonry(scene, U)
  scene.updateMatrixWorld(true)
  return {scene, U, facadeLights}
}

// Collect the light table from the scene with the bake contract.
// Returns plain records; `source`/`room`/`local` are audit metadata only.
export function collectLights(scene, U, facadeLights, {legacy = false} = {}) {
  const lights = []
  let legacyFittings = 0, explicitFittings = 0
  const add = (x, y, z, power, profile, radius, source, extra = {}) => {
    if (![x, y, z, power].every(Number.isFinite) || power <= 0) return
    lights.push({x, y, z, power, profile, radius, source, room: roomOf(x, y, z), ...extra})
  }
  for (const args of facadeLights) {
    const [x, y, z, power, profile = 0, radius = .06] = args
    add(x, y, z, power, profile, radius, 'facade')
  }
  for (const v of U.lamps.value) add(v.x, v.y, v.z, .59, PROFILES.path, .092, 'lamp')
  const lounge = scene.getObjectByName('Rain lounge')
  const loungeHasFittings = !!lounge?.userData?.fittings?.length
  if (legacy || !loungeHasFittings) {
    for (const l of LEGACY_LOUNGE) add(l.x, l.y, l.z, l.power, l.profile, l.radius, l.source)
  }
  for (const l of archDownlights()) add(l.x, l.y, l.z, l.power, l.profile, l.radius, l.source)
  scene.traverse(m => {
    if (!m.isMesh || !m.visible) return
    const fittings = m.userData.fittings
    if (!fittings?.length) return
    if (legacy && m.name === 'Rain lounge') return // old baker ignored them
    for (let i = 0; i < fittings.length; i++) {
      const t = fittings[i]
      const [x, y, z, w] = t
      if (!(w > 0)) continue
      let profile, radius, power, legacy = false
      if (!legacy && t.length >= 6 && Number.isFinite(t[4]) && Number.isFinite(t[5])) {
        profile = t[4]; radius = t[5]; power = w
        explicitFittings++
      } else {
        // Legacy extraction: type from local height and the old power gain,
        // regardless of whether the tuple carries explicit fields now.
        const down = y > LEGACY.height
        profile = down ? 1 : 0
        radius = down ? LEGACY.downlightRadius : LEGACY.omniRadius
        // Explicit rows carry final power; legacy rows carry raw power.
        power = t.length >= 6 && Number.isFinite(t[4]) && Number.isFinite(t[5])
          ? w : w * (down ? LEGACY.downlightGain : LEGACY.omniGain)
        legacyFittings++
        legacy = true
      }
      add(x + m.position.x, y + m.position.y, z + m.position.z, power, profile, radius,
        m.name, {local: [x, y, z], fitting: i, legacy})
    }
  })
  return {lights, loungeSource: legacy || !loungeHasFittings ? 'hardcoded' : 'fittings', legacyFittings, explicitFittings}
}

export function lightRecords(lights) {
  return lights.map(l => [l.x, l.y, l.z, l.power, l.profile, l.radius, 0, 0])
}

function weightOf(l, dx, dy, dz, d2) {
  // Current bake weighting: inverse-square-ish, with a downlight bias towards
  // cells below the fixture. Kept for continuity; room isolation does the
  // actual partitioning.
  return l.power / (1 + d2) * (l.profile === PROFILES.downlight ? (.4 + Math.max(0, dy) / Math.sqrt(.01 + d2)) : 1)
}

export function gridCellIndex(x, y, z) {
  const q = [x, y, z].map((v, k) => Math.max(0, Math.min([GRID.nx, GRID.ny, GRID.nz][k] - 1,
    Math.floor((v - GRID.origin[k]) / GRID.cell))))
  return (q[2] * GRID.ny + q[1]) * GRID.nx + q[0]
}
export function cellCentre(b) {
  const x = b % GRID.nx, y = Math.floor(b / GRID.nx) % GRID.ny, z = Math.floor(b / (GRID.nx * GRID.ny))
  return [(x + .5) * GRID.cell + GRID.origin[0], (y + .5) * GRID.cell + GRID.origin[1], (z + .5) * GRID.cell + GRID.origin[2]]
}

// Build the 16-slot bins. `legacy` reproduces the old 43 m global grid.
// With `detail` the candidate list of every cell is returned for auditing.
export function buildLightGrid(lights, {legacy = false, detail = false} = {}) {
  const n = GRID.nx * GRID.ny * GRID.nz, slots = GRID.slots
  const bins = new Uint16Array(n * slots).fill(65535)
  const R2 = legacy ? LEGACY.bakeRadius2 : RADIUS2
  const room = new Uint8Array(n)
  const cellRooms = new Array(n)
  const candidates = detail ? new Array(n) : null
  const lightRoom = lights.map(l => l.room ?? roomOf(l.x, l.y, l.z))
  for (let b = 0; b < n; b++) {
    const [cx, cy, cz] = cellCentre(b)
    // `room` keeps the centre classification (used by the report's room
    // samples); the bin partition uses every room the cell touches.
    room[b] = roomOf(cx, cy, cz)
    const rs = legacy ? [] : cellRoomsAt(b)
    cellRooms[b] = rs
    const own = [], ext = [], all = []
    for (let i = 0; i < lights.length; i++) {
      const l = lights[i]
      const lr = lightRoom[i]
      const dx = l.x - cx, dy = l.y - cy, dz = l.z - cz
      const d2 = dx * dx + dy * dy + dz * dz
      if (d2 > R2) continue
      // Downlights do not reach cells more than 1.09 m below or 4.25 m
      // above them; keeps dead slots out of the table.
      if (l.profile === PROFILES.downlight && (dy < -1.09 || dy > 4.25)) continue
      let entry
      if (rs.length && rs.includes(lr)) {
        const ry = cellRoomRefY(lr, cy)
        const wdy = l.y - ry
        entry = {id: i, weight: weightOf(l, dx, wdy, dz, dx * dx + wdy * wdy + dz * dz), d2}
      } else {
        entry = {id: i, weight: weightOf(l, dx, dy, dz, d2), d2}
      }
      if (detail) entry.room = lr
      if (rs.length) {
        if (rs.includes(lr)) { own.push(entry); if (detail) all.push(entry) }
        else if (lr === 0) { ext.push(entry); if (detail) all.push(entry) }
      } else {
        // Exterior cells (and the legacy global grid) rank every light by
        // the centre weight; interior rooms do not leak into each other.
        all.push(entry)
      }
    }
    let list
    if (rs.length) {
      own.sort((a, b) => b.weight - a.weight)
      ext.sort((a, b) => b.weight - a.weight)
      list = own.concat(ext)
    } else {
      all.sort((a, b) => b.weight - a.weight)
      list = all
    }
    const take = Math.min(slots, list.length)
    for (let j = 0; j < take; j++) bins[b * slots + j] = list[j].id
    if (detail) candidates[b] = {own: own.length, ext: ext.length, total: list.length, rooms: rs, list}
  }
  return {bins, room, cellRooms, candidates, lightRoom, slots}
}

// --- Emissive surface geometry -------------------------------------------
// Fixture proximity is measured against drawn emitting triangles: family 2
// finishes lit/shade/diffuser/cove (6/14/15/16) and family 1 lens (3).
function collectEmissive(scene) {
  const tris = [] // {kind, a:[x,y,z], b, c, lo, hi, cx, cy, cz, radius}
  const v = new T.Vector3()
  scene.traverse(m => {
    const cls = classifyMesh(m)
    if (!cls || !EMISSIVE_CODES[cls.family]) return
    const g = m.geometry, a = g.attributes, ix = g.index?.array, n = a.position.count, code = cls.code
    if (!code) return
    const mw = m.matrixWorld
    const pos = new Float64Array(n * 3)
    for (let i = 0; i < n; i++) {
      v.fromBufferAttribute(a.position, i).applyMatrix4(mw)
      const j = i * 3
      // The whole mesh shares a finish only for our emissive sets except
      // multi-material room meshes, so per-triangle kind is resolved below.
      pos[j] = v.x; pos[j + 1] = v.y; pos[j + 2] = v.z
    }
    const count = ix ? ix.length : n
    for (let i = 0; i < count; i += 3) {
      const ia = ix ? ix[i] : i, ib = ix ? ix[i + 1] : i + 1, ic = ix ? ix[i + 2] : i + 2
      const triKind = EMISSIVE_CODES[cls.family][code(ia)]
      if (!triKind) continue
      if (EMISSIVE_CODES[cls.family][code(ib)] !== triKind || EMISSIVE_CODES[cls.family][code(ic)] !== triKind) continue
      const A = [pos[ia * 3], pos[ia * 3 + 1], pos[ia * 3 + 2]]
      const B = [pos[ib * 3], pos[ib * 3 + 1], pos[ib * 3 + 2]]
      const C = [pos[ic * 3], pos[ic * 3 + 1], pos[ic * 3 + 2]]
      const cx = (A[0] + B[0] + C[0]) / 3, cy = (A[1] + B[1] + C[1]) / 3, cz = (A[2] + B[2] + C[2]) / 3
      let r = 0
      for (const P of [A, B, C]) r = Math.max(r, Math.hypot(P[0] - cx, P[1] - cy, P[2] - cz))
      tris.push({kind: triKind, A, B, C, lo: [Math.min(A[0], B[0], C[0]), Math.min(A[1], B[1], C[1]), Math.min(A[2], B[2], C[2])],
        hi: [Math.max(A[0], B[0], C[0]), Math.max(A[1], B[1], C[1]), Math.max(A[2], B[2], C[2])], cx, cy, cz, radius: r})
    }
  })
  return tris
}

function segmentPointDist2(p, a, b, c) {
  // Closest point on triangle (Ericson, Real-Time Collision Detection).
  const abx = b[0] - a[0], aby = b[1] - a[1], abz = b[2] - a[2]
  const acx = c[0] - a[0], acy = c[1] - a[1], acz = c[2] - a[2]
  const apx = p[0] - a[0], apy = p[1] - a[1], apz = p[2] - a[2]
  const d1 = abx * apx + aby * apy + abz * apz, d2 = acx * apx + acy * apy + acz * apz
  if (d1 <= 0 && d2 <= 0) return apx * apx + apy * apy + apz * apz
  const bpx = p[0] - b[0], bpy = p[1] - b[1], bpz = p[2] - b[2]
  const d3 = abx * bpx + aby * bpy + abz * bpz, d4 = acx * bpx + acy * bpy + acz * bpz
  if (d3 >= 0 && d4 <= d3) return bpx * bpx + bpy * bpy + bpz * bpz
  const vc = d1 * d4 - d3 * d2
  if (vc <= 0 && d1 >= 0 && d3 <= 0) {
    const v = d1 / (d1 - d3), qx = apx - v * abx, qy = apy - v * aby, qz = apz - v * abz
    return qx * qx + qy * qy + qz * qz
  }
  const cpx = p[0] - c[0], cpy = p[1] - c[1], cpz = p[2] - c[2]
  const d5 = abx * cpx + aby * cpy + abz * cpz, d6 = acx * cpx + acy * cpy + acz * cpz
  if (d6 >= 0 && d5 <= d6) return cpx * cpx + cpy * cpy + cpz * cpz
  const vb = d5 * d2 - d1 * d6
  if (vb <= 0 && d2 >= 0 && d6 <= 0) {
    const w = d2 / (d2 - d6), qx = apx - w * acx, qy = apy - w * acy, qz = apz - w * acz
    return qx * qx + qy * qy + qz * qz
  }
  const va = d3 * d6 - d5 * d4
  if (va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0) {
    const w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
    const qx = bpx - w * (c[0] - b[0]), qy = bpy - w * (c[1] - b[1]), qz = bpz - w * (c[2] - b[2])
    return qx * qx + qy * qy + qz * qz
  }
  const denom = 1 / (va + vb + vc), v = vb * denom, w = vc * denom
  const qx = apx - abx * v - acx * w, qy = apy - aby * v - acy * w, qz = apz - abz * v - acz * w
  return qx * qx + qy * qy + qz * qz
}

function nearestEmissive(lights, tris, cap = 3) {
  const cap2 = cap * cap
  return lights.map(l => {
    let best = null, bestD2 = cap2, shade = null, shadeD2 = cap2
    const local = []
    for (const t of tris) {
      const ddx = l.x - t.cx, ddy = l.y - t.cy, ddz = l.z - t.cz
      const lim = Math.sqrt(Math.max(bestD2, shadeD2)) + t.radius
      if (FIXTURE_KINDS.has(t.kind) && ddx * ddx + ddy * ddy + ddz * ddz < .85 * .85) local.push(t)
      if (ddx * ddx + ddy * ddy + ddz * ddz > lim * lim) continue
      const d2 = segmentPointDist2([l.x, l.y, l.z], t.A, t.B, t.C)
      if (FIXTURE_KINDS.has(t.kind) && d2 < bestD2) { bestD2 = d2; best = t.kind }
      if (SHADE_KINDS.has(t.kind) && d2 < shadeD2) { shadeD2 = d2; shade = t.kind }
    }
    // Is the lamp position inside a surrounding fixture cluster (a halo ring,
    // a ring of bulbs, a lantern shade)? Measure the cluster centroid C, its
    // mean radius R and the coverage of directions in the plane normal to the
    // cluster's thinnest axis. A lamp in front of a ring is "inside" the
    // fixture when it sits within R/2 of C and the ring covers most directions.
    let enclosed = false
    if (local.length >= 8) {
      let cx = 0, cy = 0, cz = 0
      for (const t of local) { cx += t.cx; cy += t.cy; cz += t.cz }
      cx /= local.length; cy /= local.length; cz /= local.length
      let R = 0, d2l = 0
      const cov = [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
      for (const t of local) {
        const dx = t.cx - cx, dy = t.cy - cy, dz = t.cz - cz
        R += Math.hypot(dx, dy, dz)
        const v = [dx, dy, dz]
        for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++) cov[i][j] += v[i] * v[j]
      }
      R /= local.length
      d2l = Math.hypot(l.x - cx, l.y - cy, l.z - cz)
      // Thinnest axis = approximate plane normal.
      const diag = [cov[0][0], cov[1][1], cov[2][2]]
      const axis = diag.indexOf(Math.min(...diag))
      const u = axis === 0 ? 1 : 0, w = axis === 2 ? 1 : 2
      const bins = 12, seen = new Uint8Array(bins)
      for (const t of local) {
        const p = [t.cx - cx, t.cy - cy, t.cz - cz]
        const a = Math.atan2(p[w], p[u])
        seen[Math.min(bins - 1, Math.floor((a + Math.PI) / (2 * Math.PI) * bins))] = 1
      }
      const covered = seen.reduce((n, v) => n + v, 0)
      enclosed = R > .15 && d2l < Math.max(.15, R * .55) && covered >= 9
    }
    return {
      distance: best ? Math.sqrt(bestD2) : Infinity, kind: best,
      shadeDistance: shade ? Math.sqrt(shadeD2) : Infinity, shadeKind: shade,
      enclosed
    }
  })
}

// --- Shader / bake contract ----------------------------------------------
function shaderContract() {
  const file = resolve(here, '../Shaders/Light.metal')
  let code = ''
  try { code = fs.readFileSync(file, 'utf8') } catch { return null }
  // Every direct-light range test, not just the first one: a later stage
  // that re-introduced a 43 m (or any other) cutoff must fail the audit.
  const rangeChecks = [...code.matchAll(/if\s*\(\s*range2\s*>\s*(\d+(?:\.\d*)?)f?\s*\)\s*continue/g)].map(m => Number(m[1]))
  const slots = /lampCount\s*=\s*f\.climate\.w\s*>\s*0\.f\s*\?\s*(\d+)u/.exec(code)
  // The linen-bulb marker is repeated in every direct-light stage. Every
  // definition must use the same (profile 0 && radius .148) predicate; the
  // primary and Stage-2 stop expressions must use the 2.28x/1.45x formula.
  const linenDefs = [...code.matchAll(/linenBulb\s*=\s*([^;]+);/g)].map(m => m[1].trim())
  const linenPredicate = /^bulb\.power\.x\s*==\s*0\.f\s*&&\s*(?:Math\.)?abs\(bulb\.power\.y\s*-\s*\.148f?\)\s*<\s*\.001f?$/
  const linenMarker = linenDefs.length > 0 && linenDefs.every(d => linenPredicate.test(d))
  const stops = [...code.matchAll(/linenBulb\s*\?\s*2\.28f?\s*:\s*([\d.]+)f?/g)].map(m => Number(m[1]))
  const stopFormula = stops.length > 0 && stops.every(v => v === 1.45)
  // The secondary pass inlines the same marker with a 2.28/1.55 stop.
  const secondaryStop = /L\.power\.x\s*==\s*0\.f\s*&&\s*(?:Math\.)?abs\(L\.power\.y\s*-\s*\.148f?\)\s*<\s*\.001f?\)\s*\?\s*2\.28f?\s*:\s*1\.5[0-9]f?/.test(code)
  return {
    file: 'mac/Shaders/Light.metal',
    range2: rangeChecks.length ? rangeChecks[0] : null,
    rangeChecks,
    slots: slots ? Number(slots[1]) : null,
    linenMarker,
    linenDefinitions: linenDefs.length,
    stopFormula,
    stopFactors: [...new Set(stops)],
    secondaryStop,
    secondarySlots: (() => { const m = /for\s*\(\s*uint\s+j\s*=\s*0\s*;\s*j\s*<\s*(\d+)u?\s*;\s*j\+\+\s*\)/.exec(code); return m ? Number(m[1]) : null })()
  }
}

// --- Audit ----------------------------------------------------------------
function gridMetrics(lights, grid, detail, legacy) {
  // "beyond" / "dropped within radius" are always measured against the
  // shader's R^2 = 29; in legacy mode the bin may still contain 29-43 m lights.
  const R2 = RADIUS2
  const n = GRID.nx * GRID.ny * GRID.nz, slots = GRID.slots
  const stats = {
    cells: n, fullCells: 0, selected: 0,
    selectedBeyondRadius: 0, selectedBeyondRadiusCells: 0,
    droppedWithinRadius: 0, droppedWithinRadiusCells: 0,
    mixedCells: 0, mixedDroppedWithinRadius: 0,
    capacityDroppedCells: 0, capacityDropped: 0,
    crossFloorCells: 0, crossFloorOwnDropped: 0, crossFloorOwnDroppedCells: 0,
    foreignInteriorSelected: 0, foreignInteriorCells: 0,
    exteriorCellsSelectedInterior: 0,
    maxCandidates: 0, maxCandidatesInterior: 0, maxCandidatesWing: 0,
    candidateHistogram: {}
  }
  for (let b = 0; b < n; b++) {
    const sel = []
    const selSet = new Set()
    for (let j = 0; j < slots; j++) {
      const id = grid.bins[b * slots + j]
      if (id === 65535) break
      sel.push(id); selSet.add(id)
    }
    stats.selected += sel.length
    if (sel.length === slots) stats.fullCells++
    const info = detail[b]
    const list = info.list
    const rid = grid.room[b]
    // Interior cells are those whose cell volume touches a room; a light is
    // "foreign interior" when its room is not one of those rooms. The union
    // is over x/z wall-adjacent rooms only: the y origin keeps the storeys in
    // separate cells, and a cell that touches both is reported below.
    const rs = grid.cellRooms ? grid.cellRooms[b] : []
    const mixedFloors = crossesFloors(rs)
    if (mixedFloors) stats.crossFloorCells++
    let beyond = 0, inRoomDropped = 0, otherInterior = 0, exteriorSelected = 0
    for (const id of sel) {
      const e = list.find(x => x.id === id)
      if (e && e.d2 > R2) beyond++
      if (rs.length && grid.lightRoom[id] !== 0 && !rs.includes(grid.lightRoom[id])) otherInterior++
    }
    let dropped = 0, capDropped = 0
    for (const e of list) {
      if (selSet.has(e.id)) continue
      if (e.d2 <= R2) { dropped++; if (list.length > slots) capDropped++ }
      if (rs.length && e.room !== 0 && !rs.includes(e.room)) inRoomDropped++
      if (!rs.length && e.room !== 0) exteriorSelected++
    }
    // candidate histogram (within radius)
    const cand = list.filter(e => e.d2 <= R2).length
    stats.maxCandidates = Math.max(stats.maxCandidates, cand)
    if (rs.length) stats.maxCandidatesInterior = Math.max(stats.maxCandidatesInterior, cand)
    if (rs.some(r => (r >= 5 && r <= 12) || r === 14)) stats.maxCandidatesWing = Math.max(stats.maxCandidatesWing, cand)
    stats.candidateHistogram[cand] = (stats.candidateHistogram[cand] || 0) + 1
    if (mixedFloors) {
      let ownLost = 0
      for (const e of list) if (rs.includes(e.room) && !selSet.has(e.id)) ownLost++
      if (ownLost) { stats.crossFloorOwnDropped += ownLost; stats.crossFloorOwnDroppedCells++ }
    }
    if (beyond) { stats.selectedBeyondRadius += beyond; stats.selectedBeyondRadiusCells++ }
    if (dropped) { stats.droppedWithinRadius += dropped; stats.droppedWithinRadiusCells++; stats.capacityDropped += capDropped }
    if (beyond && dropped) { stats.mixedCells++; stats.mixedDroppedWithinRadius += dropped }
    if (otherInterior) { stats.foreignInteriorSelected += otherInterior; stats.foreignInteriorCells++ }
    if (exteriorSelected) stats.exteriorCellsSelectedInterior += exteriorSelected
  }
  stats.capacityDroppedCells = stats.droppedWithinRadiusCells
  return stats
}

function roomStats(lights, grid, detail, legacy) {
  const n = GRID.nx * GRID.ny * GRID.nz, slots = GRID.slots
  const own = new Map()
  lights.forEach((l, i) => { const r = grid.lightRoom[i]; if (!own.has(r)) own.set(r, []); own.get(r).push(i) })
  const out = {}
  for (let rid = 0; rid < 16; rid++) {
    const ownIds = own.get(rid) || []
    const ownSet = new Set(ownIds)
    const bounds = ROOM_FLOOR[rid]
    const cells = []
    if (rid > 0) for (let b = 0; b < n; b++) {
      // A cell serves the room when the room is in the cell's intersection
      // set, and the cell's vertical span overlaps the room's floor band.
      if (!grid.cellRooms[b].includes(rid)) continue
      const [, cy] = cellCentre(b)
      if (bounds && (cy + GRID.cell / 2 <= bounds[0] || cy - GRID.cell / 2 >= bounds[1])) continue
      cells.push(b)
    }
    const single = [], multi = []
    for (const b of cells) {
      const rs = grid.cellRooms[b]
      if (rs.length === 1) single.push(b); else multi.push(b)
    }
    const selOf = b => {
      const sel = new Set()
      for (let j = 0; j < slots; j++) { const id = grid.bins[b * slots + j]; if (id !== 65535) sel.add(id) }
      return sel
    }
    const tally = list => {
      let ownSel = 0, ownCand = 0, foreign = 0, foreignInterior = 0, full = 0, pushed = 0
      let maxPush = 0, withPush = 0, minOwnSel = Infinity
      for (const b of list) {
        const sel = selOf(b)
        if (sel.size === slots) full++
        let os = 0, fi = 0
        for (const id of sel) {
          if (ownSet.has(id)) os++
          else if (grid.lightRoom[id] !== 0 && !grid.cellRooms[b].includes(grid.lightRoom[id])) fi++
        }
        const cand = detail[b].list.filter(e => ownSet.has(e.id))
        const oc = cand.length
        ownSel += os; foreign += sel.size - os; foreignInterior += fi
        ownCand += oc
        pushed += oc - os
        maxPush = Math.max(maxPush, oc - os)
        if (oc - os > 0) withPush++
        minOwnSel = Math.min(minOwnSel, os)
      }
      const k = list.length || 1
      return {
        cells: list.length,
        ownCandidatesMean: +(ownCand / k).toFixed(3),
        ownSelectedMean: +(ownSel / k).toFixed(3),
        ownPushedMean: +(pushed / k).toFixed(3),
        ownPushedMax: maxPush, cellsWithPushed: withPush, ownSelectedMin: list.length ? minOwnSel : null,
        foreignSelectedMean: +(foreign / k).toFixed(3),
        foreignInteriorSelectedMean: +(foreignInterior / k).toFixed(3),
        fullCells: full
      }
    }
    // Primary per-room numbers stay over single-room cells so the existing
    // "small rooms never push their own lights" invariant keeps its meaning;
    // multi-room cells are x/z wall-adjacent cells and are reported
    // separately. With the y origin at -3.10 no multi-room cell pairs the two
    // storeys, so the multi* numbers can no longer hide a cross-floor push.
    const base = tally(single)
    const multiTally = tally(multi)
    const kAll = cells.length || 1
    out[rid] = {
      name: ROOMS[rid], lights: ownIds.length,
      ...base,
      // `cells` counts every renderable cell serving this room; the
      // ownCandidates/ownSelected/ownPushed/foreign fields above are the
      // single-room subset (multi-room wall cells are reported in the
      // multi* fields).
      cells: cells.length, singleRoomCells: single.length, multiRoomCells: multi.length,
      multiOwnCandidatesMean: multiTally.ownCandidatesMean,
      multiOwnSelectedMean: multiTally.ownSelectedMean,
      multiOwnPushedMean: multiTally.ownPushedMean,
      multiOwnPushedMax: multiTally.ownPushedMax,
      multiOwnSelectedMin: multiTally.ownSelectedMin
    }
  }
  return out
}

// Shader-equivalent direct light at a floor point (Light.metal primary
// stage, normal up, no shadow attenuation). Used to verify that every upper
// floor point receives its own room's lights from the single-storey cell that
// contains the 4.44 m floor.
function shaderIndoorAt(x, y, z) {
  const ss = (a, b, v) => { const t = Math.max(0, Math.min(1, (v - a) / (b - a))); return t * t * (3 - 2 * t) }
  return Math.max(Math.max(ss(18.57, 18.65, z), 1 - ss(-11.39, -11.31, z)), ss(15.61, 15.71, x))
    * (1 - ss(24, 25, x)) * ss(-21, -20, z) * (1 - ss(7.6, 7.83, y))
}
function lightEnergyAt(l, wx, wy, wz, inner) {
  const dx = l.x - wx, dy = l.y - wy, dz = l.z - wz, r2 = dx * dx + dy * dy + dz * dz
  if (r2 > RADIUS2) return 0
  const len = Math.sqrt(.00001 + r2), ly = dy / len
  const nL = Math.max(0, ly) // floor normal (0, 1, 0)
  if (nL < .001) return 0
  const ss = (a, b, v) => { const t = Math.max(0, Math.min(1, (v - a) / (b - a))); return t * t * (3 - 2 * t) }
  const down = l.profile === PROFILES.downlight
  const srcIn = shaderIndoorAt(l.x, l.y, l.z), spill = (1 - inner) * srcIn
  let cone = down ? .049 + 2.26 * Math.pow(Math.max(0, ly), 4.85) : 1
  if (down && spill > 0) { const broad = .042 + 1.003 * Math.pow(Math.max(0, ly), 1.55); cone += (broad - cone) * .71 * spill }
  if (down) cone *= ss(-.035, .125, ly)
  let power = l.power * cone * (1 - ss(12 + 6 * spill, 29, r2)) / (r2 + .175)
  if (l.profile === 0 && Math.abs(l.radius - .148) < .001) power *= .57 + .43 * ss(.27, .83, Math.abs(ly))
  if (power < .002) return 0
  return power * nL
}
function upperFloorAudit(lights, grid) {
  const rooms = [[4, 6.8, 15.2, -19.6, -11.8], [9, 16.0, 21.4, -11.0, -4.2], [10, 16.0, 21.4, -3.5, 3.3],
    [11, 16.0, 21.4, 4.0, 10.8], [12, 16.0, 21.4, 11.4, 18.2], [14, 16.0, 23.2, 19.2, 25.5]]
  const out = {rooms: {}, points: {}, ok: true}
  for (const [rid, x0, x1, z0, z1] of rooms) {
    let n = 0, eSum = 0, idealSum = 0, worst = Infinity
    for (let x = x0; x <= x1; x += .7) for (let z = z0; z <= z1; z += .7) {
      if (roomOf(x, 4.44, z) !== rid) continue
      const inner = shaderIndoorAt(x, 4.44, z)
      let e = 0
      const b = gridCellIndex(x, 4.44, z)
      for (let j = 0; j < GRID.slots; j++) {
        const id = grid.bins[b * GRID.slots + j]
        if (id === 65535) break
        e += lightEnergyAt(lights[id], x, 4.44, z, inner)
      }
      let ideal = 0
      for (const l of lights) if (l.room === rid || l.room === 0) ideal += lightEnergyAt(l, x, 4.44, z, inner)
      n++; eSum += e; idealSum += ideal
      if (ideal > .01) worst = Math.min(worst, e / ideal)
    }
    const ratio = idealSum > 0 ? eSum / idealSum : 0
    out.rooms[rid] = {name: ROOMS[rid], points: n, energyMean: +(eSum / Math.max(1, n)).toFixed(3),
      idealMean: +(idealSum / Math.max(1, n)).toFixed(3), ratio: +ratio.toFixed(3), minRatio: worst === Infinity ? null : +worst.toFixed(3)}
    if (n && ratio < .75) out.ok = false
    if (n && worst < .75) out.ok = false
  }
  // qa5's two reference points (master and guest floor at the 4.44 m plane).
  for (const [name, rid, x, z] of [['master', 4, 9.6, -17.4], ['guest', 11, 20.0, 6.0]]) {
    const inner = shaderIndoorAt(x, 4.44, z)
    const b = gridCellIndex(x, 4.44, z)
    let e = 0
    for (let j = 0; j < GRID.slots; j++) { const id = grid.bins[b * GRID.slots + j]; if (id === 65535) break; e += lightEnergyAt(lights[id], x, 4.44, z, inner) }
    // Reference: the same point 7 cm above the floor. With y origin -3.10
    // both points are in cell y = 5, the single-room cell that holds the floor.
    const innerUp = shaderIndoorAt(x, 4.51, z), bUp = gridCellIndex(x, 4.51, z)
    let eUp = 0
    for (let j = 0; j < GRID.slots; j++) { const id = grid.bins[bUp * GRID.slots + j]; if (id === 65535) break; eUp += lightEnergyAt(lights[id], x, 4.51, z, innerUp) }
    const ratio = eUp > 0 ? e / eUp : 0
    out.points[name] = {room: ROOMS[rid], point: [x, 4.44, z], energy: +e.toFixed(3), above7cm: +eUp.toFixed(3), ratio: +ratio.toFixed(3)}
    if (ratio < .9) out.ok = false
  }
  return out
}

// Report-compatible 24-cell sample for the eight wing rooms (cell centre at
// least 0.224 m from the pier wall and 0.304 m from the cross walls, both
// floor layers). Used for before/after comparison with models-interior P1-3.
function wingSampleCells(lights, grid, detail) {
  const out = {}
  const n = GRID.nx * GRID.ny * GRID.nz
  const own = new Map()
  lights.forEach((l, i) => { const r = grid.lightRoom[i]; if (!own.has(r)) own.set(r, []); own.get(r).push(i) })
  for (let rid = 5; rid <= 12; rid++) {
    const ownIds = own.get(rid) || [], ownSet = new Set(ownIds)
    const row = (rid - 5) % 4, floor = rid < 9 ? 0 : 1
    const y0 = floorY(floor), y1 = y0 + 3.01
    const cells = []
    for (let b = 0; b < n; b++) {
      if (grid.room[b] !== rid) continue
      const [cx, cy, cz] = cellCentre(b)
      if (cy < y0 || cy > y1) continue
      if (cx <= pier + .224 || cx >= spine - .085 + .278) continue
      if (cz < halls[row] + .304 || cz > halls[row + 1] - .304) continue
      cells.push(b)
    }
    let ownSel = 0, ownCand = 0, foreign = 0, pushed = 0, maxPush = 0
    let candMin = Infinity, candMax = 0
    for (const b of cells) {
      const sel = new Set()
      for (let j = 0; j < GRID.slots; j++) { const id = grid.bins[b * GRID.slots + j]; if (id !== 65535) sel.add(id) }
      let os = 0
      for (const id of sel) if (ownSet.has(id)) os++
      const list = detail[b].list
      const oc = list.filter(e => ownSet.has(e.id)).length
      const total = list.length
      candMin = Math.min(candMin, total); candMax = Math.max(candMax, total)
      ownSel += os; ownCand += oc; foreign += sel.size - os; pushed += oc - os; maxPush = Math.max(maxPush, oc - os)
    }
    const k = cells.length || 1
    out[rid] = {
      name: ROOMS[rid], cells: cells.length, ownLights: ownIds.length,
      candidatesMin: candMin === Infinity ? null : candMin, candidatesMax: candMax,
      ownCandidatesMean: +(ownCand / k).toFixed(2), ownSelectedMean: +(ownSel / k).toFixed(2),
      ownPushedMean: +(pushed / k).toFixed(2), ownPushedMax: maxPush,
      foreignSelectedMean: +(foreign / k).toFixed(2)
    }
  }
  return out
}

function countHistogram(cells, keyFn) {
  const h = {}
  for (const b of cells) { const v = keyFn(b); h[v] = (h[v] || 0) + 1 }
  return h
}

export function audit(opts = {}) {
  const legacy = !!opts.legacy
  const t0 = Date.now()
  const {scene, U, facadeLights} = buildScene()
  let collected, lights
  if (opts.lights) {
    lights = opts.lights.map(l => ({...l, room: l.room ?? roomOf(l.x, l.y, l.z)}))
    collected = {
      lights, loungeSource: lights.some(l => l.source === 'lounge-hardcoded') ? 'hardcoded' : 'fittings',
      legacyFittings: lights.filter(l => l.legacy).length, explicitFittings: lights.length
    }
  } else {
    collected = collectLights(scene, U, facadeLights, {legacy})
    lights = collected.lights
  }
  const legacyGrid = buildLightGrid(lights, {legacy: true, detail: true})
  const grid = buildLightGrid(lights, {legacy, detail: true})
  const tris = collectEmissive(scene)
  const near = nearestEmissive(lights, tris, 3)
  const shader = shaderContract()
  const records = lightRecords(lights)

  const byProfile = {}, bySource = {}, byRoom = {}
  for (const l of lights) {
    byProfile[l.profile] = (byProfile[l.profile] || 0) + 1
    const s = l.source.startsWith('Gym') ? 'gym' : l.source.startsWith('arch') ? 'arch'
      : l.source.startsWith('lounge') ? 'lounge' : l.source === 'facade' ? 'facade'
      : l.source === 'lamp' ? 'lamp' : 'fittings'
    bySource[s] = (bySource[s] || 0) + 1
    byRoom[l.room] = (byRoom[l.room] || 0) + 1
  }

  // Fixture congruence.
  const geometry = {
    emissiveTriangles: tris.length,
    lights: lights.length,
    beyond035: [], beyond100: [], beyond300: [],
    nearestKinds: {},
    linenBulb: {count: 0, withoutShade035: 0, withoutShade100: 0, worst: []},
    stopBlockedByOwnShade: []
  }
  for (let i = 0; i < lights.length; i++) {
    const l = lights[i], n = near[i]
    const tag = {i, x: +l.x.toFixed(3), y: +l.y.toFixed(3), z: +l.z.toFixed(3), power: +l.power.toFixed(3),
      profile: l.profile, radius: l.radius, source: l.source, room: ROOMS[l.room], distance: n.distance === Infinity ? null : +n.distance.toFixed(3), kind: n.kind, enclosed: n.enclosed}
    if (n.distance > .35 && !n.enclosed) geometry.beyond035.push(tag)
    if (n.distance > 1 && !n.enclosed) geometry.beyond100.push(tag)
    if (n.distance > 3) geometry.beyond300.push(tag)
    geometry.nearestKinds[n.kind || 'none'] = (geometry.nearestKinds[n.kind || 'none'] || 0) + 1
    const linenBulb = l.profile === 0 && Math.abs(l.radius - .148) < .001
    if (linenBulb) {
      geometry.linenBulb.count++
      if (!(n.shadeDistance <= .35)) geometry.linenBulb.withoutShade035++
      if (!(n.shadeDistance <= 1)) geometry.linenBulb.withoutShade100++
      if (!(n.shadeDistance <= .35)) geometry.linenBulb.worst.push({...tag, shadeDistance: n.shadeDistance === Infinity ? null : +n.shadeDistance.toFixed(3), shadeKind: n.shadeKind})
    }
    // A fabric-shade style stop is meant to end before the shade so the
    // fixture never shadows its own light. Check against the nearest shade
    // / diffuser / cove surface.
    const stop = (l.profile === 0 && Math.abs(l.radius - .148) < .001 ? 2.28 : 1.45) * l.radius
    // Only treat the shade as the lamp's own fixture when it is about as
    // close as the nearest emitter; an architectural cove 30 cm away must
    // not turn a recessed downlight into a self-shadowed lamp.
    if (n.shadeDistance <= Math.min(.35, n.distance + .12) && stop < n.shadeDistance + .01) {
      geometry.stopBlockedByOwnShade.push({...tag, stop: +stop.toFixed(3), clearance: +(n.shadeDistance + .01).toFixed(3), shadeKind: n.shadeKind})
    }
  }

  // Per-light evidence table (for fixture/type handoff; --evidence).
  const evidence = lights.map((l, i) => {
    const n = near[i]
    return {
      i, source: l.source, fitting: l.fitting ?? null,
      local: l.local ? l.local.map(v => +v.toFixed(3)) : null,
      world: [l.x, l.y, l.z].map(v => +v.toFixed(3)),
      room: ROOMS[l.room], power: +l.power.toFixed(3), profile: l.profile, radius: l.radius, legacy: !!l.legacy,
      nearest: n.distance === Infinity ? null : +n.distance.toFixed(3), kind: n.kind,
      shadeDistance: n.shadeDistance === Infinity ? null : +n.shadeDistance.toFixed(3), shadeKind: n.shadeKind,
      enclosed: n.enclosed
    }
  })

  // Lounge audit.
  const loungeLights = lights.filter(l => l.room === 1)
  const lensTargets = []
  for (const x of [1.02, 3.38, 6.19, 9.75, 11.65]) for (const z of [20.36, 24.78]) lensTargets.push([x, z])
  const loungeDown = loungeLights.filter(l => l.profile === 1 && l.y > 6.8)
  const lounge = {
    source: collected.loungeSource,
    total: loungeLights.length,
    downlights: loungeDown.length,
    lensTargets: lensTargets.length,
    lensMatched: lensTargets.filter(([x, z]) => loungeDown.some(l => Math.hypot(l.x - x, l.z - z) < .1)).length,
    ghosts: [],
    coincidentPairs: []
  }
  lounge.detail = []
  for (const l of loungeLights) {
    const n = near[lights.indexOf(l)]
    const entry = {x: +l.x.toFixed(3), y: +l.y.toFixed(3), z: +l.z.toFixed(3), power: +l.power.toFixed(3), profile: l.profile, radius: l.radius,
      nearest: n.distance === Infinity ? null : +n.distance.toFixed(3), kind: n.kind,
      shadeDistance: n.shadeDistance === Infinity ? null : +n.shadeDistance.toFixed(3), shadeKind: n.shadeKind}
    lounge.detail.push(entry)
    if (n.distance > .35) lounge.ghosts.push(entry)
  }
  for (let a = 0; a < loungeLights.length; a++) for (let b = a + 1; b < loungeLights.length; b++) {
    const p = loungeLights[a], q = loungeLights[b]
    const d = Math.hypot(p.x - q.x, p.y - q.y, p.z - q.z)
    if (d < .35) lounge.coincidentPairs.push({a: [p.x, p.y, p.z].map(v => +v.toFixed(2)), b: [q.x, q.y, q.z].map(v => +v.toFixed(2)), d: +d.toFixed(2)})
  }

  // Stair audit.
  const stairLights = lights.filter(l => l.room === 13 && l.source === 'Open stair and pendant cascade')
  const stairAudit = {
    lights: stairLights.length,
    pendants: [], railing: [],
    pendantsWithoutShade: 0
  }
  stairLights.forEach((l, k) => {
    const n = near[lights.indexOf(l)]
    const entry = {x: +l.x.toFixed(2), y: +l.y.toFixed(2), z: +l.z.toFixed(2), power: +l.power.toFixed(2), profile: l.profile, radius: l.radius,
      nearest: n.distance === Infinity ? null : +n.distance.toFixed(2), kind: n.kind,
      shadeDistance: n.shadeDistance === Infinity ? null : +n.shadeDistance.toFixed(3), shadeKind: n.shadeKind,
      stop: +((l.profile === 0 && Math.abs(l.radius - .148) < .001 ? 2.28 : 1.45) * l.radius).toFixed(3),
      localY: l.local?.[1] != null ? +l.local[1].toFixed(2) : null}
    if (l.local && l.local[1] > 4.8) stairAudit.pendants.push(entry) // pendants are local y 4.88-6.02
    else stairAudit.railing.push(entry)
  })
  for (const p of stairAudit.pendants) if (!(p.shadeDistance != null && p.shadeDistance <= .35)) stairAudit.pendantsWithoutShade++

  // Grid comparisons.
  const legacyMetrics = gridMetrics(lights, legacyGrid, legacyGrid.candidates, true)
  const roomOld = wingSampleCells(lights, legacyGrid, legacyGrid.candidates)
  const newMetrics = gridMetrics(lights, grid, grid.candidates, legacy)
  const rooms = roomStats(lights, grid, grid.candidates, legacy)
  const wingNew = wingSampleCells(lights, grid, grid.candidates)
  const upper = upperFloorAudit(lights, grid)

  // Candidate counts over the 24-cell wing sample (old 43 m rule).
  const wingCands = Object.values(roomOld).map(r => [r.candidatesMin, r.candidatesMax]).filter(([a]) => a != null)
  const candRange = wingCands.length ? [Math.min(...wingCands.map(v => v[0])), Math.max(...wingCands.map(v => v[1]))] : [0, 0]
  const oldCandWing = candRange

  // Invariants for the target contract.
  const checks = []
  const check = (name, ok, detail) => checks.push({name, ok: !!ok, detail})
  const totalTarget = 313
  if (!legacy) {
    check('lights.total=313', lights.length === totalTarget, {actual: lights.length})
    check('lights.loungeFromFittings', collected.loungeSource === 'fittings', {source: collected.loungeSource, lounge: loungeLights.length})
    check('lights.noLegacyFittings', collected.legacyFittings === 0, {legacy: collected.legacyFittings, explicit: collected.explicitFittings})
    check('lights.profilesValid', lights.every(l => [0, 1, 2].includes(l.profile) && l.radius > 0), {byProfile})
    check('grid.bakeRadius=shaderRadius', shader?.range2 === RADIUS2 && shader.rangeChecks.every(v => v === RADIUS2), {bake: RADIUS2, shader: shader?.range2, checks: shader?.rangeChecks})
    check('shader.linenContract', shader?.linenMarker === true && shader?.stopFormula === true && shader?.secondaryStop === true,
      {linenDefinitions: shader?.linenDefinitions, stopFactors: shader?.stopFactors, secondaryStop: shader?.secondaryStop, secondarySlots: shader?.secondarySlots})
    check('grid.slotsMatchShader', shader?.slots === GRID.slots, {bake: GRID.slots, shader: shader?.slots})
    check('grid.noSelectedBeyondRadius', newMetrics.selectedBeyondRadius === 0, {count: newMetrics.selectedBeyondRadius, cells: newMetrics.selectedBeyondRadiusCells})
    check('grid.noForeignInteriorInRoom', newMetrics.foreignInteriorSelected === 0, {count: newMetrics.foreignInteriorSelected, cells: newMetrics.foreignInteriorCells})
    const roomsFit = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15]
    check('grid.smallRoomsNoOwnPush', roomsFit.every(r => rooms[r].ownPushedMax === 0), Object.fromEntries(roomsFit.map(r => [r, rooms[r].ownPushedMax])))
    // The y origin at -3.10 must keep the 4.44 m upper floor in a cell with
    // no lower-only room. Any cell containing rooms from both storeys (or
    // dropping an own light from such a cell) fails, as does an upper room
    // that loses own lights in a wall-adjacent multi-room cell. The upper
    // floor must reach 75% of its own-room+outdoor ideal both on average and
    // at the worst sampled point.
    check('grid.noCrossFloorCells', newMetrics.crossFloorCells === 0, {cells: newMetrics.crossFloorCells})
    check('grid.noCrossFloorOwnDrop', newMetrics.crossFloorOwnDropped === 0,
      {dropped: newMetrics.crossFloorOwnDropped, cells: newMetrics.crossFloorOwnDroppedCells})
    const upperOwn = [4, 9, 10, 11, 12]
    check('grid.upperRoomsNoOwnPush', upperOwn.every(r => rooms[r].multiOwnPushedMax === 0),
      Object.fromEntries(upperOwn.map(r => [r, rooms[r].multiOwnPushedMax])))
    check('grid.upperFloorLight', upper.ok, {rooms: upper.rooms, points: upper.points})
    check('grid.upperFloorMin', Object.values(upper.rooms).every(r => r.minRatio == null || r.minRatio >= .75),
      Object.fromEntries(Object.entries(upper.rooms).map(([id, r]) => [id, r.minRatio])))
    check('lounge.downlights=10', loungeDown.length === 10 && lounge.lensMatched === 10, {downlights: loungeDown.length, matched: lounge.lensMatched})
    check('lounge.noGhostLights', lounge.ghosts.length === 0, {count: lounge.ghosts.length, ghosts: lounge.ghosts})
    check('lounge.noCoincidentLights', lounge.coincidentPairs.length === 0, {pairs: lounge.coincidentPairs})
    check('linenBulb.haveShade035', geometry.linenBulb.withoutShade035 === 0, {linenBulb: geometry.linenBulb.count, without: geometry.linenBulb.withoutShade035})
    check('geometry.lightsNearFixture', geometry.beyond035.length === 0, {beyond035: geometry.beyond035.length, beyond100: geometry.beyond100.length})
    check('stair.pendantsClearOwnShade', geometry.stopBlockedByOwnShade.filter(t => t.source === 'Open stair and pendant cascade').length === 0,
      {blocked: geometry.stopBlockedByOwnShade.filter(t => t.source === 'Open stair and pendant cascade').length})
  }

  const report = {
    version: 1,
    mode: legacy ? 'legacy' : 'target',
    elapsedMs: Date.now() - t0,
    contract: {
      grid: GRID, radius2: RADIUS2, profiles: PROFILES,
      record: '[x,y,z,power,profile,radius,0,0]',
      fittings: '[x,y,z,power] legacy | [x,y,z,power,profile,radius] explicit (power is final)',
      rooms: ROOMS
    },
    shader,
    lights: {
      total: lights.length, byProfile, bySource, byRoom: Object.fromEntries(Object.entries(byRoom).map(([k, v]) => [ROOMS[k] || k, v])),
      legacyFittings: collected.legacyFittings, explicitFittings: collected.explicitFittings,
      loungeSource: collected.loungeSource
    },
    grid: {
      legacy: {...legacyMetrics, candidateRangeWing: oldCandWing, candidateHistogram: undefined, wingRooms: roomOld},
      target: {...newMetrics, candidateHistogram: undefined, rooms, wingSample: wingNew, upperFloor: upper}
    },
    geometry,
    lounge,
    stair: stairAudit,
    checks,
    ok: checks.every(c => c.ok),
    records: opts.records ? records : undefined,
    evidence: opts.evidence ? evidence : undefined
  }
  return report
}

// --- CLI ------------------------------------------------------------------
const isMain = !!process.argv[1] && (() => {
  try {
    return fs.realpathSync(resolve(process.argv[1])) === fs.realpathSync(fileURLToPath(import.meta.url))
  } catch { return false }
})()
if (isMain) {
  const argv = process.argv.slice(2)
  const flag = name => argv.includes(name)
  const value = name => { const i = argv.indexOf(name); return i >= 0 ? argv[i + 1] : null }
  const legacy = flag('--legacy')
  const opts = {legacy, records: flag('--records'), evidence: flag('--evidence')}
  const report = audit(opts)
  const json = JSON.stringify(report, null, flag('--compact') ? 0 : 2)
  const out = value('--out')
  if (out) fs.writeFileSync(resolve(out), json)
  if (flag('--json')) {
    process.stdout.write(json + '\n')
  } else if (!flag('--quiet')) {
    const L = report.lights, G = report.grid
    console.log(`light-audit (${report.mode})  ${report.elapsedMs} ms  lights=${L.total}`)
    console.log(`  profiles ${JSON.stringify(L.byProfile)}  sources ${JSON.stringify(L.bySource)}  lounge=${L.loungeSource}  legacyFittings=${L.legacyFittings}`)
    console.log(`  shader: range2=${report.shader?.range2} slots=${report.shader?.slots} linenMarker=${report.shader?.linenMarker} stop=${report.shader?.stopFormula}`)
    console.log(`  legacy grid: full=${G.legacy.fullCells} mixed=${G.legacy.mixedCells} mixedDropped=${G.legacy.mixedDroppedWithinRadius} selectedBeyond=${G.legacy.selectedBeyondRadius} candWing=${JSON.stringify(G.legacy.candidateRangeWing)}`)
    console.log(`  target grid: full=${G.target.fullCells} selectedBeyond=${G.target.selectedBeyondRadius} foreignInterior=${G.target.foreignInteriorSelected} droppedWithin=${G.target.droppedWithinRadius} maxCand=${G.target.maxCandidates} (wing ${G.target.maxCandidatesWing})`)
    console.log('  rooms:')
    for (const [rid, r] of Object.entries(G.target.rooms)) {
      if (r.cells) console.log(`    ${String(rid).padStart(2)} ${r.name.padEnd(7)} lights=${String(r.lights).padStart(2)} cells=${String(r.cells).padStart(3)} (single ${String(r.singleRoomCells).padStart(2)}/multi ${String(r.multiRoomCells).padStart(2)}) ownCand=${r.ownCandidatesMean} ownSel=${r.ownSelectedMean} pushed=${r.ownPushedMean}/${r.ownPushedMax} foreign=${r.foreignSelectedMean} foreignInterior=${r.foreignInteriorSelectedMean}`)
    }
    if (G.target.upperFloor) {
      console.log('  upper-floor energy (floor / own-room+outdoor at 4.44 m), ref points vs +7cm:')
      for (const [rid, r] of Object.entries(G.target.upperFloor.rooms)) console.log(`    ${String(rid).padStart(2)} ${r.name.padEnd(7)} n=${r.points} E=${r.energyMean} ideal=${r.idealMean} ratio=${r.ratio} min=${r.minRatio}`)
      for (const [k, p] of Object.entries(G.target.upperFloor.points)) console.log(`    ${k.padEnd(6)} floor E=${p.energy} vs +7cm E=${p.above7cm} ratio=${p.ratio}`)
    }
    console.log('  wing legacy(24-cell sample):')
    for (const [rid, r] of Object.entries(G.legacy.wingRooms)) console.log(`    ${r.name.padEnd(7)} own=${r.ownLights} cand=${r.ownCandidatesMean} ownSel=${r.ownSelectedMean} pushed=${r.ownPushedMean}/${r.ownPushedMax} foreign=${r.foreignSelectedMean}`)
    console.log(`  geometry: emissiveTris=${report.geometry.emissiveTriangles} beyond0.35=${report.geometry.beyond035.length} beyond1m=${report.geometry.beyond100.length} linenBulb=${report.geometry.linenBulb.count} (no shade .35: ${report.geometry.linenBulb.withoutShade035}, >1m: ${report.geometry.linenBulb.withoutShade100})`)
    console.log(`  lounge: ${report.lounge.source} total=${report.lounge.total} downlights=${report.lounge.downlights} matched=${report.lounge.lensMatched} ghosts=${report.lounge.ghosts.length} coincident=${report.lounge.coincidentPairs.length}`)
    console.log(`  stair: lights=${report.stair.lights} pendants=${report.stair.pendants.length} noShade=${report.stair.pendantsWithoutShade}`)
    if (report.checks.length) {
      console.log(`  checks (${report.ok ? 'PASS' : 'FAIL'}):`)
      for (const c of report.checks) console.log(`    ${c.ok ? 'ok  ' : 'FAIL'} ${c.name}${c.ok ? '' : '  ' + JSON.stringify(c.detail)}`)
    }
    if (flag('--dump')) {
      console.log('  lights:')
      for (const r of report.records || []) console.log('    ' + JSON.stringify(r))
    }
  }
  if (flag('--dump') && !flag('--json') && !flag('--quiet')) {
    // listed above
  }
  process.exitCode = report.ok || legacy ? 0 : 1
}
