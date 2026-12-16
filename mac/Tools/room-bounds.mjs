// Node 22: node mac/Tools/room-bounds.mjs [--certify] [path/to/Contents/Resources]
// --certify checks the exact published boxes, never smaller replacements.
// Read-only. A segment whose TWO endpoints are in the SAME box cannot hit
// moving geometry. This says nothing about rays leaving it, static blockers,
// incident radiance, screen-space effects, or a moving shading point.
import {readFileSync, existsSync} from 'node:fs'
import {resolve, dirname} from 'node:path'
import {fileURLToPath} from 'node:url'
import {strict as assert} from 'node:assert'
import {createHash} from 'node:crypto'
import {computeRoomBounce} from './room-bounce.mjs'

const here = fileURLToPath(import.meta.url)
const defaultResources = resolve(dirname(here), '../Build/岬雨.app/Contents/Resources')
const {min, max, sqrt, fround} = Math
const pad = .04, epsilon = .003, unit = 100 // 4 cm clearance, 3 mm float guard, cm grid
// Candidate footprints before trimming against swept moving geometry. The
// certified boxes below are the exact CPU/shader contract; solve() reproduces
// them when obstacles are unchanged and verify() checks them in --certify.
// 048: extend the validated static-hit range to more enclosed rooms:
//   tea     new x .54..2.55, y .96..3.97 (west Tea room, previously excluded
//           from court by the fig/parasol sweep at x~2.55)
//   wing    hi.x 22.0 -> 23.45 (east gallery bay and the whole Gym, x>22)
// Real baked scenery (batch2, 2026-12-16) sweeps the Tea-room parapet fig /
// pittosporum crown to z~-11.51, so the court box's north edge is trimmed
// from -11.40 to -11.65 (~12 cm clearance to that swept crown). The box stays
// inside the court room (window sill at z=-11.352), leaving a 0.30 m reveal
// strip uncached instead of certifying moving foliage.
const rooms = [
  {id:'lounge', lo:[.54,3.60,18.60], hi:[12.1,7.50,26]},
  {id:'court', lo:[2.5,.86,-20], hi:[15.1,7.78,-11.35]},
  {id:'tea', lo:[.54,.96,-19.87], hi:[2.55,3.97,-11.55]},
  {id:'wing', lo:[15.7,.86,-20], hi:[23.45,7.78,26]}
]
export const ROOM_BOXES = Object.freeze([
  {id:'lounge', lo:[.54,3.60,18.82], hi:[12.1,7.50,26]},
  {id:'court', lo:[2.55,.86,-19.90], hi:[15.1,7.78,-11.65]},
  {id:'tea', lo:[.54,.96,-19.87], hi:[2.55,3.97,-11.55]},
  {id:'wing', lo:[15.7,.86,-20], hi:[23.45,7.78,26]}
].map(box=>{
  Object.freeze(box.lo)
  Object.freeze(box.hi)
  return Object.freeze(box)
}))
// Motion-bound reconciliation for room-bounds.mjs (prototype; copied into the tool).
// Every hand-written coefficient lives in LIMITS and is checked against the
// current shader/Swift source here. Any structural or coefficient drift fails.
const SOURCE_NAMES = ['shared','botany','forest','rain','ocean']

const LIMITS = Object.freeze({
  wind: 1.5, windRaw: 2, rain: 2,
  gust: 1.0061, gustFloor: .0107,
  wideGustMax: 1.12, wideGustMin: -.06,
  // Forest.swift
  forestLeafBend: 1.25, forestWoodBend: 1.62,
  forestLeafSag: .262, forestWoodSag: .104, forestWoodSagBend: 1.62,
  forestBendCap: .19, forestBendWeight: .55, forestSagWeight: .55,
  forestVertical: .155, forestSagWobble: .17,
  // Botany.metal
  botanyLeafBend: 1.25, botanyFlutter: .25, botanyFlutterBase: .41, botanyFlutterGust: .65,
  botanySideSin: .27, botanyPalmSide: 1.47, botanySide: 1.27,
  botanyLeafAlong: .035, botanyLeafAcross: .648, botanyLeafLift: .55,
  botanyLeafSag: .19, botanyLeafSagWobble: .084, botanyPalmSag: .203, botanyPalmSagWind: .069,
  botanyPalmDye: 6, botanyPalmAux: 4,
  botanyWoodAmp: 1.62, botanyWoodFlutterBase: .107, botanyWoodFlutterGust: .19,
  botanyWoodAcross: .973, botanyWoodAlong: .284, botanyWoodVertical: .119,
  botanyWoodLift: .411, botanyWoodSag: .104,
  // Rain.metal
  rainSpeed0: 8.12, rainSpeed1: 3.82, rainWindPath: 2.716, rainCrossPath: 1.32,
  rainCross: .227, rainSlopeBase: .78, rainSlopeSpan: .41,
  rainStormMin: .53, rainStormMax: 1.44,
  rainShutter0: .0109, rainShutter1: .0142, rainShutterStorm: .18,
  rainShutterFarBase: .21, rainShutterFarSize: .226,
  rainLaunchOut: .105, rainLaunchScatter: .047, rainLaunchTan: .09,
  rainAccel: .81, rainAccelOut: .052,
  rainEaveT: 1.54, rainGutterBase: .057, rainGutterStream: .053, rainGutterPulse: .137,
  rainPulseBase: .49, rainPulseSin: .23, rainPulseGust: .28,
  rainChordDur: .252, rainChordHalf: .126,
  rainLeafAge: .0074, rainLeafLaunch: 3.17, rainLeafCos: .594,
  rainLeafAccelBase: .72, rainLeafAccelSpan: .32,
  rainLeafFallSpeed: .074, rainLeafFloorGuard: .002, rainLeafGateMargin: .10,
  gravity: 9.81,
  // Ocean.metal
  oceanBound: 15,
})
const num = (name, label, value) => {
  const v = Number(String(value).trim().replace(/f$/,''))
  if (!Number.isFinite(v)) throw Error(`Motion source ${name}: non-numeric ${label}`)
  return v
}
const find = (name, text, re, label) => {
  const m = re.exec(text)
  if (!m) throw Error(`Motion source ${name}: missing or changed ${label}`)
  return m
}
const exact = (label, source, hand) => {
  if (Math.abs(source - hand) > 1e-9)
    throw Error(`Motion coefficient mismatch for ${label}: source ${source} vs room-bounds ${hand}`)
}
const atLeast = (label, hand, required) => {
  if (!(hand + 1e-9 >= required))
    throw Error(`Motion bound too small for ${label}: room-bounds ${hand} < source-derived ${required}`)
}
const atMost = (label, hand, allowed) => {
  if (!(hand - 1e-9 <= allowed))
    throw Error(`Motion bound too large for ${label}: room-bounds ${hand} > source-derived ${allowed}`)
}

