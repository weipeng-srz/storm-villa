import test from 'node:test'
import assert from 'node:assert/strict'
import {accessible, eye, ground, heading, inPool, lane, move, place, spots} from '../mac/Scene/layout.js'

test('each viewpoint is walkable, at its expected place and at standing eye height',()=>{
  // eye is the camera height above the walking surface. The old assertion
  // only required ground+1.7>.4, which holds for any point in the estate and
  // never read eye at all; check the constant and the actual camera heights.
  assert.ok(eye>=1.5&&eye<=1.9,`standing eye height is ${eye}`)
  spots.forEach(({u,v},i)=>{
    assert.ok(accessible(u,v))
    assert.equal(place(u,v),i)
    assert.ok(ground(u,v)+eye>.6,`camera at ${u},${v} is ${(ground(u,v)+eye).toFixed(2)} m above the datum`)
  })
})
test('continuous walking route down the stairs, through pool, up to court, back via garden',()=>{
  const pos={...spots[0]}
  const walkTo=(u,v)=>{
    move(pos,u-pos.u,v-pos.v)
    assert.ok(Math.hypot(u-pos.u,v-pos.v)<.001,JSON.stringify({pos,u,v}))
  }
  move(pos,-8*Math.sin(heading),-8*Math.cos(heading))
  assert.ok(inPool(pos.u,pos.v))
  assert.ok(ground(pos.u,pos.v)<-.4)
  walkTo(spots[1].u,spots[1].v)
  walkTo(2.8,-1)
  walkTo(spots[2].u,spots[2].v)
  walkTo(5.6,-1.7)
  walkTo(5.6,-5.9)
  walkTo(spots[3].u,spots[3].v)
  assert.ok(Math.abs(ground(pos.u,pos.v)-.96)<.001)
  walkTo(5.6,-5.9)
  walkTo(5.6,-1.6)
  walkTo(spots[4].u,spots[4].v)
  walkTo(7.15,8.89)
  walkTo(spots[0].u,spots[0].v)
})
test('limits prevent tunnelling across planters, villa and cliff',()=>{
  const court={...spots[3]}
  move(court,0,-2)
  move(court,-20,0)
  assert.ok(court.u>=.57 && court.u<.65)
  move(court,0,-40)
  assert.ok(court.v>=-10.48)
  const apron={u:1,v:-1}
  move(apron,0,-12)
  assert.ok(apron.v>=-2.22)
  const pool={...spots[1]}
  move(pool,-30,0)
  assert.ok(lane(pool.u,pool.v)>.289)
  assert.ok(lane(pool.u,pool.v)<.37)
})
test('all motion steps remain inside the walking area',()=>{
  let n=111
  const random=()=>((n=Math.imul(16807,n)>>>0)/4294967296)
  for(const start of spots){
    const p={...start}
    for(let i=0;i<3000;i++){
      move(p,random()*1.32-.66,random()*1.32-.66)
      assert.ok(accessible(p.u,p.v))
    }
  }
})
