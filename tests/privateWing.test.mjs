import test from 'node:test'
import assert from 'node:assert/strict'
import {Joinery} from '../mac/Scene/interiorModel.js'
import {furnishPrivate} from '../mac/Scene/privateWing.js'
import {footprints,pier,spine,halls,suites} from '../mac/Scene/plan.js'

for(const i of [3,4,5]){
  test(suites[i+3].name+' stays inside the room and clear of the walking camera',()=>{
    const m=new Joinery({occlusion:false}),lights=[]
    furnishPrivate(i,m,lights)
    const geo=m.build(),position=geo.attributes.position
    const halfZ=(halls[i%4+1]-halls[i%4])*.5-.083
    const occupied=new Set(),mats=new Set()
    assert.ok(geo.index.count>90000)
    assert.ok(lights.length<=10&&lights.length>=4)
    assert.ok(lights.every(([x,y,z,v])=>x>pier&&x<spine&&Math.abs(z)<halfZ&&y>0&&y<2.96&&v>0))
    for(const attr of Object.values(geo.attributes))assert.ok(attr.array.every(Number.isFinite))
    let maxOvershoot=0
    for(let j=0;j<position.count;j++){
      const x=position.getX(j),y=position.getY(j),z=position.getZ(j)
      mats.add(geo.attributes.detail.getX(j))
      assert.ok(x>=pier&&x<spine-.085&&Math.abs(z)<halfZ&&y>=-1e-6&&y<2.956)
      if(y<.09||y>2.)continue // mat and pendant light
      if(x<pier+.151)continue // curtains inside the mullion clearance
      const d=Math.min(...footprints[i].map(([a,b,c,d],index)=>{
        const distance=Math.hypot(Math.max(0,a-x,x-b),Math.max(0,c-z,z-d))
        if(distance<.001)occupied.add(index)
        return distance
      }))
      maxOvershoot=Math.max(maxOvershoot,d)
      assert.ok(x<20.72||Math.abs(z)>.932)
    }
    // .20 m body radius minus the camera near plane.
    assert.ok(maxOvershoot<.145,'footprint overshoot '+maxOvershoot)
    assert.equal(occupied.size,footprints[i].length)
    assert.ok(mats.has([17,19,18][i-3]))
    assert.ok(mats.size>6)
    geo.dispose()
  })
}