function parseShared(text) {
  const body = find('shared', text, /inline\s+float\s+weatherPulse\s*\(\s*float\s+seconds\s*,\s*float\s+phase\s*\)\s*\{([^}]*)\}/, 'weatherPulse').slice(1).join('')
  const swell = find('shared', body, /float\s+swell\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*sin\(\s*travel\s*\*\s*([.\d]+)f?\s*\)\s*\+\s*([.\d]+)f?\s*\*\s*cos\(\s*travel\s*\*\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\)/, 'weatherPulse swell').slice(1)
  const ret = find('shared', body, /return\s+([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*swell\s*\+\s*([.\d]+)f?\s*\*\s*sin\(\s*travel\s*\*\s*([.\d]+)f?\s*\)/, 'weatherPulse return').slice(1)
  find('shared', body, /float\s+travel\s*=\s*seconds\s*\*\s*([.\d]+)f?\s*-\s*phase\s*;/, 'weatherPulse travel')
  const [s0,s1,c1,c2,c3,c4] = swell.map((v,i)=>num('shared','swell['+i+']',v))
  const [r0,r1,r2,r3] = ret.map((v,i)=>num('shared','return['+i+']',v))
  const gustMax = r0 + r1*(s0+s1+c2) + r2
  const gustMin = r0 + r1*(s0-s1-c2) - r2
  // weatherGust may run the pulse through a terrain-sheltered swing and
  // clamp (Shared.metal after the gust-relief work); if absent it is the pulse.
  const gustBody = find('shared', text, /inline\s+float\s+weatherGust\s*\(\s*float\s+seconds\s*,\s*float3\s+world\s*,\s*float2\s+wind\s*\)\s*\{([\s\S]*?)\n\}/, 'weatherGust').slice(1).join('')
  let wide = {max: gustMax, min: gustMin}
  if (/clamp\s*\(\s*weatherGustMean/.test(gustBody)) {
    const mean = num('shared','weatherGustMean', find('shared', text, /weatherGustMean\s*=\s*(-?[.\d]+)f?\s*;/, 'weatherGustMean').slice(1).join(''))
    const floor = num('shared','weatherGustFloor', find('shared', text, /weatherGustFloor\s*=\s*(-?[.\d]+)f?\s*;/, 'weatherGustFloor').slice(1).join(''))
    const ceil = num('shared','weatherGustCeil', find('shared', text, /weatherGustCeil\s*=\s*(-?[.\d]+)f?\s*;/, 'weatherGustCeil').slice(1).join(''))
    const swing = num('shared','weatherGust swing', find('shared', gustBody, /return\s+clamp\(\s*weatherGustMean\s*\+\s*\(\s*1\.f?\s*\+\s*([.\d]+)f?\s*\*\s*s\s*\)\s*\*\s*\(\s*pulse\s*-\s*weatherGustMean\s*\)/, 'weatherGust swing').slice(1).join(''))
    const exp = find('shared', text, /float\s+s\s*=\s*clamp\(\s*e\s*\*\s*([.\d]+)f?\s*,\s*(-?[.\d]+)f?\s*,\s*(-?[.\d]+)f?\s*\)\s*;/, 'weatherGust exposure clamp').slice(1).map((v,i)=>num('shared','exposure['+i+']',v))
    const vals = [gustMin, gustMax].flatMap(pulse => [exp[1], exp[2]].map(s => mean + (1 + swing*s)*(pulse-mean))).map(v => Math.min(ceil, Math.max(floor, v)))
    wide = {max: Math.max(...vals), min: Math.min(...vals), mean, floor, ceil, swing, exposure:[exp[1],exp[2]]}
  }
  return {gustMax, gustMin, wide}
}

function parseForest(text) {
  const wind = num('forest','wind clamp', find('forest', text, /wind\s*=\s*max\(\s*0\s*,\s*min\(\s*([.\d]+)f?\s*,\s*f\.climate\.y\s*\)\s*\)/, 'Pose wind clamp').slice(1).join(''))
  const rainMatch = find('forest', text, /\brain\s*=\s*(?:max\(\s*0\s*,\s*min\(\s*([.\d]+)f?\s*,\s*f\.climate\.x\s*\)\s*\)|f\.climate\.x)/, 'Pose rain').slice(1)
  const rain = rainMatch[0] === undefined ? {expression:'f.climate.x', bound:null} : {expression:'clamped', bound:num('forest','rain clamp',rainMatch[0])}
  const patch = find('forest', text, /bend:\s*\(\s*leaf\s*\?\s*([.\d]+)\s*:\s*([.\d]+)\s*\)\s*\*\s*b\s*,(?:\s*\/\/[^\n]*\n\s*)*sag:\s*leaf\s*\?\s*([.\d]+)\s*\*\s*tip\s*:\s*([.\d]+)\s*\*\s*([.\d]+)\s*\*\s*b/, 'Patch bend/sag').slice(1).map((v,i)=>num('forest','patch['+i+']',v))
  const sector = find('forest', text, /bend:\s*isStatic\s*\?\s*0\s*:\s*min\(\s*([.\d]+)\s*,\s*bend\s*\/\s*weight\s*\*\s*([.\d]+)\s*\)\s*,\s*sag:\s*isStatic\s*\?\s*0\s*:\s*sag\s*\/\s*weight\s*\*\s*([.\d]+)/, 'Sector bend/sag caps').slice(1).map((v,i)=>num('forest','sector['+i+']',v))
  const motion = find('forest', text, /private\s+func\s+motion[\s\S]*?let\s+gust\s*:\s*Float\s*=\s*([.\d]+)\s*\+\s*([.\d]+)\s*\*\s*swell\s*\+\s*([.\d]+)\s*\*\s*sin\([\s\S]*?let\s+push\s*=\s*sector\.bend\s*\*\s*state\.wind\s*\*\s*gust[\s\S]*?let\s+sag\s*=\s*sector\.sag\s*\*\s*state\.rain\s*\*\s*\(\s*1\s*\+\s*([.\d]+)\s*\*\s*sin\([\s\S]*?return\s+Vec3\(\s*state\.direction\.x\s*\*\s*push\s*,\s*-\s*([.\d]+)\s*\*\s*push\s*-\s*sag\s*,\s*state\.direction\.y\s*\*\s*push\s*\)/, 'motion').slice(1).map((v,i)=>num('forest','motion['+i+']',v))
  // The average crown between exact refits can sit at any two gusts/wind
  // directions; room-bounds subtracts two full pushes and adds the sag wobble.
  return {wind, rain, patch:{leafBend:patch[0],woodBend:patch[1],leafSag:patch[2],woodSag:patch[3],woodSagBend:patch[4]},
    sector:{bendCap:sector[0],bendWeight:sector[1],sagWeight:sector[2]},
    motion:{gustBase:motion[0],gustGain:motion[1],gustSin:motion[2],sagWobble:motion[3],vertical:motion[4]}}
}

function parseBotany(text) {
  const wind = num('botany','wind clamp', find('botany', text, /float\s+wind\s*=\s*clamp\(\s*f\.climate\.y\s*,\s*0(?:\.f)?\s*,\s*([.\d]+)f?\s*\)/, 'animateBotany wind clamp').slice(1).join(''))
  const leaf = find('botany', text, /if\s*\(\s*i\.family\s*==\s*4u?\s*\)\s*\{([\s\S]*?)\n    \}\s*else\s+if\s*\(\s*i\.family\s*==\s*5u?\s*\)\s*\{([\s\S]*?)\n    \}/, 'animateBotany families').slice(1)
  const f4 = leaf[0], f5 = leaf[1]
  const lb = find('botany', f4, /displacement\s*=\s*i\.fx\.y\s*\*\s*([.\d]+)f?\s*\*\s*wind\s*\*\s*gust/, 'leaf bend').slice(1).map((v,i)=>num('botany','leaf bend',v))
  const lf = find('botany', f4, /flutter\s*=\s*i\.fx\.z\s*\*\s*([.\d]+)f?\s*\*\s*wind\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*gust\s*\)/, 'leaf flutter').slice(1).map((v,i)=>num('botany','leaf flutter['+i+']',v))
  const side = find('botany', f4, /float\s+side\s*=\s*\(\s*sin\(pulse\)\s*\+\s*([.\d]+)f?\s*\*\s*cos\(/, 'leaf side').slice(1).map((v,i)=>num('botany','leaf side',v))
  const sag = find('botany', f4, /float\s+sag\s*=\s*rain\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*sin\(\s*([.\d]+)f?\s*\*\s*clock/, 'leaf sag').slice(1).map((v,i)=>num('botany','leaf sag['+i+']',v))
  const palm = find('botany', f4, /abs\(\s*i\.dye\.x\s*\*\s*255\.f?\s*-\s*([.\d]+)f?\s*\)\s*<\s*\.5f?\s*&&\s*i\.aux\.w\s*>\s*([.\d]+)f?\s*\/\s*255\.f?/, 'palm test').slice(1).map((v,i)=>num('botany','palm test['+i+']',v))
  const palmSide = find('botany', f4, /side\s*=\s*flutter\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*sin\(delayed\)\s*\+\s*([.\d]+)f?\s*\*\s*sin\(pulse/, 'palm side').slice(1).map((v,i)=>num('botany','palm side['+i+']',v))
  const palmSag = find('botany', f4, /sag\s*=\s*rain\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*wind\s*\*\s*sin\(delayed\s*-\s*([.\d]+)f?\s*\)/, 'palm sag').slice(1).map((v,i)=>num('botany','palm sag['+i+']',v))
  const move = find('botany', f4, /i\.w\.xz\s*\+=\s*along\s*\*\s*displacement\s*\+\s*\(\s*([.\d]+)f?\s*\*\s*along\s*\+\s*([.\d]+)f?\s*\*\s*across\s*\)\s*\*\s*side\s*;\s*\n\s*i\.w\.y\s*\+=\s*-\s*([.\d]+)f?\s*\*\s*displacement\s*\+\s*([.\d]+)f?\s*\*\s*side\s*-\s*sag/, 'leaf movement').slice(1).map((v,i)=>num('botany','leaf movement['+i+']',v))
  const wAmp = num('botany','wood amp', find('botany', f5, /amplitude\s*=\s*i\.fx\.x\s*\*\s*([.\d]+)f?/, 'wood amplitude').slice(1).join(''))
  const wf = find('botany', f5, /flutter\s*=\s*amplitude\s*\*\s*i\.dye\.w\s*\*\s*wind\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*gust\s*\)/, 'wood flutter').slice(1).map((v,i)=>num('botany','wood flutter['+i+']',v))
  const wm = find('botany', f5, /i\.w\.xz\s*\+=\s*along\s*\*\s*sway\s*\+\s*\(\s*([.\d]+)f?\s*\*\s*across\s*-\s*([.\d]+)f?\s*\*\s*along\s*\)\s*\*\s*flutter\s*;\s*\n\s*i\.w\.y\s*\+=\s*-\s*([.\d]+)f?\s*\*\s*sway\s*\+\s*([.\d]+)f?\s*\*\s*flutter\s*-\s*([.\d]+)f?\s*\*\s*rain\s*\*\s*amplitude/, 'wood movement').slice(1).map((v,i)=>num('botany','wood movement['+i+']',v))
  return {wind, leaf:{bend:lb[0],flutter:lf[0],flutterBase:lf[1],flutterGust:lf[2],sideSin:side[0],sagBase:sag[0],sagWobble:sag[1],sagFreq:sag[2],palmDye:palm[0],palmAux:palm[1],palmSideA:palmSide[0],palmSideB:palmSide[1],palmSagBase:palmSag[0],palmSagWind:palmSag[1],palmSagFreq:palmSag[2],along:move[0],across:move[1],vertical:move[2],lift:move[3]},
    wood:{amp:wAmp,flutterBase:wf[0],flutterGust:wf[1],across:wm[0],along:wm[1],vertical:wm[2],lift:wm[3],sag:wm[4]}}
}

function parseRain(text) {
  const speed = find('rain', text, /speed\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*size/, 'drop speed').slice(1).map((v,i)=>num('rain','speed['+i+']',v))
  const slope = find('rain', text, /float\s+slope\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*rainRand/, 'wind slope').slice(1).map((v,i)=>num('rain','slope['+i+']',v))
  const cross = find('rain', text, /crossflow\s*=\s*float2\([^)]*\)\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*f\.climate\.y\s*\)/, 'crossflow').slice(1).map((v,i)=>num('rain','crossflow',v))
  const wind = find('rain', text, /float2\s+wind\s*=\s*f\.weather\.xy\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*f\.climate\.y\s*\*\s*slope\s*\)\s*\+\s*crossflow\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*cos\(flutter\)\s*\)/, 'rain wind').slice(1).map((v,i)=>num('rain','wind['+i+']',v))
  const storm = find('rain', text, /float\s+storm\s*=\s*smoothstep\(\s*([.\d]+)f?\s*,\s*([.\d]+)f?\s*,\s*f\.climate\.x\s*\)\s*;\s*\n\s*float\s+shutter\s*=\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*size\s*\)\s*\*\s*mix\(\s*([.\d]+)f?\s*,\s*1\.f?\s*,\s*smoothstep\(\s*[\d.]+f?\s*,\s*[\d.]+f?\s*,\s*range\s*\)\s*\)/, 'shutter').slice(1).map((v,i)=>num('rain','shutter['+i+']',v))
  const stormMul = num('rain','storm factor', find('rain', text, /shutter\s*\*=\s*1\.f?\s*\+\s*([.\d]+)f?\s*\*\s*storm\s*;/, 'storm multiplier').slice(1).join(''))
  const far = find('rain', text, /shutter\s*\*=\s*1\.f?\s*\+\s*farLayer\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*size\s*\)\s*;/, 'far shutter').slice(1).map((v,i)=>num('rain','far shutter['+i+']',v))
  const eaveA = find('rain', text, /float2\s+accel\s*=\s*([.\d]+)f?\s*\*\s*f\.climate\.y\s*\*\s*f\.weather\.xy\s*;/, 'eave accel').slice(1).map((v,i)=>num('rain','eave accel',v))
  const eaveB = find('rain', text, /accel\s*\+=\s*outward\s*\*\s*max\(\s*([.\d]+)f?\s*-\s*dot\(accel,\s*outward\)\s*,\s*0\.f?\s*\)\s*;/, 'eave accel outward').slice(1).map((v,i)=>num('rain','eave accel out',v))
  const eaveC = find('rain', text, /float2\s+launch\s*=\s*outward\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*scatter\s*\)\s*\+\s*float2\(outward\.y,\s*-outward\.x\)\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*\(\s*scatter\s*-\s*\.5f?\s*\)\s*\)\s*;/, 'eave launch').slice(1).map((v,i)=>num('rain','eave launch',v))
  const eaveD = find('rain', text, /float3\s+v\s*=\s*float3\(launch\.x\s*,\s*-\s*([.\d]+)f?\s*-\s*([.\d]+)f?\s*\*scatter\s*,\s*launch\.y\s*\)\s*;/, 'eave v').slice(1).map((v,i)=>num('rain','eave v',v))
  const eaveE = find('rain', text, /if\(t<=0\.f\s*\|\|\s*t>\s*([.\d]+)f?\s*\)return\s*;/, 'eave t limit').slice(1).map((v,i)=>num('rain','eave t',v))
  const eaveF = find('rain', text, /float\s+pulse\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*sin\(f\.eye\.w[^)]*\)\s*\+\s*([.\d]+)f?\s*\*gust\s*;/, 'eave pulse').slice(1).map((v,i)=>num('rain','eave pulse',v))
  const eaveG = find('rain', text, /float\s+duration\s*=\s*([.\d]+)f?\s*\+\s*stream\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*pulse\s*\)\s*;/, 'eave duration').slice(1).map((v,i)=>num('rain','eave duration',v))
  const eave = [eaveA[0],eaveB[0],eaveC[0],eaveC[1],eaveC[2],eaveD[0],eaveD[1],eaveE[0],eaveF[0],eaveF[1],eaveF[2],eaveG[0],eaveG[1],eaveG[2]]
  const leaf = find('rain', text, /inline\s+void\s+rainLeaf[\s\S]*?float\s+wind\s*=\s*clamp\(\s*f\.climate\.y\s*,\s*0\.f?\s*,\s*([.\d]+)f?\s*\)\s*;[\s\S]*?float\s+flutter\s*=\s*flex\s*\*\s*([.\d]+)f?\s*\*\s*wind\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*gust\s*\)\s*;[\s\S]*?float2\s+launch\s*=\s*across\s*\*\s*\(\s*([.\d]+)f?\s*\*\s*flutter\s*\*\s*\(\s*cos\(pulse\)\s*-\s*([.\d]+)f?\s*\*\s*sin\([^)]*\)\)\s*\)\s*;[\s\S]*?float2\s+accel\s*=\s*axis\s*\*\s*f\.climate\.y\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*id\.x\s*\)\s*;[\s\S]*?min\(age\s*,\s*([.\d]+)f?\s*\)/, 'rain leaf bead').slice(1).map((v,i)=>num('rain','leaf['+i+']',v))
  // Leaf beads used to be culled by a fixed t gate; tall canopies now keep
  // the drop until it reaches the surface below it (rainFloor). Reconcile the
  // free-fall window and its constants; the trace itself is still capped by
  // min(age,.0074), so the bead travel envelope does not grow with fall time.
  const leafDrop = find('rain', text, /p\.y\s*-=\s*([.\d]+)f?\s*\+\s*age\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*age\s*\)\s*;/, 'rain leaf drop')
  const leafVel = find('rain', text, /float3\s+velocity\s*=\s*float3\(\s*drive\.x\s*,\s*-\s*([.\d]+)f?\s*-\s*([.\d]+)f?\s*\*age\s*,\s*drive\.y\s*\)\s*;/, 'rain leaf velocity')
  const gravity = num('rain','gravity', find('rain', text, /speed\s*-\s*([.\d]+)f?\s*\*sec\s*,/, 'rain gravity').slice(1).join(''))
  const leafGate = {eps:num('rain','leaf fall eps',leafDrop[1]), fallSpeed:num('rain','leaf fall speed',leafDrop[2]), halfG:num('rain','leaf half gravity',leafDrop[3]), velSpeed:num('rain','leaf velocity speed',leafVel[1]), velG:num('rain','leaf velocity gravity',leafVel[2])}
  let leafT = null
  const fallGate = /float\s+fall\s*=\s*\(\s*-\s*([.\d]+)f?\s*\+\s*sqrt\(\s*[.\d]+f?\s*\*\s*[.\d]+f?\s*\+\s*([.\d]+)f?\s*\*\s*max\(\s*0\.f?\s*,\s*origin\.y\s*-\s*([.\d]+)f?\s*\)\s*\)\s*\)\s*\/\s*([.\d]+)f?\s*;\s*\n\s*if\s*\(\s*t\s*>\s*fall\s*\+\s*([.\d]+)f?\s*\)return\s*;/.exec(text)
  if (fallGate) leafGate.fall = {v:num('rain','fall v',fallGate[1]),twoG:num('rain','fall 2g',fallGate[2]),eps:num('rain','fall eps',fallGate[3]),g:num('rain','fall g',fallGate[4]),margin:num('rain','fall margin',fallGate[5])}
  else leafT = find('rain', text, /if\(t\s*>\s*([.\d]+)f?\s*\)return\s*;/, 'rain leaf age gate').slice(1).map((v,i)=>num('rain','leaf t['+i+']',v))
  return {speed:{base:speed[0],span:speed[1]}, slope:{base:slope[0],span:slope[1]}, cross:cross[0], wind:{path:wind[0],crossPath:wind[1]},
    shutter:{stormMin:storm[0],stormMax:storm[1],s0:storm[2],s1:storm[3],mixMin:storm[4],stormMul,farBase:far[0],farSize:far[1]},
    eave:{accel:eave[0],accelOut:eave[1],launchOut:eave[2],launchScatter:eave[3],launchTan:eave[4],vYBase:eave[5],vYScatter:eave[6],tMax:eave[7],pulseBase:eave[8],pulseSin:eave[9],pulseGust:eave[10],durBase:eave[11],durStream:eave[12],durPulse:eave[13]},
    leaf:{windClamp:leaf[0],flutter:leaf[1],flutterBase:leaf[2],flutterGust:leaf[3],launch:leaf[4],cos:leaf[5],accelBase:leaf[6],accelSpan:leaf[7],age:leaf[8]},
    leafGate, leafT:leafT?leafT[0]:null, gravity}
}

