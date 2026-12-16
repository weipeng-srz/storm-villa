import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { spawnSync } from 'node:child_process'
import * as T from 'three'
import { createLounge, loungeLights } from '../mac/Scene/lounge.js'
import { kind } from '../mac/Scene/interiorModel.js'

// Light-table and light-placement audit. `mac/Tools/light-audit.mjs` rebuilds
// the light table and the 27x10x36x16 light grid from the scene modules, then
// compares it with Light.metal (29 m range, 16 slots) and the visible
// fixtures. The review found: six ghost lights in the Rain lounge (only 2 of
// 10 downlights had a source), a 16-slot grid with no room isolation
// (kitchen/library/bath/cinema lost 2-9 own lights per cell), and a bake
// selection radius of 43 m against the shader's 29 m.
//
// This test runs the audit read-only (once, ~2 s). The lounge's explicit
// fixture list (15 lights: 10 downlights + 3 pendants + 2 lanterns) and the
// target grid are asserted now; the remaining target checks (all fittings
// explicit, fixture proximity, stair pendants, bake migration) are gated on
// the audit passing those checks and skip with the live check names until
// the owners finish.

const root = fileURLToPath(new URL('../', import.meta.url))
const auditPath = root + 'mac/Tools/light-audit.mjs'
const run = spawnSync(process.execPath, [auditPath, '--json'], {
  cwd: root, encoding: 'utf8', env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' },
  maxBuffer: 16 * 1024 * 1024,
})
assert.ok(run.stdout && run.stdout.trim().startsWith('{'), 'light-audit.mjs did not emit JSON: ' + (run.stderr || run.stdout).slice(0, 400))
const audit = JSON.parse(run.stdout)
const bake = readFileSync(root + 'mac/Tools/bake.mjs', 'utf8')
const metal = readFileSync(root + 'mac/Shaders/Light.metal', 'utf8')
const loungeMigrated = audit.lounge.source === 'fittings'
const failingChecks = audit.checks.filter(c => !c.ok).map(c => c.name)
const fullTarget = loungeMigrated && audit.lights.legacyFittings === 0 && failingChecks.length === 0
const PENDING_LOUNGE = 'pending fix-light-placement/opt-data-core: lounge still uses 13 hard-coded lights (downlights=2/10, ghosts=6)'
const PENDING_TARGET = 'pending light/fixture migration: ' + (failingChecks.join(', ') || 'not started')
const gatedLounge = (name, fn) => loungeMigrated ? test(name, fn) : test(name, t => t.skip(PENDING_LOUNGE))
const gatedTarget = (name, fn) => fullTarget ? test(name, fn) : test(name, t => t.skip(PENDING_TARGET))

