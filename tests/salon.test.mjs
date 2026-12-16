import test from 'node:test'
import assert from 'node:assert/strict'
import * as T from 'three'
import { furnishCourt, courtLights, courtSolids } from '../mac/Scene/salon.js'
import { residence } from '../mac/Scene/residence.js'
import { kind } from '../mac/Scene/interiorModel.js'

const group=new T.Group()
furnishCourt(group)
// [left, right, front, floor, ceiling] in world x/z and local y offsets.
const rooms=[
  [.53,6.04,-11.36,.96,3.01],
  [6.39,15.53,-11.36,.96,3.01],
  [6.28,15.53,-11.46,4.44,3.03]
]

test('each court light belongs to one architectural mesh without duplicate emitters',()=>{
  assert.equal(group.children.length,3)
  for(const mesh of group.children){
    assert.equal(mesh.geometry.groups.length,0)
    assert.deepEqual(mesh.userData.fittings,[])
  }
  const house=new T.Group()
  residence(house)
  const emitters=house.children.flatMap(mesh=>mesh.userData.fittings
    .map(([x,y,z,w])=>[x+mesh.position.x,y+mesh.position.y,z+mesh.position.z,w]))
  for(const point of courtLights){
    assert.equal(emitters.filter(p=>p.every((value,i)=>Math.abs(value-point[i])<1e-6)).length,1)
  }
})

test('furniture and leaves stay inside their rooms and match collision footprints',()=>{
  for(let i=0;i<rooms.length;i++){
    const mesh=group.children[i],g=mesh.geometry
    const [left,right,front,floor,ceiling]=rooms[i]
    const {position,detail}=g.attributes
    assert.equal(mesh.position.y,floor)
    assert.ok(g.index.array.every(index=>index<position.count))
    assert.ok(g.boundingBox.min.y>-.00001&&g.boundingBox.max.y<=ceiling+.00001)
    assert.ok(g.boundingBox.min.x>=left&&g.boundingBox.max.x<=right)
    assert.ok(g.boundingBox.min.z>=-20.1&&g.boundingBox.max.z<=front)
    for(const attr of Object.values(g.attributes)){
      assert.equal(attr.count,position.count)
      assert.ok(attr.array.every(Number.isFinite))
    }
    const footprints=courtSolids.filter(([storey])=>storey===Number(floor>3))
    for(let v=0;v<position.count;v++){
      const x=position.getX(v),y=position.getY(v),z=position.getZ(v)
      const id=detail.getX(v)
      if(y<.13||y>1.93||id===kind.leaf||id===kind.silk)continue
      if(Math.min(x-left,right-x,z+20.1)<.18)continue
      const covered=footprints.some(([,l,r,a,b])=>x>=l-.03&&x<=r+.03&&z>=a-.03&&z<=b+.03)
      if(!covered)assert.fail(`Unprotected furniture at ${x}, ${y}, ${z}`)
    }
  }
})

test('every collision footprint contains furniture from the room meshes',()=>{
  // The forward test above proves furniture does not escape the footprints;
  // this reverse direction catches a ghost footprint that would block the
  // camera where nothing is actually modelled. Use the same solid-furniture
  // filter (local y, leaves and curtain fabrics excluded, wall margin) and
  // keep the floor storeys apart.
  const furniture={0:[],1:[]}
  for(let i=0;i<group.children.length;i++){
    const mesh=group.children[i],{position,detail}=mesh.geometry.attributes
    const [left,right,front,floor]=rooms[i],storey=Number(floor>3)
    for(let v=0;v<position.count;v++){
      const x=position.getX(v),y=position.getY(v),z=position.getZ(v),id=detail.getX(v)
      if(y<.13||y>1.93||id===kind.leaf||id===kind.silk)continue
      if(Math.min(x-left,right-x,z+20.1)<.18)continue
      furniture[storey].push([x,z])
    }
  }
  for(const [storey,left,right,front,back] of courtSolids){
    const covered=furniture[storey].some(([x,z])=>x>=left&&x<=right&&z>=front&&z<=back)
    assert.ok(covered,`courtSolid [${storey},${left},${right},${front},${back}] covers no modelled furniture`)
  }
})

test('both arrival corridors remain clear after adding a walking radius',()=>{
  const clear=(floor,x,z)=>!courtSolids.some(([level,l,r,a,b])=>
    floor===level&&x>l-.2&&x<r+.2&&z>a-.2&&z<b+.2)
  for(const floor of [0,1]){
    for(let x=floor?6.58:.83;x<15.53;x+=.075)
      for(let z=-16.49;z<=-15.09;z+=.07)assert.ok(clear(floor,x,z))
  }
  for(let x=8.05;x<=10.1;x+=.07)
    for(let z=-15.79;z<-11.35;z+=.07)assert.ok(clear(0,x,z))
})