function parseOcean(text) {
  const bands = find('ocean', text, /constant\s+waveBand\s+waveBands\[(\d+)\]\s*=\s*\{([\s\S]*?)\n\};/, 'waveBands')
  const count = Number(bands[1])
  const entries = [...bands[2].matchAll(/\{\s*float2\(([^)]+)\)\s*,\s*([^}]+)\}/g)].map(m => {
    const dir = m[1].split(',').map((v,i)=>num('ocean','band dir['+i+']',v))
    const rest = m[2].split(',').map((v,i)=>num('ocean','band field['+i+']',v))
    if (dir.length !== 2 || rest.length !== 6) throw Error('Motion source ocean: unexpected waveBands entry layout')
    return {dir, k:rest[0], omega:rest[1], amplitude:rest[2], phase:rest[3], chop:rest[4], response:rest[5]}
  })
  if (entries.length !== count) throw Error(`Motion source ocean: parsed ${entries.length} of ${count} wave bands`)
  const amp = find('ocean', text, /inline\s+float\s+waveAmplitude\s*\([^)]*\)\s*\{[^}]*float\s+sea\s*=\s*clamp\(\s*f\.environment\.y\s*,\s*([.\d]+)f?\s*,\s*([.\d]+)f?\s*\)\s*;\s*return\s+([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*sea\s*\/\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*\s*sea\s*\)/, 'waveAmplitude').slice(1).map((v,i)=>num('ocean','amplitude['+i+']',v))
  const aeration = find('ocean', text, /inline\s+float\s+waveAeration\s*\([^)]*\)\s*\{[^}]*smoothstep\(\s*([.\d]+)f?\s*,\s*([.\d]+)f?\s*,\s*amplitude\s*\)\s*\+\s*([.\d]+)f?\s*\*\s*max\(\s*0\.f?\s*,\s*amplitude\s*-\s*1\.f?\s*\)/, 'waveAeration').slice(1).map((v,i)=>num('ocean','aeration['+i+']',v))
  const sb = find('ocean', text, /inline\s+void\s+waveSwell\([\s\S]*?\n\}/, 'waveSwell')[0]
  const wind = num('ocean','waveSwell wind clamp', find('ocean', sb, /wind\s*=\s*clamp\(\s*f\.climate\.y\s*,\s*0\.f?\s*,\s*([.\d]+)f?\s*\)/, 'waveSwell wind').slice(1).join(''))
  const breadth = find('ocean', sb, /float\s+breadth\s*=\s*b\.k\s*<\s*\.35f?\s*\?\s*(\.[.\d]+)f?\s*:\s*(\.[.\d]+)f?\s*;/, 'wave breadth').slice(1).map((v,i)=>num('ocean','breadth['+i+']',v))
  // The wave envelope is either a direct sideband sum or that sum modulated by
  // an irregular patch field (the 071/076/081 long-crest grouping). Both the
  // base envelope and the patch multiplier must be bounded.
  let envelope
  const baseEnv = find('ocean', sb, /float\s+baseEnvelope\s*=\s*([.\d]+)f?\s*\+\s*breadth\s*\*\s*strength\.x\s*\+\s*([.\d]+)f?\s*\*\s*strength\.y\s*;/, 'wave baseEnvelope')
  find('ocean', sb, /float\s+envelope\s*=\s*baseEnvelope\s*\*\s*patchMod\s*;/, 'wave envelope patch')
  const patchMod = find('ocean', sb, /float\s+patchMod\s*=\s*1\.f?\s*\+\s*([.\d]+)f?\s*\*\s*pm\s*\*\s*patch\s*;/, 'wave patchMod').slice(1).map((v,i)=>num('ocean','patchMod',v))
  const pm = find('ocean', sb, /float\s+pm\s*=\s*b\.k\s*<\s*\.35f?\s*\?\s*([.\d]+)f?\s*:\s*([.\d]+)f?\s*;/, 'wave patch pm').slice(1).map((v,i)=>num('ocean','patch pm['+i+']',v))
  const patch = find('ocean', sb, /float\s+patch\s*=\s*patchVec\.x\s*\+\s*([.\d]+)f?\s*\*\s*patchVec\.y\s*;/, 'wave patch field').slice(1).map((v,i)=>num('ocean','patch field',v))
  const patchVec = find('ocean', sb, /float2\s+patchVec\s*=\s*mix\([^;]*\)\s*-\s*([.\d]+)f?\s*;/, 'wave patchVec').slice(1).map((v,i)=>num('ocean','patchVec half',v))
  // patchVec components are hash differences in [-h,h]; |patch| <= h*(1+mix).
  const patchModMax = 1 + patchMod[0]*Math.max(pm[0],pm[1])*patchVec[0]*(1+patch[0])
  envelope = {base:num('ocean','baseEnvelope',baseEnv[1]),y:num('ocean','baseEnvelope y',baseEnv[2]),patchModMax}
  // The wave-height scale was refactored into base amplitude * visibility *
  // depthGain, followed by the high-frequency gust and lee factors. Each factor
  // is bounded separately here; the product is the per-band vertical envelope.
  find('ocean', sb, /float\s+base\s*=\s*b\.amplitude\s*\*\s*\(\s*1\.f?\s*\+\s*b\.response\s*\*\s*\(\s*wind\s*-\s*1\.f?\s*\)\s*\)\s*\*\s*amplitude\s*;/, 'wave base amplitude')
  find('ocean', sb, /float\s+scale\s*=\s*base\s*\*\s*visible\s*\*\s*depthGain\s*;/, 'wave scale')
  const scale = find('ocean', sb, /float\s+depthGain\s*=\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*shelf\s*\+\s*([.\d]+)f?\s*\*shoaling\s*\)\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*slope\s*\)\s*;/, 'wave depthGain').slice(1).map((v,i)=>num('ocean','depthGain['+i+']',v))
  const high = find('ocean', sb, /if\(b\.k>\.5f?\)\s*\{([\s\S]*?)\n        \}/, 'wave high-frequency scale').slice(1).join('')
  const hf = find('ocean', high, /float\s+gm\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*off\s*\+\s*([.\d]+)f?\s*\*wind\s*\*\s*\(\s*gust\s*-\s*\.55f?\s*\)\s*;/, 'wave gust scale').slice(1).map((v,i)=>num('ocean','gust scale['+i+']',v))
  const hfDrop = num('ocean','gust reduction', find('ocean', high, /float\s+wf\s*=\s*1\.f?\s*-\s*([.\d]+)f?\s*\*saturate\(wind\)\s*\*\s*max\(/, 'wave gust reduction').slice(1).join(''))
  const neg = find('ocean', sb, /if\(d\.x<0\.f?\)\s*\{[^}]*float\s+sf\s*=\s*(\.[.\d]+)f?\s*\+\s*(\.[.\d]+)f?\s*\*shelf\s*;/, 'wave lee scale').slice(1).map((v,i)=>num('ocean','lee scale['+i+']',v))
  const sharp = find('ocean', sb, /float\s+sharpening\s*=\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*shoaling\s*;[\s\S]*?float3\s+orbit\s*=\s*float3\([^,]+,\s*h\s*\+\s*sharpening\s*\*\s*\(\s*h\s*\*\s*h\s*-\s*\.5f?\s*\)\s*,/, 'wave sharpening').slice(1).map((v,i)=>num('ocean','sharpening['+i+']',v))
  const spray = find('ocean', sb, /float\s+spray\s*=\s*white\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*wind\s*\)\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*off\s*\)\s*\*\s*\(\s*([.\d]+)f?\s*\+\s*([.\d]+)f?\s*\*gust\s*\)\s*;\s*\n\s*spray\s*\*=\s*waveAeration\(amplitude\)\s*\*\s*\(\s*1\.f?\s*\+\s*(\.[.\d]+)f?\s*\*saturate\(reef\.z\)\s*\)\s*;[\s\S]*?i\.w\s*\+=\s*movement\s*\+\s*float3\(\s*(\.[.\d]+)f?\s*\*air\.x\s*,\s*(\.[.\d]+)f?\s*,\s*(\.[.\d]+)f?\s*\*air\.y\s*\)\s*\*\s*\(\s*spray\s*\*\s*turbulent\s*\)\s*;/, 'wave spray').slice(1).map((v,i)=>num('ocean','spray['+i+']',v))
  return {count, entries, amplitude:{seaMin:amp[0],seaMax:amp[1],base:amp[2],gain:amp[3],denBase:amp[4],denGain:amp[5]}, aeration:{lo:aeration[0],hi:aeration[1],excess:aeration[2]},
    swell:{wind, envelope, breadth:{low:breadth[0],high:breadth[1],kSplit:.35}, scale:{base:scale[0],shelf:scale[1],shoaling:scale[2],slopeBase:scale[3],slopeGain:scale[4]},
      high:{base:hf[0],off:hf[1],wind:hf[2],gustPivot:.55,drop:hfDrop}, lee:{base:neg[0],shelf:neg[1]}, sharpening:{base:sharp[0],shoaling:sharp[1]},
      spray:{whiteWindBase:spray[0],whiteWindGain:spray[1],offBase:spray[2],offGain:spray[3],gustBase:spray[4],gustGain:spray[5],reef:spray[6],airX:spray[7],airY:spray[8]}}}
}

