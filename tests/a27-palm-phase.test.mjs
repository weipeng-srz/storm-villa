import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {Scene} from 'three'
import {leaf} from '../mac/Scene/floraMesh.js'
import {garden} from '../mac/Scene/garden.js'
import {forest} from '../mac/Scene/forest.js'
import {palms} from '../mac/Models/Palms.js'

// A27 family-4 wind phase guard. Bed.root encodes the travelling gust phase
// in 16 bits; the far forest sits 53.1 m along the wind axis, so the original
// /96 span (+/-48 m) pinned 8,855 palm pinna vertices at 65,535. Family 5
// already used /188 (+/-94 m); the exporter, the PalmBed lag, both shaders
// that decode fx.x and wind-check's CPU mirror must use the same span.
const read=path=>readFileSync(new URL('../mac/'+path,import.meta.url),'utf8')

test('family 4 wind phase uses one 188-unit span everywhere it is decoded',()=>{
  const sources=[
    ['Scene/floraMesh.js Bed.root',/this\.phase=ushort\(\.5\+\(x\*\.74-z\*\.395\)\/(\d+)\)/],
    ['Models/Palms.js lagOf',/seconds\*1\.13\/(\d+)\*65535/],
    ['Shaders/Botany.metal phase',/\(i\.fx\.x - \.5f\) \* (\d+)\.f \+ turn/],
    ['Shaders/Rain.metal drip phase',/\(float\(blade\.fx\.x\)-\.5f\)\*(\d+)\.f\+turn/],
    ['Tools/wind-check.swift phase',/\(fx\.x-\.5f\)\*(\d+)\.f\+turn/],
  ]
  for(const [name,pattern] of sources){
    const hit=read(name.split(' ')[0]).match(pattern)
    assert.ok(hit,`${name}: phase scale not found; update this guard with its new spelling`)
    assert.equal(Number(hit[1]),188,`${name} decodes a different phase span`)
  }
})

test('far forest palm and bed phases stay inside the 16-bit root field',()=>{
  const scene=new Scene(),U={lamps:{value:[]}}
  garden(scene,U);forest(scene,U);palms(scene,U)
  let family4=0,pinna=0
  scene.traverse(mesh=>{
    const a=mesh.geometry?.attributes
    if(!a?.flex||!a.skin||!a.incident)return
    for(let i=0;i<a.position.count;i++){
      const phase=a.flex.array[i*4]
      if(phase===0||phase===65535)assert.fail(`${mesh.name} vertex ${i} pins the family 4 root phase at ${phase}`)
      family4++
      if(a.skin.array[i*4]===leaf.pinna&&a.incident.array[i*4+3]>=4)pinna++
    }
  })
  assert.ok(family4>0&&pinna>1000,`export rebuilt ${family4} family 4 vertices and ${pinna} palm pinna vertices`)
})
