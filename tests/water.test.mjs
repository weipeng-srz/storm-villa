import test from 'node:test'
import assert from 'node:assert/strict'
import { contactAtlas, contactHeight, eaveSites, fieldSpan, sources } from '../mac/Scene/hydroAtlas.js'
import { inPool, ground } from '../mac/Scene/layout.js'

const atlas=contactAtlas()
const key=(phase,size)=>phase+'|'+size

test('outdoor impact copies match their own periodic, signed wave map',()=>{
  const seeds=new Map()
  for(let i=0;i<atlas.waves.length;i+=4){
    const [s,t,phase,size]=atlas.waves.slice(i,i+4)
    if(s>=0 && s<1 && t>=0 && t<1)seeds.set(key(phase,size),[s,t])
  }
  assert.equal(seeds.size,sources)
  let water=0,paving=0,courtyard=0
  for(let i=0;i<atlas.events.length;i+=5){
    const [x,y,z,phase,size]=atlas.events.slice(i,i+5)
    const [s,t]=seeds.get(key(phase,size))
    const a=x/fieldSpan-s,b=z/fieldSpan-t
    assert.ok(Math.abs(a-Math.round(a))<1e-6 && Math.abs(b-Math.round(b))<1e-6)
    if(inPool(x,z)){
      assert.equal(y,0)
      water++
    }else{
      assert.equal(y,ground(x,z))
      paving++
      if(z< -fieldSpan)courtyard++
    }
  }
  assert.ok(water>4500 && paving>13000)
  assert.ok(courtyard>500,'the back of the court needs the second negative Z tile')
})

test('occupied flower beds and roof overhangs have no ground spray',()=>{
  for(const [x,z] of [[1,-3.5],[8,-3.9],[2.3,-10.25],[14.98,1.1],[9.3,17.25],[5,23]]){
    assert.equal(contactHeight(x,z),null)
  }
  for(const [x,z] of [[.65,-.31],[5.25,-3.18],[4.26,10.5],[5.8,16.9]]){
    assert.equal(contactHeight(x,z),ground(x,z))
  }
})

test('per-impact wander stays on the same tread or pool surface',()=>{
  assert.equal(atlas.spread.size,sources)
  assert.ok(Array.from(atlas.spread.values()).filter(r=>r>0).length>sources*.8)
  for(let i=0;i<atlas.events.length;i+=5){
    const [x,y,z,phase]=atlas.events.slice(i,i+4)
    const r=atlas.spread.get(phase),water=inPool(x,z)
    for(let n=0;n<16;n++){
      const a=n*Math.PI/8
      const u=x+r*Math.cos(a),v=z+r*Math.sin(a)
      assert.equal(inPool(u,v),water)
      assert.equal(contactHeight(u,v),y)
    }
  }
})

test('drip sites start below all four roof lips and fall onto lower ground',()=>{
  const sites=eaveSites(),heights=new Set()
  for(let i=0;i<sites.length;i+=8){
    const [x,y,z,phase,groundY,delay]=sites.slice(i,i+6)
    assert.ok(y>groundY && phase>=0 && phase<1 && delay<.3)
    heights.add(y)
    if(y===7.25)assert.ok(z<17.18 && x>.16 && x<12.58)
    else if(y===4.046)assert.ok(z> -10.06 && x>-.08 && x<16)
    else {
      assert.ok(x<14.9 && z>=-9.95 && z<18.72)
      if(y===7.45)assert.equal(groundY,4.44)
      if(y===3.97 && z>9.09)assert.equal(groundY,.197)
    }
  }
  assert.deepEqual(heights,new Set([7.25,4.046,3.97,7.45]))
})
