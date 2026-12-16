import test from 'node:test'
import assert from 'node:assert/strict'
import { accessible, destinations, move, ground, place, enclosure } from '../mac/Scene/layout.js'
import { floorY, stair, suites, centerOf, sill, jamb, spine, fitsFurniture, fitsHouse } from '../mac/Scene/plan.js'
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
test('outer walls, partitions, the stair rail and the lounge footprint reject a standing camera',()=>{
  // Each point sits beyond a solid wall, doorway jamb or collision footprint.
  // They were all accepted when the guarding plan or lounge check was dropped.
  for(const [x,z,what] of [
    [24.5,-15,'east exterior wall'],
    [6.215,-13.5,'tea-room/court partition'],
    [17,-3.85,'wing partition beside a doorway'],
    [18.6,-15.7,'stair side rail'],
    [4,23.5,'lounge sofa footprint']
  ])assert.equal(accessible(x,z,1,0),false,`${what} at ${x},${z}`)
})
test('a closed court wall and the corridor jamb stop the camera',()=>{
  // The tea room and court lounge share a partition with one opening near
  // z=-15.85. Sliding along the wall toward the sill must not pass through it.
  const wall={u:6.2,v:-15.0,floor:0}
  move(wall,0,1.5)
  assert.ok(wall.v<-14.9,`camera crossed the tea-room wall to v=${wall.v}`)
  assert.equal(accessible(wall.u,wall.v,1,0),false)
  // Control: the opening itself stays passable when the camera crosses it.
  const door={u:6.215,v:-16.4,floor:0}
  move(door,0,1.2)
  assert.ok(Math.abs(door.v+15.2)<.001,`tea-room doorway blocked at v=${door.v}`)
  // The spine wall only opens within 0.668 m of each room's doorway axis:
  // 0.9 m off-axis is still wall, 0.5 m off-axis is the doorway.
  for(const floor of [0,1])for(let bay=0;bay<4;bay++){
    const c=centerOf(bay)
    assert.equal(accessible(21.8,c+.9,1,floor),false,`corridor wall bay ${bay} floor ${floor}`)
    assert.equal(accessible(21.8,c+.5,1,floor),true,`corridor doorway bay ${bay} floor ${floor}`)
  }
})
test('the walking radius and the main bed aisle keep their clearance',()=>{
  // (10.4,-13.9) is 6 cm from the reception sofa footprint. A 20 cm walking
  // radius collides; the old 5 cm furniture probe let the camera brush past.
  assert.equal(fitsFurniture(10.4,-13.9,0),false)
  assert.equal(accessible(10.4,-13.9,1,0),false)
  // The aisle at the foot of the main bed stays walkable.
  assert.equal(fitsFurniture(8.4,-17.1,1),true)
  assert.equal(accessible(8.4,-17.1,1,1),true)
})
test('every furnished wing room connects its corridor doorway to its viewpoint',()=>{
  // Every grid point is inside the plan, where accessible() is exactly
  // fitsHouse() (which itself applies fitsFurniture()). Flood each room and
  // the corridor on a 10 cm grid from the corridor side of the doorway: the
  // viewpoint must be reachable, so a footprint cannot seal off part of a
  // room that the centreline walk happens not to cross.
  const step=.1
  for(let i=3;i<=10;i++){
    const room=suites[i],bay=(i-3)%4,floor=(i-3)>>2,z0=centerOf(bay)
    const pass=(x,z)=>fitsHouse(x,z,floor,1)
    const xs=[],zs=[]
    for(let x=15.95;x<=22.7;x+=step)xs.push(x)
    for(let z=z0-3.4;z<=z0+3.4;z+=step)zs.push(z)
    const key=(ix,iz)=>iz*xs.length+ix
    const start=[xs.length-1,Math.round((z0-zs[0])/step)]
    const target=[Math.round((room.u-xs[0])/step),Math.round((room.v-zs[0])/step)]
    assert.equal(pass(xs[start[0]],zs[start[1]]),true,room.name+' corridor')
    assert.equal(pass(room.u,room.v),true,room.name+' viewpoint')
    const seen=new Set([key(...start)]),queue=[start]
    for(let head=0;head<queue.length;head++){
      const [ix,iz]=queue[head]
      for(const [dx,dz] of [[1,0],[-1,0],[0,1],[0,-1]]){
        const nx=ix+dx,nz=iz+dz
        if(nx<0||nx>=xs.length||nz<0||nz>=zs.length)continue
        const id=key(nx,nz)
        if(seen.has(id)||!pass(xs[nx],zs[nz]))continue
        seen.add(id)
        queue.push([nx,nz])
      }
    }
    assert.ok(seen.has(key(...target)),room.name+' viewpoint is cut off from the corridor')
    assert.ok(seen.size>xs.length*zs.length*.35,room.name+' only '+seen.size+' cells are reachable')
  }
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
  for(const floor of [0,1]){
    // Sideways pressure from either landing must stay on its own side of the
    // flight: crossing a rail would show up as arrival on the far side while
    // the storey stays unchanged.
    const left={u:17.1,v:-15.7,floor};move(left,4,0)
    assert.equal(left.floor,floor)
    assert.ok(left.u<stair.left,`left stair rail crossed to u=${left.u}`)
    const right={u:21.86,v:-16,floor};move(right,-5,0)
    assert.equal(right.floor,floor)
    assert.ok(right.u>stair.right,`right stair rail crossed to u=${right.u}`)
    // The void below the upper landing and the open side of the flight are
    // closed on the storey that lacks a floor there.
    const edge={u:19.61,v:floor?-12:-19,floor};move(edge,0,floor?-3:3)
    assert.equal(edge.floor,floor)
    if(floor)assert.ok(edge.v>stair.bottom,`upper landing guard crossed to v=${edge.v}`)
    else assert.ok(edge.v<stair.top,`lower void guard crossed to v=${edge.v}`)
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
