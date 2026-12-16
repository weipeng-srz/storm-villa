import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {Scene} from 'three'
import {monstera} from '../mac/Models/Monstera.js'
import {margin} from '../mac/Models/Margin.js'
import {leafDimensions} from '../mac/Models/Lamina.js'
import {leaf} from '../mac/Scene/floraMesh.js'

const source=path=>readFileSync(new URL('../mac/'+path,import.meta.url),'utf8')
const lampArgs={lamps:{value:[]}}

function scanRuns(index){
  const runs=[]
  let lo=0,high=-1
  for(let i=0;i<index.length;i+=3){
    const a=index[i],b=index[i+1],c=index[i+2]
    if(a>high&&b>high&&c>high&&i>0){runs.push([lo,high+1]);lo=high+1}
    high=Math.max(high,a,b,c)
  }
  if(high>=lo)runs.push([lo,high+1])
  return runs
}

test('R52 Aroid blades carry exact metric dimensions',()=>{
  const scene=new Scene()
  const meshes=monstera(scene,lampArgs)
  let leaves=0,marked=0
  for(const mesh of meshes){
    const a=mesh.geometry.attributes
    const width=a.leafwidth,length=a.leaflength
    assert.ok(width&&length,`${mesh.name}: missing leaf dimension attributes`)
    for(let i=0;i<a.position.count;i++){
      const kind=a.skin.array[i*4]
      if(kind!==leaf.banana&&kind!==leaf.glossy&&kind!==leaf.lance)continue
      leaves++
      const w=width.getX(i),l=length.getX(i)
      if(w>0&&l>0)marked++
      assert.ok(Number.isFinite(w)&&Number.isFinite(l))
    }
  }
  assert.ok(leaves>200_000,`only ${leaves} Aroid leaf vertices`)
  assert.equal(marked,leaves,'every Aroid leaf vertex needs a metric span')
  assert.ok(meshes.every(m=>m.geometry.attributes.leafwidth.array.some(w=>w>0)))
})

test('R52 torn Margin blades share one metric span across tear segments',()=>{
  const mesh=margin(new Scene(),lampArgs)[0]
  const a=mesh.geometry.attributes
  const dims=leafDimensions(mesh.geometry)
  const uv=a.uv.array
  const runs=scanRuns(mesh.geometry.index.array)
  const groups=[]
  let current=[]
  for(const [lo,end] of runs){
    if(a.skin.array[lo*4]!==leaf.banana||a.incident.array[lo*4+3]!==1)continue
    let v0=1
    for(let i=lo;i<end;i++)v0=Math.min(v0,uv[2*i+1]/65535)
    if(v0===0&&current.length){groups.push(current);current=[]}
    current.push({width:dims.widths[lo],length:dims.lengths[lo]})
  }
  if(current.length)groups.push(current)
  assert.equal(groups.length,7,'expected the seven bird-of-paradise paddles')
  for(const [i,group] of groups.entries()){
    assert.ok(group.every(part=>part.width===group[0].width),
      `paddle ${i} width jumps: ${group.map(part=>part.width).join(',')}`)
    assert.ok(group.every(part=>part.length===group[0].length),
      `paddle ${i} length jumps: ${group.map(part=>part.length).join(',')}`)
    assert.ok(group[0].width>0&&group[0].length>0)
  }
})

test('R52 leaf shading and wind fixes stay wired',()=>{
  const botany=source('Shaders/Botany.metal')
  const light=source('Shaders/Light.metal')
  const film=source('Shaders/Film.metal')
  const flora=source('Scene/floraMesh.js')
  const forest=source('Scene/forest.js')
  const wind=source('Tools/wind-check.swift')

  assert.match(botany,/inline float floraWetness[\s\S]*?return saturate\(f\.weather\.z\);/)
  assert.match(botany,/inline float floraFace\(/)
  assert.match(botany,/floraSheen \* sheen \* \(1\.f - rim\)/)
  assert.match(botany,/i\.fx\.y \* 384\.f - 192\.f/)
  assert.match(light,/floraFace\(safeUnit\(rawN\),n\)/)
  assert.match(light,/normalize\(breakDirection\)/)
  assert.match(light,/secondaryTransmission\(a,dye,a\.family,leafBack/)
  assert.match(film,/float peakOut=/)
  assert.match(flora,/g\.setAttribute\('leafwidth'/)
  assert.match(forest,/\/384\+\.5/)
  assert.match(wind,/fx\.y\*384\.f-192\.f/)
})
