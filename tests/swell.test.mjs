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

test('the native cloud volume has one repeatable byte per voxel',()=>{
  const {data,width,height,depth}=humidityField().image
  assert.deepEqual([width,height,depth],[96,96,96])
  assert.equal(data.length,width*height*depth)
  assert.ok(data instanceof Uint8Array)
  assert.deepEqual(data,humidityField().image.data)
  assert.ok(new Set(data).size>128)
})