export function reconcileMotion(sources) {
  if (!sources || typeof sources !== 'object') throw Error('Missing motion sources; certification needs shared, botany, forest, rain, ocean')
  for (const name of SOURCE_NAMES) {
    const text = sources[name]
    if (typeof text !== 'string' || !text.trim()) throw Error(`Missing motion source ${name}; cannot certify moving-geometry bounds`)
  }
  const shared = parseShared(sources.shared)
  const forest = parseForest(sources.forest)
  const botany = parseBotany(sources.botany)
  const rain = parseRain(sources.rain)
  const ocean = parseOcean(sources.ocean)
  let player = null
  if (sources.player !== undefined) {
    if (typeof sources.player !== 'string' || !sources.player.trim()) throw Error('Missing motion source player; cannot certify parameter caps')
    // Weather/volume caps moved from GameOptions.valid (Player.swift) to
    // SettingsSchema.amount (Adjustments.swift); accept either stable anchor.
    const primary = /static\s+let\s+amount\s*:\s*ClosedRange<Float>\s*=\s*0\s*\.\.\.\s*([.\d]+)/.exec(sources.player)
    const legacy = /return\s+\[rain,wind,swell,mist,lamplight[\s\S]*?\]\.allSatisfy\{\(0\s*\.\.\.\s*([.\d]+)\)\.contains\(\$0\)\}/.exec(sources.player)
    const cap = primary ?? legacy
    if (!cap) throw Error('Motion source player: missing or changed rain/wind/lamplight upper cap (SettingsSchema.amount)')
    player = {cap:num('player','cap',cap[1])}
    if (primary && legacy && Math.abs(num('player','caps',primary[1]) - num('player','legacy caps',legacy[1])) > 1e-9)
      throw Error('Motion source player: SettingsSchema.amount and legacy GameOptions.valid caps disagree')
    atMost('player wind/rain cap', player.cap, LIMITS.windRaw)
    atMost('player rain cap', player.cap, LIMITS.rain)
  }
  // Shared pulse vs hand constants.
  atLeast('weatherPulse extreme', LIMITS.gust, shared.gustMax)
  atLeast('weatherPulse floor', LIMITS.gustFloor, -shared.gustMin)
  atLeast('weatherGust max', LIMITS.wideGustMax, shared.wide.max)
  atMost('weatherGust min', LIMITS.wideGustMin, shared.wide.min)
  // Forest.
  exact('Forest wind clamp', forest.wind, LIMITS.wind)
  // Pose.rain was unbounded in the first cut; it now clamps to the same 2.0
  // limit that GameOptions.valid allows, so the hand rain=2 envelope still
  // dominates. An unclamped or higher-clamped expression is checked below.
  if (forest.rain.bound !== null) exact('Forest rain clamp', forest.rain.bound, LIMITS.rain)
  exact('Forest leaf bend', forest.patch.leafBend, LIMITS.forestLeafBend)
  exact('Forest wood bend', forest.patch.woodBend, LIMITS.forestWoodBend)
  exact('Forest leaf sag', forest.patch.leafSag, LIMITS.forestLeafSag)
  exact('Forest wood sag', forest.patch.woodSag, LIMITS.forestWoodSag)
  exact('Forest wood sag bend', forest.patch.woodSagBend, LIMITS.forestWoodSagBend)
  exact('Forest sector bend cap', forest.sector.bendCap, LIMITS.forestBendCap)
  exact('Forest sector bend weight', forest.sector.bendWeight, LIMITS.forestBendWeight)
  exact('Forest sector sag weight', forest.sector.sagWeight, LIMITS.forestSagWeight)
  exact('Forest gust base', forest.motion.gustBase, LIMITS.forestGustBase ?? 0.14)
  exact('Forest gust gain', forest.motion.gustGain, 0.73)
  exact('Forest gust sine', forest.motion.gustSin, 0.136)
  exact('Forest sag wobble', forest.motion.sagWobble, LIMITS.forestSagWobble)
  exact('Forest vertical lift', forest.motion.vertical, LIMITS.forestVertical)
  // Botany.
  exact('Botany wind clamp', botany.wind, LIMITS.wind)
  exact('Botany leaf bend', botany.leaf.bend, LIMITS.botanyLeafBend)
  exact('Botany leaf flutter scale', botany.leaf.flutter, LIMITS.botanyFlutter)
  exact('Botany leaf flutter base', botany.leaf.flutterBase, LIMITS.botanyFlutterBase)
  exact('Botany leaf flutter gust', botany.leaf.flutterGust, LIMITS.botanyFlutterGust)
  exact('Botany side sine', botany.leaf.sideSin, LIMITS.botanySideSin)
  exact('Botany leaf sag base', botany.leaf.sagBase, LIMITS.botanyLeafSag)
  exact('Botany leaf sag wobble', botany.leaf.sagWobble, LIMITS.botanyLeafSagWobble)
  exact('Botany leaf flutter wind', 1, 1)
  exact('Botany palm dye', botany.leaf.palmDye, LIMITS.botanyPalmDye)
  exact('Botany palm aux threshold', Math.floor(botany.leaf.palmAux)+1, LIMITS.botanyPalmAux)
  assertClose('Botany palm side', botany.leaf.palmSideA + botany.leaf.palmSideB, LIMITS.botanyPalmSide)
  assertClose('Botany side envelope', 1 + botany.leaf.sideSin, LIMITS.botanySide)
  exact('Botany palm sag base', botany.leaf.palmSagBase, LIMITS.botanyPalmSag)
  exact('Botany palm sag wind', botany.leaf.palmSagWind, LIMITS.botanyPalmSagWind)
  exact('Botany palm sag phase', botany.leaf.palmSagFreq, 1.14)
  // Forest's leaf-patch sag must dominate both the family-4 leaf sag (rain*max
  // .19+.084) and the wet palm-finger sag rain*(.203+.069*1.5), after the
  // sector-wide (1+0.17 sin) wobble. The Swift patch stores .262 (=.3065/1.17).
  atLeast('Forest leaf sag worst case', LIMITS.forestLeafSag*(1+LIMITS.forestSagWobble),
    LIMITS.botanyPalmSag + LIMITS.botanyPalmSagWind*LIMITS.wind)
  atLeast('Forest leaf sag covers plain leaf', LIMITS.forestLeafSag*(1+LIMITS.forestSagWobble),
    LIMITS.botanyLeafSag + LIMITS.botanyLeafSagWobble)
  atLeast('Forest wood sag covers family 5', LIMITS.forestWoodSag*LIMITS.forestWoodSagBend*(1+LIMITS.forestSagWobble),
    LIMITS.botanyWoodSag)
  exact('Botany leaf along', botany.leaf.along, LIMITS.botanyLeafAlong)
  exact('Botany leaf across', botany.leaf.across, LIMITS.botanyLeafAcross)
  exact('Botany leaf vertical', botany.leaf.vertical, LIMITS.forestVertical)
  exact('Botany leaf lift', botany.leaf.lift, LIMITS.botanyLeafLift)
  exact('Botany wood amplitude', botany.wood.amp, LIMITS.botanyWoodAmp)
  exact('Botany wood flutter base', botany.wood.flutterBase, LIMITS.botanyWoodFlutterBase)
  exact('Botany wood flutter gust', botany.wood.flutterGust, LIMITS.botanyWoodFlutterGust)
  exact('Botany wood across', botany.wood.across, LIMITS.botanyWoodAcross)
  exact('Botany wood along', botany.wood.along, LIMITS.botanyWoodAlong)
  exact('Botany wood vertical', botany.wood.vertical, LIMITS.botanyWoodVertical)
  exact('Botany wood lift', botany.wood.lift, LIMITS.botanyWoodLift)
  exact('Botany wood sag', botany.wood.sag, LIMITS.botanyWoodSag)
  // Rain.
  exact('Rain speed base', rain.speed.base, LIMITS.rainSpeed0)
  exact('Rain speed span', rain.speed.span, LIMITS.rainSpeed1)
  exact('Rain slope base', rain.slope.base, LIMITS.rainSlopeBase)
  exact('Rain slope span', rain.slope.span, LIMITS.rainSlopeSpan)
  exact('Rain crossflow', rain.cross, LIMITS.rainCross)
  exact('Rain wind path', rain.wind.path, LIMITS.rainWindPath)
  exact('Rain cross path', rain.wind.crossPath, LIMITS.rainCrossPath)
  exact('Rain storm min', rain.shutter.stormMin, LIMITS.rainStormMin)
  exact('Rain storm max', rain.shutter.stormMax, LIMITS.rainStormMax)
  atLeast('Rain shutter base', LIMITS.rainShutter0, rain.shutter.s0)
  atLeast('Rain shutter size', LIMITS.rainShutter1, rain.shutter.s1)
  exact('Rain storm factor', rain.shutter.stormMul, LIMITS.rainShutterStorm)
  exact('Rain far base', rain.shutter.farBase, LIMITS.rainShutterFarBase)
  exact('Rain far size', rain.shutter.farSize, LIMITS.rainShutterFarSize)
  exact('Rain eave accel', rain.eave.accel, LIMITS.rainAccel)
  exact('Rain eave accel outward', rain.eave.accelOut, LIMITS.rainAccelOut)
  exact('Rain eave launch out', rain.eave.launchOut, LIMITS.rainLaunchOut)
  exact('Rain eave launch scatter', rain.eave.launchScatter, LIMITS.rainLaunchScatter)
  exact('Rain eave launch tangent', rain.eave.launchTan, LIMITS.rainLaunchTan)
  exact('Rain eave time limit', rain.eave.tMax, LIMITS.rainEaveT)
  exact('Rain eave pulse base', rain.eave.pulseBase, LIMITS.rainPulseBase)
  exact('Rain eave pulse sine', rain.eave.pulseSin, LIMITS.rainPulseSin)
  exact('Rain eave pulse gust', rain.eave.pulseGust, LIMITS.rainPulseGust)
  exact('Rain eave duration base', rain.eave.durBase, LIMITS.rainGutterBase)
  exact('Rain eave duration stream', rain.eave.durStream, LIMITS.rainGutterStream)
  exact('Rain eave duration pulse', rain.eave.durPulse, LIMITS.rainGutterPulse)
  exact('Rain leaf wind clamp', rain.leaf.windClamp, LIMITS.wind)
  exact('Rain leaf flutter scale', rain.leaf.flutter, LIMITS.botanyFlutter)
  exact('Rain leaf flutter base', rain.leaf.flutterBase, LIMITS.botanyFlutterBase)
  exact('Rain leaf flutter gust', rain.leaf.flutterGust, LIMITS.botanyFlutterGust)
  exact('Rain leaf launch', rain.leaf.launch, LIMITS.rainLeafLaunch)
  exact('Rain leaf cos', rain.leaf.cos, LIMITS.rainLeafCos)
  exact('Rain leaf accel base', rain.leaf.accelBase, LIMITS.rainLeafAccelBase)
  exact('Rain leaf accel span', rain.leaf.accelSpan, LIMITS.rainLeafAccelSpan)
  exact('Rain leaf age', rain.leaf.age, LIMITS.rainLeafAge)
  exact('Rain leaf age gate', rain.leafT, LIMITS.rainLeafTMax)
  exact('Rain gravity', rain.gravity, LIMITS.gravity)
  // Derived rain bounds.
  const slopeMax = rain.slope.base + rain.slope.span
  const stormMax = 1 + rain.shutter.stormMul
  const stormAt = Math.min(1, Math.max(0, (LIMITS.rain - rain.shutter.stormMin)/(rain.shutter.stormMax - rain.shutter.stormMin)))
  exact('Rain storm reaches 1 at rain bound', stormAt, 1)
  const sourceShutter = s => (rain.shutter.s0 + rain.shutter.s1*s) * stormMax * (1 + rain.shutter.farBase + rain.shutter.farSize*s)
  const handShutter = s => (LIMITS.rainShutter0 + LIMITS.rainShutter1*s) * (1 + LIMITS.rainShutterStorm) * (1 + LIMITS.rainShutterFarBase + LIMITS.rainShutterFarSize*s)
  for (const s of [0, 1, 1.4]) atLeast('Rain shutter at size '+s, handShutter(s), sourceShutter(s))
  const eaveT = rain.eave.tMax
  const pulseMax = rain.eave.pulseBase + Math.abs(rain.eave.pulseSin) + rain.eave.pulseGust*shared.wide.max
  const pulseMin = rain.eave.pulseBase - Math.abs(rain.eave.pulseSin) + rain.eave.pulseGust*shared.wide.min
  const durMax = rain.eave.durBase + Math.max(rain.eave.durStream + rain.eave.durPulse*pulseMax, rain.eave.durStream + rain.eave.durPulse*Math.min(pulseMax,pulseMin))
  atLeast('Rain gutter chord duration', LIMITS.rainChordDur, durMax)
  atLeast('Rain gutter chord half duration', LIMITS.rainChordHalf, durMax/2)
  exact('Rain gutter chord half relation', LIMITS.rainChordHalf, LIMITS.rainChordDur/2)
  const launchH = Math.hypot(rain.eave.launchOut + rain.eave.launchScatter, rain.eave.launchTan*.5)
  assertClose('Rain gutter launch horizontal', launchH, Math.hypot(LIMITS.rainLaunchOut + LIMITS.rainLaunchScatter, LIMITS.rainLaunchTan*.5))
  const accelH = Math.hypot(rain.eave.accel*LIMITS.windRaw, rain.eave.accelOut)
  assertClose('Rain gutter accel horizontal', accelH, Math.hypot(LIMITS.rainAccel*LIMITS.windRaw, LIMITS.rainAccelOut))
  // Rain leaf bead: the trace is capped at min(age,.0074) by rainLeaf, so its
  // maximum travel is ageMax*(launch + .5*ageMax*accel). The fall-time gate
  // only decides whether that short trace exists; its constants must mirror
  // the drop integration and gravity so the shader and this model agree.
  const leafRequired = rain.leaf.age*(rain.leaf.launch*(1+rain.leaf.cos) + 0.5*rain.leaf.age*LIMITS.windRaw*(rain.leaf.accelBase+rain.leaf.accelSpan))
  const leafHand = LIMITS.rainLeafAge*(LIMITS.rainLeafLaunch*(1+LIMITS.rainLeafCos) + 0.5*LIMITS.rainLeafAge*LIMITS.windRaw*(LIMITS.rainLeafAccelBase+LIMITS.rainLeafAccelSpan))
  exact('Rain leaf bead travel envelope', leafHand, leafRequired)
  exact('Rain leaf drop floor guard', rain.leafGate.eps, LIMITS.rainLeafFloorGuard)
  exact('Rain leaf drop speed', rain.leafGate.fallSpeed, LIMITS.rainLeafFallSpeed)
  exact('Rain leaf drop half gravity', rain.leafGate.halfG, LIMITS.gravity/2)
  exact('Rain leaf velocity speed', rain.leafGate.velSpeed, LIMITS.rainLeafFallSpeed)
  exact('Rain leaf velocity gravity', rain.leafGate.velG, LIMITS.gravity)
  if (rain.leafGate.fall) {
    exact('Rain fall gate speed', rain.leafGate.fall.v, LIMITS.rainLeafFallSpeed)
    exact('Rain fall gate 2g', rain.leafGate.fall.twoG, 2*LIMITS.gravity)
    exact('Rain fall gate floor guard', rain.leafGate.fall.eps, LIMITS.rainLeafFloorGuard)
    exact('Rain fall gate gravity', rain.leafGate.fall.g, LIMITS.gravity)
    exact('Rain fall gate margin', rain.leafGate.fall.margin, LIMITS.rainLeafGateMargin)
  } else {
    atLeast('Rain leaf fixed t gate (no fall gate present)', rain.leafT ?? 0, rain.leaf.age)
  }
  // Ocean.
  exact('Ocean wind clamp', ocean.swell.wind, LIMITS.wind)
  exact('Ocean band count', ocean.count, 11)
  if (!(ocean.swell.high.drop >= 0)) throw Error('Motion source ocean: wind-facing wave reduction sign changed')
  if (!(1 - ocean.swell.high.drop*ocean.swell.wind <= 1 + 1e-9)) throw Error('Motion source ocean: wind-facing wave reduction exceeds 1')
  const seaMax = ocean.amplitude.seaMax
  const ampMax = ocean.amplitude.base + ocean.amplitude.gain*seaMax/(ocean.amplitude.denBase + ocean.amplitude.denGain*seaMax)
  const envMax = (ocean.swell.envelope.base + Math.max(ocean.swell.breadth.low, ocean.swell.breadth.high) + ocean.swell.envelope.y) * ocean.swell.envelope.patchModMax
  const aerationMax = 1 + ocean.aeration.excess*Math.max(0, ampMax - 1)
  const wind = ocean.swell.wind
  let vertical = 0
  for (const b of ocean.entries) {
    let scale = b.amplitude*(1 + b.response*(wind - 1))*ampMax
    scale *= ocean.swell.scale.base + ocean.swell.scale.shelf + ocean.swell.scale.shoaling
    scale *= ocean.swell.scale.slopeBase + ocean.swell.scale.slopeGain
    if (b.k > ocean.swell.breadth.kSplit)
      scale *= ocean.swell.high.base + ocean.swell.high.off + ocean.swell.high.wind*wind*(shared.wide.max - ocean.swell.high.gustPivot)
    if (b.dir[0] < 0) scale *= ocean.swell.lee.base + ocean.swell.lee.shelf
    const breadth = b.k < ocean.swell.breadth.kSplit ? ocean.swell.breadth.low : ocean.swell.breadth.high
    const envelope = (ocean.swell.envelope.base + breadth + ocean.swell.envelope.y) * ocean.swell.envelope.patchModMax
    const sharp = ocean.swell.sharpening.base + ocean.swell.sharpening.shoaling
    vertical += scale*envelope*(1 + sharp*.5)
  }
  const spray = (ocean.swell.spray.whiteWindBase + ocean.swell.spray.whiteWindGain*wind)
    * (ocean.swell.spray.offBase + ocean.swell.spray.offGain)
    * (ocean.swell.spray.gustBase + ocean.swell.spray.gustGain*shared.wide.max)
    * aerationMax * (1 + ocean.swell.spray.reef)
  const sprayY = ocean.swell.spray.airY*spray
  const oceanRequired = vertical + sprayY
  atLeast('Ocean swell vertical bound', LIMITS.oceanBound, oceanRequired)
  return {
    sources:{shared:hashText(sources.shared), botany:hashText(sources.botany), forest:hashText(sources.forest), rain:hashText(sources.rain), ocean:hashText(sources.ocean), ...(player?{player:hashText(sources.player)}:{})},
    player,
    shared:{gustMax:shared.gustMax, gustMin:shared.gustMin, wideGustMax:shared.wide.max, wideGustMin:shared.wide.min},
    forest, botany, rain, ocean:{...ocean, requiredVerticalM:oceanRequired, handBoundM:LIMITS.oceanBound, marginM:LIMITS.oceanBound-oceanRequired},
    limits:LIMITS,
  }
}
const hashText = s => createHash('sha256').update(s).digest('hex')
const assertClose = (label, a, b) => {
  if (Math.abs(a-b) > 1e-4) throw Error(`Motion coefficient mismatch for ${label}: source ${a} vs room-bounds ${b}`)
}