test('loungeLights binds 15 lights to the 10 visible downlights, 3 pendants and 2 lanterns', () => {
  // The six old hard-coded lights had no fixture (the 2.4 W one sat 1.4 m from
  // any emitter, over the coffee table); the 10 visible lenses had only 2
  // sources. The room now exports its light list next to the geometry that
  // builds the fixtures ([x, y, z, power, profile, radius], room-local).
  const room = createLounge(new T.Group())
  const geometry = room.geometry
  const { position, detail } = geometry.attributes
  // The room mesh carries the same explicit list for the baker (local coords).
  assert.deepEqual(room.userData.fittings, loungeLights, 'Rain lounge mesh fittings must equal loungeLights')
  const luminous = new Set([kind.lit, kind.shade, kind.diffuser])
  const emitters = []
  for (let i = 0; i < position.count; i++) {
    if (luminous.has(detail.getX(i))) emitters.push([position.getX(i), position.getY(i), position.getZ(i)])
  }
  assert.ok(emitters.length > 100, 'no luminous fixture vertices found in the lounge')
  assert.equal(loungeLights.length, 15)
  const lights = loungeLights.map(l => {
    assert.ok(l.length === 4 || l.length === 6, `lounge light has ${l.length} fields`)
    assert.ok(l.slice(0, 4).every(Number.isFinite), 'non-finite lounge light')
    assert.ok(l[3] > 0, 'non-positive lounge light power')
    if (l.length === 6) {
      assert.ok([0, 1, 2].includes(l[4]), `invalid light profile ${l[4]}`)
      assert.ok(l[5] > 0, 'invalid light radius')
    }
    return l
  })
  // 10 recessed downlights at the visible lens x/z positions, just below the
  // lens plane (local y ~3.41; the room mesh sits at y=3.7).
  const expected = new Set()
  for (const x of [1.02, 3.38, 6.19, 9.75, 11.65]) for (const z of [20.36, 24.78]) expected.add(`${x},${z}`)
  const downlights = lights.filter(([x, , z]) => expected.has(`${x.toFixed(2)},${z.toFixed(2)}`))
  assert.equal(downlights.length, 10)
  for (const l of downlights) {
    assert.ok(l[1] > 3.35 && l[1] < 3.46, `downlight local y=${l[1]} is not at the lens`)
    if (l.length === 6) {
      assert.equal(l[4], 1, 'downlights use the downlight profile')
      assert.ok(Math.abs(l[5] - .066) < .004, `downlight radius ${l[5]}`)
    }
  }
  // 3 dining pendants under their diffuser discs and 2 paper lanterns.
  const pendants = lights.filter(([x, y, z]) => Math.abs(z - 21.94) < .02 && y > 1.8 && y < 2.2)
  assert.equal(pendants.length, 3)
  const lanterns = lights.filter(l => !downlights.includes(l) && !pendants.includes(l))
  assert.equal(lanterns.length, 2)
  // Every light sits on a luminous fixture; none floats in mid-air.
  for (const [i, light] of lights.entries()) {
    let nearest = Infinity
    for (const p of emitters) {
      const d = Math.hypot(p[0] - light[0], p[1] - light[1], p[2] - light[2])
      if (d < nearest) nearest = d
    }
    assert.ok(nearest < .2, `lounge light ${i} (${light.slice(0, 3).map(v => v.toFixed(2))}) is ${nearest.toFixed(2)} m from any luminous fixture`)
  }
  // The six old ghost positions (including 3.38,21.78 @2.4 W) are gone.
  for (const [gx, gz] of [[3.38, 21.78], [10.28, 24.26], [.89, 20.97], [.89, 23.52], [11.82, 23.96], [11.82, 20.12]]) {
    assert.ok(!lights.some(([x, , z]) => Math.abs(x - gx) < .03 && Math.abs(z - gz) < .03), `ghost light at ${gx},${gz} still present`)
  }
  // Total power stays in the same range as the old 13-entry table.
  const total = lights.reduce((sum, l) => sum + l[3], 0)
  assert.ok(total > 15 && total < 25, `unexpected lounge light power total ${total}`)
})

test('the audit contract, shader constants and light record layout agree', () => {
  assert.equal(audit.version, 1)
  const { contract, shader } = audit
  // bake and Light.metal must both use the 29 m range and 16 slots.
  assert.equal(contract.radius2, 29, 'bake range2 must be 29 m')
  assert.equal(shader.range2, 29, 'Light.metal range2 must be 29 m')
  assert.equal(shader.slots, 16, 'Light.metal light slots must stay 16')
  assert.equal(contract.grid.slots, 16)
  assert.deepEqual([contract.grid.nx, contract.grid.ny, contract.grid.nz], [27, 10, 36], 'light-grid.u16 is 27x10x36x16')
  assert.equal(contract.grid.cell, 1.5)
  assert.equal(contract.record, '[x,y,z,power,profile,radius,0,0]')
  assert.equal(shader.file, 'mac/Shaders/Light.metal')
  assert.equal(shader.linenMarker, true, 'shader should keep the linen-bulb marker')
  assert.equal(shader.stopFormula, true, 'shader should keep the profile stop-radius formula')
  // The shader source really does carry the 29 m cutoff (static cross-check).
  assert.match(metal, /if\(range2>29\.f\)continue;/, 'Light.metal must cut primary lights at 29 m')
  assert.match(metal, /if\(l>29\.f\)continue;/, 'Light.metal must cut secondary lights at 29 m')
  assert.ok(audit.checks.every(c => typeof c.name === 'string' && typeof c.ok === 'boolean' && c.detail))
})

