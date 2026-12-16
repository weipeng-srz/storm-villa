import test from 'node:test'
import assert from 'node:assert/strict'
import { shelfGeometry } from '../mac/Models/Shelf.js'
import { microField } from '../mac/Scene/swell.js'
import { humidityField } from '../mac/Scene/clouds.js'

test('the native shelf reaches the horizon and has closer rings near the breakers',()=>{
  const field=shelfGeometry()
  const p=field.getAttribute('position')
  const {widthSegments:cols,heightSegments:rows}=field.parameters
  assert.equal(field.index.count,cols*rows*6)
  // Every vertex of every column stays on the sea plane; the old test only
  // sampled the centre column, so a broken outer column went unnoticed.
  for(let i=0;i<p.count;i++)if(p.getY(i)!==-26)assert.fail(`shelf vertex ${i} is at y=${p.getY(i)}`)
  let last=Infinity,spacing=Infinity
  for(let j=0;j<=rows;j++){
    const i=j*(cols+1)+Math.floor(cols/2)
    assert.equal(p.getY(i),-26)
    const r=Math.hypot(p.getX(i)-1,p.getZ(i)-7)
    if(j) {
      assert.ok(last>r && last-r<spacing)
      spacing=last-r
    }else assert.ok(r>940)
    last=r
  }
  assert.ok(last<24)
  assert.ok(field.boundingBox.min.x< -940)
})

test('all four wind and foam channels are nonconstant and repeatable',()=>{
  const a=microField(144),b=microField(144)
  assert.equal(a.image.data.length,144*144*4)
  assert.deepEqual(a.image.data,b.image.data)
  for(let k=0;k<4;k++){
    const values=a.image.data.filter((_,i)=>i%4===k)
    assert.ok(Math.max(...values)-Math.min(...values)>161)
  }
})

test('the wind spectrum keeps its multi-scale spread and channel roles',()=>{
  const n=144,data=microField(n).image.data
  const stats=[0,1,2,3].map(k=>{
    let mean=0
    for(let i=k;i<data.length;i+=4)mean+=data[i]
    mean/=n*n
    let variance=0
    for(let i=k;i<data.length;i+=4)variance+=(data[i]-mean)**2
    // Mean horizontal step: a spectrum compressed onto its longest waves
    // loses short-wave detail even while min/max stay 0..255.
    let gradient=0
    for(let y=0;y<n;y++)for(let x=0;x<n;x++){
      const i=(y*n+x)*4+k,j=(y*n+(x+1)%n)*4+k
      gradient+=Math.abs(data[i]-data[j])
    }
    return {mean,std:Math.sqrt(variance/(n*n)),gradient:gradient/(n*n)}
  })
  // RG are a matched pair of signed slopes centred on the 128 midpoint; BA
  // are one-sided foam masks and therefore stay well below it.
  for(const k of [0,1])assert.ok(Math.abs(stats[k].mean-128)<4,`channel ${k} mean ${stats[k].mean}`)
  assert.ok(stats[2].mean<110&&stats[3].mean<110,'foam channels should stay one-sided')
  // Golden bands calibrated on the 144^2 field: wave amplitudes 70..160
  // keep R std in 36.3..39.8 and G std in 40.4..46.9. The 103->55
  // regression gives 42.2 / 48.7 and drops the mean G-channel step from
  // 31.7 to 25.2, so the bands admit artistic tuning and reject the
  // compressed spectrum.
  assert.ok(stats[0].std>34.5&&stats[0].std<41,`R channel std ${stats[0].std.toFixed(1)}`)
  assert.ok(stats[1].std>39.5&&stats[1].std<47,`G channel std ${stats[1].std.toFixed(1)}`)
  assert.ok(stats[1].gradient>28.5&&stats[1].gradient<35,`G channel step ${stats[1].gradient.toFixed(1)}`)
})

test('the native cloud volume has one repeatable byte per voxel',()=>{
  const {data,width,height,depth}=humidityField().image
  assert.deepEqual([width,height,depth],[96,96,96])
  assert.equal(data.length,width*height*depth)
  assert.ok(data instanceof Uint8Array)
  assert.deepEqual(data,humidityField().image.data)
  assert.ok(new Set(data).size>128)
})