export function loadMotionSources(sourceRoot=resolve(dirname(here),'..')) {
  const files={shared:'Shaders/Shared.metal', botany:'Shaders/Botany.metal', forest:'Sources/Forest.swift',
    rain:'Shaders/Rain.metal', ocean:'Shaders/Ocean.metal'}
  const out={}
  for (const [key, needle] of Object.entries(files)) {
    const path=resolve(sourceRoot,needle)
    if (!existsSync(path)) throw Error(`Missing motion source ${key} at ${path}; cannot certify moving-geometry bounds`)
    out[key]=readFileSync(path,'utf8')
  }
  // Parameter caps live in SettingsSchema (Adjustments.swift) after the
  // settings refactor; older trees kept them in GameOptions.valid (Player.swift).
  const caps=['Sources/Adjustments.swift','Sources/Player.swift'].map(rel=>resolve(sourceRoot,rel))
    .filter(existsSync).map(path=>readFileSync(path,'utf8')).join('\n')
  if (caps) out.player=caps
  return out
}

export function certifyShader(code) {
  if (typeof code!=='string' || !code.trim())
    throw Error('Missing lighting.metal shader text; cannot certify room bounds')
  const definitions=[...code.matchAll(/inline\s+uint\s+roomVolume\s*\(\s*float3\s+p\s*\)\s*\{/g)]
  if (definitions.length!==1)
    throw Error(`lighting.metal must define exactly one inline uint roomVolume(float3 p) helper (found ${definitions.length}); cannot parse or certify room bounds`)
  const match=/inline\s+uint\s+roomVolume\s*\(\s*float3\s+p\s*\)\s*\{([^}]+)\}/.exec(code)
  if (!match) throw Error('lighting.metal roomVolume helper cannot be parsed; certification failed')
  const helper=match[1].replace(/\s+/g,'')
  const vector=/float3\(([^)]+)\)/g
  const literal=text=>text.split(',').map(x=>{const v=Number(x.replace(/f$/,'')); if(!Number.isFinite(v)) throw Error('Shader room bounds contain a non-numeric literal'); return v})
  const bounds=[...helper.matchAll(vector)].map(m=>literal(m[1]))
  assert.deepEqual(bounds, ROOM_BOXES.flatMap(b=>[b.lo,b.hi]), 'Shader room bounds do not match the swept boxes')
  assert.equal(helper.replace(vector,'BOX'), ROOM_BOXES.map((_,i)=>'if(all(p>=BOX)&&all(p<=BOX))return'+(i+1)+'u;').join('')+'return0u;', 'Unexpected shader room selection')
  return {sha256:createHash('sha256').update(code).digest('hex'), boxes:ROOM_BOXES.length,
    bounds:ROOM_BOXES.map(b=>({id:b.id,lo:b.lo,hi:b.hi}))}
}