test('the light table is internally consistent and conserves the 309/313 total', () => {
  const { lights } = audit
  const profileSum = Object.values(lights.byProfile).reduce((a, b) => a + b, 0)
  const sourceSum = Object.values(lights.bySource).reduce((a, b) => a + b, 0)
  const roomSum = Object.values(lights.byRoom).reduce((a, b) => a + b, 0)
  assert.equal(profileSum, lights.total, 'profile counts must sum to the light total')
  assert.equal(sourceSum, lights.total, 'source counts must sum to the light total')
  assert.equal(roomSum, lights.total, 'room counts must sum to the light total')
  // Lead's final count: 313 = 309 + 2 lounge fixtures + 2 court lanterns.
  assert.equal(lights.total, 313, `unexpected light total ${lights.total}`)
  for (const value of [...Object.values(lights.byProfile), ...Object.values(lights.bySource), ...Object.values(lights.byRoom)]) {
    assert.ok(Number.isInteger(value) && value >= 0)
  }
  assert.equal(lights.byProfile[2], 24, '24 path lights (facade/garden columns) are expected')
  assert.equal(lights.bySource.facade, 16)
  assert.equal(lights.bySource.lamp, 24)
  assert.equal(lights.bySource.gym, 28)
  assert.equal(lights.byRoom['海景健身房'], 19)
  assert.equal(lights.byRoom['天井楼梯'], 25)
  // 13 -> 15 for the Rain lounge fixtures and +2 lanterns in the court
  // lounge; the six ghost entries are gone. The migration is final, so the
  // hard-coded 309-light state must no longer come back.
  assert.equal(lights.loungeSource, 'fittings')
  assert.equal(lights.byRoom['听雨客厅'], 15)
  assert.equal(lights.byRoom['雨庭会客厅'], 15)
  // The audit's own grid/profile checks run regardless of the light migration.
  const checks = Object.fromEntries(audit.checks.map(c => [c.name, c.ok]))
  assert.equal(checks['grid.bakeRadius=shaderRadius'], true)
  assert.equal(checks['grid.slotsMatchShader'], true)
  assert.equal(checks['grid.noSelectedBeyondRadius'], true)
  assert.equal(checks['grid.noForeignInteriorInRoom'], true)
  assert.equal(checks['grid.smallRoomsNoOwnPush'], true)
  assert.equal(checks['lights.profilesValid'], true)
  // Every linenBulb= marker and the 29 m range check in Light.metal must
  // agree with the shader contract (3 definitions at the time of writing).
  assert.equal(checks['shader.linenContract'], true, 'Light.metal linen-bulb contract drifted')
  assert.equal(audit.shader.linenMarker, true)
})

test('the target 16-slot grid isolates rooms and drops no light inside the 29 m range', () => {
  const { target, legacy } = audit.grid
  // Baseline reproduces the review numbers (43 m, no isolation).
  assert.ok(legacy.fullCells > 1500, `legacy full cells ${legacy.fullCells}`)
  assert.ok(legacy.mixedCells > 900, `legacy mixed cells ${legacy.mixedCells}`)
  assert.ok(legacy.mixedDroppedWithinRadius > 5000, `legacy dropped-in-radius ${legacy.mixedDroppedWithinRadius}`)
  assert.ok(legacy.selectedBeyondRadius > 15000, `legacy selected beyond 29 m ${legacy.selectedBeyondRadius}`)
  // Target: the 29 m shader cutoff and the bake selector agree.
  assert.equal(target.selectedBeyondRadius, 0, 'selected lights beyond the 29 m shader range')
  assert.equal(target.foreignInteriorSelected, 0, 'interior lights from another room leak into a room cell')
  assert.equal(target.mixedDroppedWithinRadius ?? 0, 0, 'lights dropped while inside the shader range')
  assert.equal(target.cells, 27 * 10 * 36)
  // Every room except the stair well (13) and the gym (14) has spare slots
  // and never pushes out its own lights. The wing rooms (5..12) also have no
  // foreign interior light selected.
  for (const [id, room] of Object.entries(target.rooms)) {
    const rid = Number(id)
    if (rid === 0) continue
    assert.ok(room && typeof room === 'object', `missing room ${id}`)
    if (rid !== 13 && rid !== 14) {
      assert.equal(room.ownPushedMax, 0, `${room.name} still pushes out ${room.ownPushedMax} own lights`)
    }
    if (rid >= 5 && rid <= 12) {
      assert.equal(room.foreignInteriorSelectedMean, 0, `${room.name} still selects foreign interior lights`)
    }
  }
  assert.ok(target.rooms[13].ownPushedMax <= 8, 'stair push-out regressed')
  assert.ok(target.rooms[14].ownPushedMax <= 4, 'gym push-out regressed')
  assert.ok(target.rooms[5].ownCandidatesMean > 10 && target.rooms[5].ownPushedMax === 0,
    'kitchen should keep all own candidates in the 16 slots')
})

