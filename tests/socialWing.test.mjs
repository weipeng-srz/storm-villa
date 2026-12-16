import test from 'node:test'
import assert from 'node:assert/strict'
import { Joinery,kind } from '../mac/Scene/interiorModel.js'
import { furnishSocial } from '../mac/Scene/socialWing.js'
import { footprints, suites, halls, pier, spine, centerOf, fitsHouse } from '../mac/Scene/plan.js'

for(let i=0;i<3;i++){
  const room=suites[3+i]
  test(room.name+' has finite indexed solid furniture, local lighting and a clear entrance',()=>{
    const m=new Joinery({occlusion:false}),lights=[]
    furnishSocial(i,m,lights)
    const geom=m.build()
    const {position,detail}=geom.attributes
    const z0=centerOf(i)
    assert.ok(position.count>0)
    for(const attr of Object.values(geom.attributes)){
      assert.equal(attr.count,position.count)
      assert.ok(attr.array.every(Number.isFinite))
    }
    assert.ok(geom.index.array.every(v=>v<position.count))
    assert.ok(geom.boundingBox.min.x>pier)
    assert.ok(geom.boundingBox.max.x<spine-.085)
    assert.ok(geom.boundingBox.min.z>halls[i]-z0+.083)
    assert.ok(geom.boundingBox.max.z<halls[i+1]-z0-.083)
    assert.ok(geom.boundingBox.min.y>-.00001&&geom.boundingBox.max.y<2.956)
    const zones=footprints[i],covered=new Set(),materials=new Set()
    for(let v=0;v<position.count;v++){
      const x=position.getX(v),y=position.getY(v),z=position.getZ(v)
      materials.add(detail.getX(v))
      if(y<.04||y>2.17)continue
      // Window fabrics and reliefs are within the wall's standing clearance.
      if(x<pier+.155||Math.abs(z)>3.514)continue
      const index=zones.findIndex(([l,r,n,s])=>x>=l-.03&&x<=r+.03&&z>=n-.03&&z<=s+.03)
      if(index===-1)assert.fail('Furniture exceeds walking boundary at '+[x,y,z])
      covered.add(index)
    }
    assert.equal(covered.size,zones.length)
    for(const k of [kind.wood,kind.stone,kind.cloth,kind.metal,kind.porcelain,kind.lit])assert.ok(materials.has(k))
    assert.ok(lights.length>0&&lights.length+6<=16)
    for(const [x,y,z,power] of lights){
      assert.ok(x>pier&&x<spine-.085&&y>0&&y<2.954&&Math.abs(z)<3.65&&power>0)
    }
    for(let x=room.u;x<22.74;x+=.072)for(let z=z0-.54;z<z0+.541;z+=.045){
      assert.ok(fitsHouse(x,z,0,1))
    }
    geom.dispose()
  })
}
