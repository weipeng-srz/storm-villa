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
  // The periodic atlas must carry wrapped copies across every seam so a
  // ripple ring is not cut off where one 9 m tile meets the next.
  const seam={left:0,right:0,near:0,far:0}
  for(let i=0;i<atlas.waves.length;i+=4){
    const [s,t]=atlas.waves.slice(i,i+2)
    assert.ok(s>-.041&&s<1.041&&t>-.041&&t<1.041,'wave seed outside the wrap band')
    if(s<0)seam.left++
    if(s>=1)seam.right++
    if(t<0)seam.near++
    if(t>=1)seam.far++
  }
  for(const [side,count] of Object.entries(seam))assert.ok(count>0,'missing wrapped wave copies on the '+side+' seam')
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
  // Every world tile the exposed-surface mask can reach must receive impacts,
  // including the slanted pool's negative-x tile and the court's second
  // negative-z tile.
  const impacted=new Set()
  for(let i=0;i<atlas.events.length;i+=5)impacted.add(Math.floor(atlas.events[i]/fieldSpan)+','+Math.floor(atlas.events[i+2]/fieldSpan))
  const exposed=new Set()
  for(let x=-5;x<=15;x+=.25)for(let z=-10.1;z<=17.2;z+=.25){
    if(contactHeight(x,z)!==null)exposed.add(Math.floor(x/fieldSpan)+','+Math.floor(z/fieldSpan))
  }
  assert.ok(exposed.size>0,'no exposed impact tile found')
  for(const tile of exposed)assert.ok(impacted.has(tile),'no impact events in exposed tile '+tile)
})

test('occupied flower beds and roof overhangs have no ground spray',()=>{
  for(const [x,z] of [[1,-3.5],[8,-3.9],[2.3,-10.25],[14.98,1.1],[9.3,17.25],[5,23]]){
    assert.equal(contactHeight(x,z),null)
  }
  for(const [x,z] of [[.65,-.31],[5.25,-3.18],[4.26,10.5],[5.8,16.9]]){
    assert.equal(contactHeight(x,z),ground(x,z))
  }
})

test('the exposed-surface mask switches at every roof, wall and planter boundary',()=>{
  // 1 cm straddles of each branch in contactHeight(): the sheltered side is
  // null, the exposed side is the ground height. The planter-wall rule
  // (z in (-2.92,-2.54), x<4.05) is the one whose removal went unnoticed.
  assert.ok(inPool(-1,5),'the slanted pool reaches into negative x')
  assert.equal(contactHeight(-1,5),0)
  const sheltered=[
    [2,-2.7],[4.04,-2.7],[2,-2.55],[2,-2.93],
    [0.18,-1],[14.83,-1],[5,-10.03],[5,17.14],
    [0.38,14],[12.04,14],
    [0.5,8.97],[0.5,13.5],[0.95,9.5],[9.65,9.5],
    [13.18,5],[13.5,8.76],[13.97,8.8],
    [4.044,-3.5],[7.05,-3.5]
  ]
  for(const [x,z] of sheltered)assert.equal(contactHeight(x,z),null,`sheltered side at ${x},${z}`)
  const exposed=[
    [4.05,-2.7],[2,-2.54],[2,-2.92],
    [0.19,-1],[14.82,-1],[5,-10.02],[5,17.13],
    [0.39,14],[12.03,14],
    [0.5,8.96],[0.5,13.51],[0.96,9.5],[9.64,9.5],
    [13.17,5],[13.5,8.77],[13.96,8.8],
    [4.045,-3.5],[7.04,-3.5]
  ]
  for(const [x,z] of exposed)assert.equal(contactHeight(x,z),ground(x,z),`exposed side at ${x},${z}`)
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
