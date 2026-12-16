import test from 'node:test'
import assert from 'node:assert/strict'
import * as T from 'three'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'
import { Joinery, finish, kind } from '../mac/Scene/interiorModel.js'
import { doorway, move, threshold } from '../mac/Scene/layout.js'
import { createLounge, loungeSpot, loungeWalkable } from '../mac/Scene/lounge.js'

test('the whole front path and sliding-door axis clear the furniture',()=>{
  assert.equal(loungeWalkable(loungeSpot.u,loungeSpot.v),true)
  for(let x=.76;x<11.86;x+=.08)for(let z=19.12;z<=19.85;z+=.08)
    assert.equal(loungeWalkable(x,z),true)
  for(let x=5.47;x<7.26;x+=.08)for(let z=18.6;z<25.24;z+=.08)
    assert.equal(loungeWalkable(x,z),true)
  for(const [x,z] of [[3,23.28],[2,21.97],[3.89,21.86],[1.17,20.9],[9.75,21.94],[8.63,23],[10.46,25.4],[11.799,20.3],[5.83,25.37]]){
    assert.equal(loungeWalkable(x,z),false)
  }
})

test('the same camera can enter through the open doors, walk around the dining table and return',()=>{
  const pos={u:doorway,v:threshold-1}
  move(pos,0,2,0)
  assert.ok(pos.v<threshold)
  const walk=(x,z)=>{
    move(pos,x-pos.u,z-pos.v,1)
    assert.ok(Math.hypot(pos.u-x,pos.v-z)<.001)
  }
  walk(doorway,19.5)
  walk(loungeSpot.u,loungeSpot.v)
  walk(11.66,loungeSpot.v)
  walk(11.66,20.92)
  walk(11.32,20.58)
  walk(10.77,19.5)
  walk(doorway,19.5)
  walk(doorway,threshold-1)
})

test('every walkable part of the lounge connects to the door, including the aisle beyond the dining table',()=>{
  // Use a spacing close to the camera movement substep to catch unreachable
  // pockets between overlapping furniture footprints.
  const width=181,height=109,dx=.0625
  const remaining=new Set()
  for(let j=0;j<height;j++)for(let i=0;i<width;i++){
    const x=.695+i*dx,z=18.65+j*dx
    if(loungeWalkable(x,z))remaining.add(j*width+i)
  }
  const start=Math.round((6.2-.695)/dx)
  assert.equal(remaining.delete(start),true)
  const stack=[start]
  while(stack.length){
    const k=stack.pop(),x=k%width
    if(x>0&&remaining.delete(k-1))stack.push(k-1)
    if(x<width-1&&remaining.delete(k+1))stack.push(k+1)
    if(remaining.delete(k-width))stack.push(k-width)
    if(remaining.delete(k+width))stack.push(k+width)
  }
  assert.equal(remaining.size,0)
})

test('indexing repeated bevels preserves the original triangles at every subdivision level',()=>{
  for(const subdivisions of [1,2,3]){
    const model=new Joinery()
    model.box(0,0,0,1.1,.2,.7,finish('cloth','ffffff'),.09,0,subdivisions)
    const indexed=model.build()
    const source=new RoundedBoxGeometry(1.1,.2,.7,subdivisions,.09)
    assert.ok(indexed.attributes.position.count<source.attributes.position.count)
    assert.deepEqual(indexed.toNonIndexed().attributes.position.array,source.attributes.position.array)
  }
})

test('the print, strip lights and downlight have clear depth separation from their backings',()=>{
  const room=createLounge(new T.Group())
  room.updateMatrixWorld()
  for(const [surface,x,y,z,up=0] of [
    [kind.art,3.98,2.21,25],
    [kind.art,2.58,1.797,25],
    [kind.cove,6.19,3.414,25],
    [kind.cove,8.98,1.813,25],
    [kind.lit,3.391,3.13,20.359,1]
  ]){
    const ray=new T.Raycaster(new T.Vector3(x,y+room.position.y,z),new T.Vector3(0,up,1-up))
    const [front,back]=ray.intersectObject(room)
    assert.equal(room.geometry.attributes.detail.getX(front.face.a),surface)
    assert.ok(back.distance-front.distance>.02)
  }
})

test('room geometry has valid indices, positions, normals and UVs',()=>{
  const group=new T.Group()
  const mesh=createLounge(group,{t:{value:0},wind:{value:.92},flash:{value:0}},{})
  assert.equal(mesh.parent,group)
  assert.equal(mesh.position.y,3.7)
  const {geometry:g}=mesh
  for(const a of Object.values(g.attributes)){
    assert.equal(a.count,g.attributes.position.count)
    assert.ok(a.array.every(Number.isFinite))
  }
  assert.ok(g.index.array.every(i=>i<g.attributes.position.count))
  assert.ok(g.index.count%3===0)
  assert.ok(g.boundingBox.min.z>=18.6)
  assert.equal(g.groups.length,0)
  assert.equal(mesh.name,"Rain lounge")
  assert.equal(mesh.position.y,3.7)
  assert.ok(g.boundingBox.max.y<=3.56)
})
