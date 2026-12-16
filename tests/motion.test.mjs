import test from 'node:test'
import assert from 'node:assert/strict'
import {Walker,atTime,duration,doorState,stance} from '../mac/Scene/motion.js'
import {spots,place,accessible,eye,ground} from '../mac/Scene/layout.js'

for(const rate of [12,30,60,120])test('continuous 6-stop route at '+rate+' Hz',()=>{
  const p={...spots[5],y:5.4}
  const door=doorState(),walker=new Walker(p)
  const seen=new Set()
  let errors=0,foot=0,wet=0,cy=5.4,maxStep=0,prev=0,slips=0
  for(let i=0;i<=duration*rate;i++){
    const progress=i/rate
    const guide=atTime(progress)
    const gap=door(p,1/rate)
    const obs=walker.tick(p,1/rate,{x:0,z:0},gap,guide)
    const deviation=Math.hypot(guide.u-p.u,guide.v-p.v)
    if(deviation>.00001||!accessible(p.u,p.v,gap)){
      if(!errors)console.error('Blocked',guide,p,progress)
      errors++
    }
    maxStep=Math.max(maxStep,Math.abs(p.y-cy))
    cy=p.y
    seen.add(place(p.u,p.v))
    foot+=Number(obs.foot)
    wet+=Number(obs.splash)
    if(!Number.isFinite(p.y+p.roll+p.yaw+p.pitch)||Math.abs(p.yaw-prev)>1)slips++
    prev=p.yaw
  }
  assert.equal(errors,0)
  assert.equal(slips,0)
  assert.equal(seen.size,6)
  assert.ok(maxStep<.165)
  assert.ok(wet>21 && foot>64)
  assert.ok(Math.abs(p.y-5.4)<.001)
})
test('reduced motion removes gait and keeps standing eye height while climbing the stair',()=>{
  const pos={u:19.71,v:-12.6,floor:0,y:eye+ground(19.71,-12.6,0),yaw:0}
  const walker=new Walker(pos,true)
  let maxError=0,maxRoll=0
  for(let i=0;i<240;i++){
    walker.tick(pos,1/60,{x:0,z:-1},1)
    maxRoll=Math.max(maxRoll,Math.abs(pos.roll))
    if(i>2)maxError=Math.max(maxError,Math.abs(pos.y-(eye+stance(pos.u,pos.v,pos.floor))))
  }
  assert.equal(maxRoll,0)
  assert.equal(pos.floor,1)
  // The eye follows the flight up rather than staying at the old floor
  // height, and ends at standing height on the upper storey.
  assert.ok(pos.y-eye>4.2,'the camera only climbed '+(pos.y-eye).toFixed(2)+' m')
  assert.ok(maxError<.15,'eye height lagged the smoothed stance by '+maxError.toFixed(3)+' m')
  assert.ok(Math.abs(pos.y-(eye+ground(pos.u,pos.v,pos.floor)))<.01,'camera is not at standing height on the landing')
})
test('motion dampens on release and stops',()=>{
  const pos={u:6,v:15,y:5.4,yaw:0}
  const walker=new Walker(pos,true)
  const free=()=>walker.tick(pos,.016,{x:0,z:0},1)
  for(let i=0;i<18;i++){
    walker.tick(pos,.016,{x:1,z:0},1)
    assert.equal(pos.roll,0)
  }
  const before=pos.u
  assert.ok(free().distance>0)
  for(let i=0;i<60;i++)free()
  assert.ok(pos.u-before<.14)
  assert.equal(free().distance,0)
})