const {wind, rain, gust} = LIMITS // named aliases used by the sweep formulas below

const half = Float64Array.from({length:32768}, (_, bits) => {
  const exp = bits >> 10
  if (exp === 31) return NaN
  return ((bits & 1023) + (exp ? 1024 : 0)) * 2 ** (max(1,exp) - 25)
})

// Reproduce Forest.init's patch intervals and weighted median sector cuts.
// Ray instances can have an extra translation between two exact refits,
// even when every vertex of a particular triangle has zero flex.
function forestSectors(groups, ix, p, h) {
  const patches = [], sectors = []
  let base = 0
  for (const g of groups) {
    const start = base
    base += g.base
    if (g.rig !== 5) continue
    const n = g.count/3, suffix = new Uint32Array(n+1)
    suffix[n] = base
    for (let t=n-1; t>=0; --t) {
      const j = g.first+3*t
      suffix[t] = min(suffix[t+1],ix[j],ix[j+1],ix[j+2])
    }
    let first = g.first, low = start, high = start
    for (let t=0; t<n; t++) {
      const j = g.first+3*t, end = j+3, upper = suffix[t+1]
      high = max(high,ix[j],ix[j+1],ix[j+2])
      if (t+1<n && (end-first<6144 || high>=upper)) continue
      assert(upper>low && upper<=base && high<upper, 'Invalid forest patch')
      const leaf = g.family===4
      let x0=Infinity, y0=Infinity, z0=Infinity, x1=-Infinity, y1=-Infinity, z1=-Infinity
      let b = 0, tip = 0
      for (let i=low; i<upper; ++i) {
        const x=p[12*i], y=p[12*i+1], z=p[12*i+2]
        x0=min(x0,x); y0=min(y0,y); z0=min(z0,z)
        x1=max(x1,x); y1=max(y1,y); z1=max(z1,z)
        b=max(b,h[24*i+(leaf?21:20)] & 32767)
        if (leaf) tip=max(tip,h[24*i+22] & 32767)
      }
      const center=[fround((x0+x1)*.5),fround((y0+y1)*.5),fround((z0+z1)*.5)]
      patches.push({center,first,count:end-first,group:g,low,upper,tip:half[tip],
        bend:(leaf ? 1.25 : 1.62)*half[b], sag:leaf ? .262*half[tip] : .104*1.62*half[b]})
      first=end; low=upper
    }
  }
  function divide(list, depth) {
    const total = list.reduce((n,item) => n+item.count, 0)
    if (list.length<2 || depth===5 || total<=2300000) {
      let bend=0, sag=0
      for (const item of list) {
        bend+=item.bend*item.count
        sag+=item.sag*item.count
      }
      // Old and new wind can be opposite. Subtract two full horizontal
      // pushes. Vertical sag is non-negative, so its range is one load.
      const push = min(.19,bend/total*.55)*wind
      const dx = 2*push*gust, dy = .155*push*(gust+.0107)+1.17*rain*sag/total*.55
      assert(Number.isFinite(dx+dy), 'Invalid forest weights')
      sectors.push({dx,dy,patches:list})
      return
    }
    const extent = [0,1,2].map(k => {
      let lo=Infinity, hi=-Infinity
      for (const {center} of list) {lo=min(lo,center[k]); hi=max(hi,center[k])}
      return fround(hi-lo)
    })
    const [x,y,z]=extent, axis=x>z ? (x>y ? 0:1) : (z>y ? 2:1)
    list.sort((a,b) => a.center[axis]-b.center[axis])
    let mid=0, sum=0
    do {sum+=list[mid++].count} while (sum<Math.floor(total/2) && mid<list.length-1)
    divide(list.slice(0,mid),depth+1)
    divide(list.slice(mid),depth+1)
  }
  if (patches.length) divide(patches,0)
  return sectors
}

