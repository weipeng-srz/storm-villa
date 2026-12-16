import test from 'node:test'
import assert from 'node:assert/strict'
import { accessible, destinations, move, ground, place, enclosure } from '../mac/Scene/layout.js'
import { floorY, stair, suites, centerOf, sill, jamb, spine, fitsFurniture } from '../mac/Scene/plan.js'
import { doorState, Walker } from '../mac/Scene/motion.js'

function walk(p,x,z,entry=1){
  const before={u:p.u,v:p.v,floor:p.floor}
  move(p,x-p.u,z-p.v,1,entry)
  assert.ok(Math.hypot(x-p.u,z-p.v)<.001,JSON.stringify({before,x,z,p}))
  assert.ok(accessible(p.u,p.v,1,p.floor,entry))
}
test('every indoor viewpoint has standing room, the right storey and a roof',()=>{
  for(const [i,s] of suites.entries()){
    const {u,v,floor}=s
    assert.ok(accessible(u,v,1,floor),s.name)
    assert.ok(fitsFurniture(u,v,floor))
    assert.equal(place(u,v,floor),i+6)
    assert.equal(ground(u,v,floor),floorY(floor))
    assert.equal(enclosure(u,v).indoors,1)
    assert.equal(enclosure(u,v).shelter,1)
  }
})
test('both storeys, both court suites and eight rooms connect to the wet court without teleporting',()=>{
  const p={...destinations[3],floor:0}
  const to=(u,v)=>walk(p,u,v)
  to(jamb,-7.5);to(jamb,-15.85);to(4.75,-15.85);to(17.02,-15.85)
  const visitWing=floor=>{
    to(17.02,-12.17);to(22.56,-12.17)
    for(let bay=0;bay<4;bay++){
      const z=centerOf(bay)
      to(22.56,z);to(20.97,z)
      assert.equal(place(p.u,p.v,p.floor),9+bay+floor*4)
      to(22.56,z)
    }
    to(22.56,-12.17)
  }
  visitWing(0)
  const x=.5*(stair.left+stair.right)
  to(x,-12.17);to(x,-19.16)
  assert.equal(p.floor,1)
  to(17.02,-19.16);to(17.02,-15.85);to(12.36,-15.85)
  assert.equal(place(p.u,p.v,p.floor),8)
  to(17.02,-15.85);visitWing(1)
  to(22.56,-19.16);to(x,-19.16);to(x,-12.17)
  assert.equal(p.floor,0)
  to(17.02,-12.17);to(17.02,-15.85);to(jamb,-15.85);to(jamb,-6)
  assert.equal(place(p.u,p.v,p.floor),3)
})
test('the courtyard door senses a visitor, stops them when shut, and ignores people upstairs',()=>{
  const p={u:jamb,v:sill+1,floor:0,y:2.66}
  const auto=doorState(jamb,sill)
  move(p,0,-2,1,0)
  assert.ok(p.v>sill+.215)
  for(let i=0;i<36;i++)auto(p,1/60)
  walk(p,jamb,sill-1,auto(p,1/60))
  p.floor=1
  for(let i=0;i<60;i++)auto(p,1/60)
  assert.equal(auto(p,1/60),0)
  assert.equal(accessible(jamb,sill-.1,1,1),false)
  assert.equal(accessible(spine,centerOf(1)+1.14,1,1),false)
})
test('stair rails and slab edges prevent lateral floor changes and falls',()=>{
  for(const floor of [0,1])for(const [u,v,du,dv] of [[17.1,-15.7,4,0],[21.86,-16,-5,0],[19.61,floor?-12:-19,0,floor?-3:3]]){
    const p={u,v,floor};move(p,du,dv)
    assert.equal(p.floor,floor)
    assert.ok(p.u<stair.left||p.u>stair.right||p.v>stair.bottom||p.v<stair.top)
  }
  for(const hz of [12,60,144]){
    const p={...suites[11],y:2.66}
    // Isolate the floor motion from the intentional rhythmic head bob.
    const walker=new Walker(p,true)
    let lastY=p.y
    for(let i=0;i<hz*3.25;i++){
      walker.tick(p,1/hz,{x:0,z:-1},0,null,0)
      assert.ok(p.y>=lastY-.018&&p.y-lastY<.245)
      lastY=p.y
    }
    assert.equal(p.floor,1)
    assert.ok(p.y>6.06)
  }
})