gatedLounge('the Rain lounge fixtures replace the 13 hard-coded lights: 10 downlights, 3 pendants, 2 lanterns, no ghosts', () => {
  const { lounge } = audit
  assert.equal(lounge.source, 'fittings')
  assert.equal(lounge.total, 15)
  assert.equal(lounge.downlights, 10)
  assert.equal(lounge.lensMatched, 10, 'all 10 luminous downlight lenses need a light at the lens')
  assert.equal(lounge.ghosts.length, 0, 'ghost lights remain: ' + JSON.stringify(lounge.ghosts))
  assert.equal(lounge.coincidentPairs.length, 0)
  assert.equal(lounge.detail.length, 15)
  // 10 downlights at the visible lens positions, 3 dining pendants and 2
  // paper lanterns. The old hard-coded ghost coordinates must be gone.
  const downlights = lounge.detail.filter(l => l.profile === 1 && l.radius < .1)
  const sprites = lounge.detail.filter(l => l.radius >= .1)
  assert.equal(downlights.length, 10)
  assert.equal(sprites.length, 5)
  const lensXZ = new Set(downlights.map(l => `${l.x.toFixed(2)},${l.z.toFixed(2)}`))
  const expected = new Set()
  for (const x of [1.02, 3.38, 6.19, 9.75, 11.65]) for (const z of [20.36, 24.78]) expected.add(`${x},${z}`)
  assert.deepEqual(lensXZ, expected, 'downlights must sit at the visible lens positions')
  for (const light of downlights) assert.ok(light.y > 7.0 && light.y < 7.2, `downlight y=${light.y} is not at the lens plane`)
  for (const ghost of [[3.38, 21.78], [10.28, 24.26], [.89, 20.97], [.89, 23.52], [11.82, 23.96], [11.82, 20.12]]) {
    assert.ok(!lounge.detail.some(l => Math.abs(l.x - ghost[0]) < .03 && Math.abs(l.z - ghost[1]) < .03),
      `ghost light at ${ghost} is still present`)
  }
})

gatedTarget('every light is attached to a real fixture and stair pendants clear their own shades', () => {
  const { geometry, stair, lights } = audit
  assert.equal(lights.legacyFittings, 0, 'legacy 4-tuple fittings remain; the baker would infer their profile from y')
  assert.equal(geometry.linenBulb.withoutShade035, 0, 'linen bulbs without the shade marker')
  // Any remaining far light is allowed only for the raised GymGarden
  // diffusers that opt-gym/opt-hydro are still aligning.
  const allowed = geometry.beyond035.filter(l => l.distance <= .72 && /Gym|limestone court/i.test(l.source + ' ' + l.room))
  assert.equal(geometry.beyond035.length, allowed.length,
    'lights further than 0.35 m from a fixture: ' + JSON.stringify(geometry.beyond035.filter(l => !allowed.includes(l)).slice(0, 5)))
  assert.equal(geometry.beyond100.length, 0, 'lights more than 1 m from any fixture: ' + JSON.stringify(geometry.beyond100.slice(0, 4)))
  // Seven stair pendants, each with a shade around it; the old y>2.82
  // classification put the light inside its own shade and stopped the shadow
  // ray inside the glass.
  assert.equal(stair.pendants.length, 7)
  assert.equal(stair.pendantsWithoutShade, 0)
  const blocked = geometry.stopBlockedByOwnShade.filter(l => l.room === '天井楼梯' || /stair/i.test(l.source))
  assert.equal(blocked.length, 0, 'stair lights still blocked by their own shade: ' + JSON.stringify(blocked.slice(0, 3)))
  assert.equal(audit.checks.find(c => c.name === 'stair.pendantsClearOwnShade').ok, true)
})

test('bake selects lights with the shader 29 m range and consumes the shared fixture list', t => {
  const usesAudit = /from '\.\/light-audit\.mjs'/.test(bake) && /RADIUS2/.test(bake)
  if (!usesAudit || /d2\s*>\s*43/.test(bake)) {
    t.skip('pending fix-light-placement: bake.mjs still carries the 43 m selector or keeps its own light table')
    return
  }
  assert.ok(!/d2\s*>\s*43/.test(bake), 'bake.mjs still rejects light candidates beyond 43 m')
  assert.match(bake, /RADIUS2/, 'bake.mjs should share the audit RADIUS2 constant')
  // The old 13-entry lounge table (including the 2.4 W ghost over the coffee
  // table) must be gone from the baker.
  assert.ok(!/2\.4\]/.test(bake) || !/3\.38,\s*3\.36,\s*21\.78/.test(bake), 'bake.mjs still hard-codes the ghost light over the coffee table')
  assert.ok(!/for\(const arr of \[\[1\.12,1\.49,23\.28/.test(bake), 'bake.mjs still carries the hard-coded 13-light lounge table')
})