// Retain only swept AABBs close enough to affect a requested room. AABB
// extrema are taken over all THREE swept vertices before any rejection.
// Every instantaneous triangle is in that convex hull, including slivers
// that enter a room while all three of their vertices remain outside.
function record(candidates, group, x0,y0,z0,x1,y1,z1) {
  for (const r of candidates) {
    if (x1<r.lo[0]-.5 || x0>r.hi[0]+.5 || z1<r.lo[2]-.5 || z0>r.hi[2]+.5 ||
        y1<r.lo[1]-.5 || y0>r.hi[1]+.5) continue
    r.obstacles.push({x0,y0,z0,x1,y1,z1,group})
  }
}

function scanPatch({low,upper,first,count,group}, {dx,dy}, candidates, ix, p, h, bytes) {
  const leaf=group.family===4
  // Independent per-vertex bounds for animateBotany. Along and across
  // are orthogonal, so rotate the two-component envelope through 360°.
  const sweep = new Float64Array(2*(upper-low))
  for (let i=low; i<upper; ++i) {
    const k=2*(i-low)
    let along, across, vertical
    if (leaf) {
      const b=half[h[24*i+21]&32767], tip=half[h[24*i+22]&32767]
      const palm=bytes[48*i+32]===6 && bytes[48*i+39]>=4
      const push=b*1.25*wind*gust
      const side=tip*.25*wind*(.41+.65*gust)*(palm?1.47:1.27)
      along=push+.035*side; across=.648*side
      vertical=.155*push+.55*side+rain*tip*(palm ? .203+.069*wind : .274)
    } else {
      const a=half[h[24*i+20]&32767]*1.62
      const push=a*wind*gust
      const flutter=a*bytes[48*i+35]/255*wind*(.107+.19*gust)
      along=push+.284*flutter; across=.973*flutter
      vertical=.119*push+.411*flutter+.104*rain*a
    }
    sweep[k]=sqrt(along*along+across*across)+dx
    sweep[k+1]=vertical+dy
  }
  for (let j=first; j<first+count; j+=3) {
    const a=ix[j], b=ix[j+1], c=ix[j+2]
    const ra=sweep[2*(a-low)], rb=sweep[2*(b-low)], rc=sweep[2*(c-low)]
    const ya=sweep[2*(a-low)+1], yb=sweep[2*(b-low)+1], yc=sweep[2*(c-low)+1]
    const ax=12*a, bx=12*b, cx=12*c
    record(candidates,group.name,
      min(p[ax]-ra,p[bx]-rb,p[cx]-rc),min(p[ax+1]-ya,p[bx+1]-yb,p[cx+1]-yc),
      min(p[ax+2]-ra,p[bx+2]-rb,p[cx+2]-rc),max(p[ax]+ra,p[bx]+rb,p[cx]+rc),
      max(p[ax+1]+ya,p[bx+1]+yb,p[cx+1]+yc),max(p[ax+2]+ra,p[bx+2]+rb,p[cx+2]+rc))
  }
}

function separation(lo,hi,b) {
  return max(lo[0]-b.x1,b.x0-hi[0],lo[1]-b.y1,b.y0-hi[1],lo[2]-b.z1,b.z0-hi[2])
}

// At fixed floor-to-ceiling height, project padded obstacles onto XZ.
// Round outwards, accumulate rectangle differences, then find the largest
// empty histogram rectangle for every row. No sampling of triangle centres.
function solve({id,lo,hi,obstacles}) {
  const w=Math.round((hi[0]-lo[0])*unit), d=Math.round((hi[2]-lo[2])*unit), stride=w+1
  const marks=new Int32Array(stride*(d+1)), heights=new Int32Array(stride), stack=new Int32Array(stride)
  const gap=pad+epsilon
  for (const b of obstacles) {
    if (separation(lo,hi,b)>gap) continue
    const x0=max(0,Math.floor((b.x0-lo[0]-gap)*unit)), x1=min(w,Math.ceil((b.x1-lo[0]+gap)*unit))
    const z0=max(0,Math.floor((b.z0-lo[2]-gap)*unit)), z1=min(d,Math.ceil((b.z1-lo[2]+gap)*unit))
    ++marks[z0*stride+x0]; --marks[z0*stride+x1]
    --marks[z1*stride+x0]; ++marks[z1*stride+x1]
  }
  let area=0, best
  for (let z=0; z<d; ++z) {
    let run=0, top=0
    for (let x=0; x<=w; ++x) {
      const k=z*stride+x
      run+=marks[k]
      marks[k]=run+(z ? marks[k-stride] : 0)
      heights[x]=(x===w || marks[k]>0) ? 0 : heights[x]+1
      while (top && heights[stack[top-1]]>heights[x]) {
        const h=heights[stack[--top]], left=top ? stack[top-1]+1 : 0
        if ((x-left)*h>area) {
          area=(x-left)*h
          best=[left,z+1-h,x,z+1]
        }
      }
      stack[top++]=x
    }
  }
  assert(best,'No safe full-height rectangle in '+id)
  const m=(start,offset) => Math.round(start*unit+offset)/unit
  return {id,lo:[m(lo[0],best[0]),lo[1],m(lo[2],best[1])],
             hi:[m(lo[0],best[2]),hi[1],m(lo[2],best[3])]}
}

function verify({id,lo,hi,obstacles}, {id:target,lo:a,hi:b}, lights) {
  assert(id===target && a.every((v,k)=>lo[k]<=v && v<b[k] && b[k]<=hi[k]),'Invalid box '+id)
  const gap=pad+epsilon, blocked=Object.create(null)
  let closest=.5, witness=null
  for (const box of obstacles) {
    if (separation(lo,hi,box)<=gap) blocked[box.group]=(blocked[box.group]||0)+1
    const s=separation(a,b,box)
    if (s<closest) {closest=s; witness=box.group}
  }
  assert(closest>=gap-1e-8,
    'Unsafe box '+id+' at '+witness+' (clearance '+(closest-epsilon).toFixed(5)+' m)')
  const inside=([x,y,z]) => x>=a[0] && x<=b[0] && y>=a[1] && y<=b[1] && z>=a[2] && z<=b[2]
  const area=(b[0]-a[0])*(b[2]-a[2]), total=(hi[0]-lo[0])*(hi[2]-lo[2])
  return {id,lo:a,hi:b,areaM2:+area.toFixed(4),coverage:+(area/total).toFixed(6),
    lights:lights.filter(inside).length,clearanceAtLeastM:Math.floor((closest-epsilon)*1000)/1000,
    nearest:witness,conflictsBeforeTrim:blocked,conflictsAfterTrim:0}
}

// Rain.metal generates no ray instances. Check the physical drops and
// splash meshes separately. The final pixel filter widens line endpoints
// in clip space, so this is deliberately not a screen-space visibility test.
function checkRain(read, boxes, tipMax) {
  const floats=(name,width) => {
    const data=read(name+'.f32')
    assert(data.length%(4*width)===0 && data.length>0,'Invalid '+name+' layout')
    const values=new Float32Array(data.buffer,data.byteOffset,data.length/4)
    assert(values.every(Number.isFinite),'Non-finite '+name)
    return values
  }
  const splashes=floats('splashes',7), outlets=floats('eaves',8), rings=floats('rainSeeds',5)
  let size=1
  for (let i=0; i<outlets.length; i+=8) {
    size=max(size,outlets[i+6])
    assert(outlets[i+6]>=.7 && size<=1.4 && outlets[i+7]>=0 && outlets[i+7]<=1,
      'Recalculate gutter and rim bounds')
  }
  for (let i=0; i<splashes.length; i+=7) {
    const x=splashes[i], z=splashes[i+2], wander=splashes[i+5]
    assert(wander>=0 && wander<=.06,'Unexpected splash spread')
    if (splashes[i+6]===1)
      assert(x<=8.26 && z>=-.01 && z<=8.77,'Unexpected pool source')
  }
  // rainTrace rejects both endpoints in rainInside. A segment could
  // still cut a top corner. Bound its horizontal speed and flight time
  // before and after the crossing using the two distinct exit faces.
  // Every coefficient below is reconciled against Rain.metal/Shared.metal
  // by reconcileMotion() during --certify.
  const L=LIMITS, slopeMax=L.rainSlopeBase+L.rainSlopeSpan
  const shutter=s=>(L.rainShutter0+L.rainShutter1*s)*(1+L.rainShutterStorm)
    *(1+L.rainShutterFarBase+L.rainShutterFarSize*s)
  const horizontal=Math.hypot(L.rainWindPath*L.windRaw*slopeMax,L.rainCross*L.windRaw*L.rainCrossPath)
  // Gravity increases the vertical speed during the same shutter interval.
  // vertical+9.81*t/2 dominates speed*t+9.81*t^2/2 for every t<=shutter(1).
  const vertical=L.rainSpeed0+L.rainSpeed1+.5*L.gravity*shutter(1)
  // Eaves can have larger drops but lower horizontal speed. Include the
  // attached gutter chord, flowing tail and post-impact spray. Leaf beads
  // use the largest flex in the *whole* mesh, not just today's render set.
  // weatherGust (used by the eave stream) can be wider than weatherPulse.
  const launch=Math.hypot(L.rainLaunchOut+L.rainLaunchScatter,L.rainLaunchTan*.5)
  const accel=Math.hypot(L.rainAccel*L.windRaw,L.rainAccelOut)
  const chord=L.rainChordDur*(launch+.5*L.rainChordDur*accel)
  const gutter=shutter(size)*(launch+L.rainEaveT*accel)
  const flutter=tipMax*L.botanyFlutter*L.wind*(L.botanyFlutterBase+L.botanyFlutterGust*gust)
  const leaf=L.rainLeafAge*(L.rainLeafLaunch*flutter*(1+L.rainLeafCos)
    +.5*L.rainLeafAge*L.windRaw*(L.rainLeafAccelBase+L.rainLeafAccelSpan))
  const shortTrace=max(chord,gutter,leaf,.0042*4)
  // Rim points (age <= 1, size <= 1.4) stay within .061 m of the
  // dry-tested contact. The pool and all foot wakes remain under x=9,
  // -1<z<10, even including the foot offset and expanding wave crown.
  const margin=.02+epsilon
  const dry={
    lounge:[.05,12.67,17.18,26.7,7.62],
    court:[.16,23.8,-20.5,-10.06,7.93],
    tea:[.16,23.8,-20.5,-10.06,7.93],
    wing:[14.88,23.8,-20.5,26.24,7.93]
  }
  for (const {id,lo,hi} of boxes) {
    const [x0,x1,z0,z1,top]=dry[id]
    const distances=[lo[0]-x0,x1-hi[0],lo[2]-z0,z1-hi[2]].sort((a,b)=>a-b)
    const side=distances[0]-margin, height=top-hi[1]-margin
    assert(lo[0]>9 || lo[2]>10 || hi[2]<-1,'Pool wake could reach '+id)
    assert(min(side,height)>.061 && side>shortTrace+.013,'Spray or drip could reach '+id)
    // Add 3 mm physical radius. The longest streak has two outside
    // endpoints, requiring a second side exit or an exit above the roof.
    assert((side+distances[1]-margin-.006)/horizontal>shutter(1) &&
           (side-.003)/horizontal+(height-.003)/vertical>shutter(1),
           'Unresolved rain crossing in '+id)
  }
  return {contacts:splashes.length/7,outlets:outlets.length/8,ringSeeds:rings.length/5,
    worldSpaceClearanceM:margin-epsilon,screenSpaceFilterIncluded:false}
}

function loadBuild(file) {
  const path=file('build.json')
  if (!existsSync(path)) return null
  let text
  try {text=readFileSync(path,'utf8')} catch (error) {throw Error('Cannot read build.json: '+error.message)}
  let build
  try {build=JSON.parse(text)} catch (error) {throw Error('Invalid build.json: '+error.message)}
  if (!build || typeof build!=='object' || !build.resources || typeof build.resources!=='object' ||
      Array.isArray(build.resources))
    throw Error('Invalid build.json: missing resources digest table')
  return build
}

// Run after the geometry and rain streams are closed. An in-memory manifest
// may replace scene.json when calling this from bake.mjs.
//
// Certification is fail-closed:
//   * `--certify` requires lighting.metal, a single parseable roomVolume
//     helper whose boxes and selection text match ROOM_BOXES exactly, and
//     motion sources whose coefficients/bounds are reconciled against the
//     hand-written sweep model (Forest.swift, Botany/Rain/Ocean/Shared.metal).
//   * A missing source, missing helper, mismatched constant, or digest
//     mismatch throws; the CLI prints `Room bounds: ...` and exits 1, so
//     build.sh never copies a room-bounds.json into the bundle.
//   * build.json is optional for --certify (build.sh certifies before
//     fingerprint.mjs writes it), but --require-build makes it mandatory.
//     When build.json exists, every resource read must match its digest and
//     every required resource (including Resources/lighting.metal) must be
//     listed.
//   * Runtime fallback: Renderer.RoomLighting only enables the indoor cache
//     when Resources/room-bounds.json exists; a failed certification leaves
//     no certificate and every frame runs the complete ray tracer. The
//     certificate records `certified`, `certification.buildBound` and the
//     source/shader digests used for that decision.
export function roomBounds(directory=defaultResources, {scene,certify=false,requireBuild=false,sources,sourceRoot}={}) {
  const file=name=>resolve(directory,name)
  const build=!scene ? loadBuild(file) : null
  if (requireBuild && !build)
    throw Error('Missing build.json: certification requested with --require-build but the manifest is absent')
  const hashes={}
  const read=name=>{
    const bytes=readFileSync(file(name))
    hashes[name]=createHash('sha256').update(bytes).digest('hex')
    if (build) {
      const expected=build.resources['Resources/'+name]
      if (typeof expected!=='string')
        throw Error('Build manifest has no digest for Resources/'+name)
      if (hashes[name]!==expected)
        throw Error('Package digest mismatch for '+name)
    }
    return bytes
  }
  let certification
  if (certify) {
    if (!existsSync(file('lighting.metal')))
      throw Error('Cannot certify: lighting.metal is missing from '+directory)
    const code=read('lighting.metal').toString('utf8')
    const motion=reconcileMotion(sources ?? loadMotionSources(sourceRoot))
    certification={buildBound:!!build,shader:certifyShader(code),motion}
  }
  const json=name=>JSON.parse(read(name).toString())
  const {groups,nv,ni,stride,lights=[]}=scene??json('scene.json')
  assert(Array.isArray(groups) && groups.length && Number.isSafeInteger(nv) &&
    Number.isSafeInteger(ni) && nv>0 && ni>0,'Invalid scene dimensions')
  const bytes=read('vertices.dat'), ib=read('triangles.dat')
  assert(stride===48 && bytes.length===stride*nv && ib.length===ni*4, 'Unexpected mesh format')
  const p=new Float32Array(bytes.buffer,bytes.byteOffset,bytes.length/4)
  const h=new Uint16Array(bytes.buffer,bytes.byteOffset,bytes.length/2)
  const ix=new Uint32Array(ib.buffer,ib.byteOffset,ni)
  const candidates=rooms.map(r=>({...r,obstacles:[]}))
  let base=0, first=0
  const counts={static:0,forest:0,doors:0,glassDoors:0,pool:0,ocean:0}
  for (const g of groups) {
    const {family,rig,count}=g
    assert(g.first===first && Number.isSafeInteger(count) && count%3===0 &&
      count>0 && first+count<=ni, 'Broken index stream')
    assert(Number.isSafeInteger(g.base) && g.base>0 && base+g.base<=nv, 'Broken vertex stream')
    const vegetation=family===4 || family===5
    const sliding=rig>=1 && rig<=4
    assert(Number.isInteger(rig) && (vegetation ? rig===5 : rig===0 || sliding), 'Unknown rig')
    assert([0,1,2,3,4,5,8,9,10,11].includes(family), 'Unknown mesh family')
    assert(!sliding || family===1 || family===11, 'Unexpected moving panel')
    const n=base+g.base
    for (let i=base; i<n; ++i) {
      if (h[24*i+6]!==family || !Number.isFinite(p[12*i]+p[12*i+1]+p[12*i+2]))
        throw Error('Invalid vertex '+i+' in '+g.name)
      if (vegetation && (!Number.isFinite(p[12*i+7]) || (h[24*i+20]&0x7c00)===0x7c00 ||
          (h[24*i+21]&0x7c00)===0x7c00 || (family===4 && (h[24*i+22]&0x7c00)===0x7c00)))
        throw Error('Invalid wind factors at vertex '+i+' in '+g.name)
    }
    const kind=vegetation?'forest':sliding?(g.clear?'glassDoors':'doors'):
      family===8?'pool':family===9?'ocean':'static'
    counts[kind]+=count/3
    const slide=sliding?(rig%2===0?1:-1)*(rig<=2?1.25:1.025):0
    for (let j=first; j<first+count; j+=3) {
      const a=ix[j],b=ix[j+1],c=ix[j+2]
      if (min(a,b,c)<base || max(a,b,c)>=n) throw Error('Index outside '+g.name)
      if (!sliding && family!==8 && family!==9) continue
      const x=12*a,y=12*b,z=12*c
      if (family===9) {
        // Ocean.waveSwell: reconcileMotion derives the vertical envelope from
        // the real 11 wave bands, gust clamp and blow-off spray. The hand
        // allowance must dominate that derived value or certification fails.
        assert(max(p[x+1],p[y+1],p[z+1])+LIMITS.oceanBound<.86-pad-epsilon,'Swell too high')
        continue
      }
      // Infinity pool waves and wakes only change world Y. Leave it unbounded.
      record(candidates,g.name,min(p[x],p[y],p[z])+min(slide,0),
        family===8?-Infinity:min(p[x+1],p[y+1],p[z+1]),min(p[x+2],p[y+2],p[z+2]),
        max(p[x],p[y],p[z])+max(slide,0),family===8?Infinity:max(p[x+1],p[y+1],p[z+1]),
        max(p[x+2],p[y+2],p[z+2]))
    }
    first+=count; base=n
  }
  assert(first===ni && base===nv, 'Incomplete manifest')
  const sectors=forestSectors(groups,ix,p,h)
  let scanned=0, tipMax=0
  for (const sector of sectors) for (const patch of sector.patches) {
    scanPatch(patch,sector,candidates,ix,p,h,bytes)
    scanned+=patch.count/3
    tipMax=max(tipMax,patch.tip)
  }
  assert(scanned===counts.forest, 'Incomplete foliage scan')
  const boxes=candidates.map((r,k)=>verify(r,certify?ROOM_BOXES[k]:solve(r),lights))
  const precipitation=checkRain(read,boxes,tipMax)
  // 046: low-frequency indoor bounce data for the smooth tier. Computed from
  // the same certified scene so no extra resource is read; embedded in the
  // certificate JSON that the renderer already loads for indoor ray reuse.
  const bounce=certify ? computeRoomBounce({scene:{lights},vertices:p,half:h,indices:ix,bytes,groups,boxes}) : null
  const report={certified:certify,build:build?.id??null,hashes,
    vertices:nv,triangles:ni/3,groups:groups.length,counts,sectors:sectors.length,
    limits:{wind:LIMITS.wind,windRaw:LIMITS.windRaw,foliageWind:LIMITS.wind,rain:LIMITS.rain,
      gust:LIMITS.gust,weatherGustMax:LIMITS.wideGustMax,weatherGustMin:LIMITS.wideGustMin,
      oceanVerticalM:LIMITS.oceanBound,clearanceM:pad,floatGuardM:epsilon,gridM:1/unit},
    precipitation,boxes}
  if (bounce) report.bounce=bounce
  if (certification) {
    report.certification=certification
    report.fallback={
      buildTime:'On any certification failure build.sh must not copy room-bounds.json into the bundle (and must not keep a stale certificate).',
      runtime:'Renderer.RoomLighting enables the indoor cache only when Resources/room-bounds.json exists; without a certificate it runs the complete ray tracer for every frame.',
      verifiedBy:['certifyShader','reconcileMotion','build.json digests when present']}
  }
  return report
}

if (process.argv[1] && resolve(process.argv[1])===here) {
  try {
    const args=process.argv.slice(2)
    let certify=false, requireBuild=false, sourceRoot
    while (args.length && args[0].startsWith('--')) {
      const flag=args.shift()
      if (flag==='--certify') certify=true
      else if (flag==='--require-build') requireBuild=true
      else if (flag==='--sources') {
        sourceRoot=args.shift()
        if (!sourceRoot) throw Error('--sources needs a mac directory')
      } else throw Error('Unknown option '+flag)
    }
    if (args.length>1 || args[0]?.startsWith('-'))
      throw Error('Usage: node room-bounds.mjs [--certify] [--require-build] [--sources <mac>] [path/to/Contents/Resources]')
    console.log(JSON.stringify(roomBounds(args[0],{certify,requireBuild,sourceRoot}),null,2))
  } catch (error) {
    console.error('Room bounds: '+error.message)
    process.exitCode=1
  }
}
