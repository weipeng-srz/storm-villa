import test from 'node:test'
import assert from 'node:assert/strict'
import {Scene,Vector3} from 'three'
import {garden} from '../mac/Scene/garden.js'
import {forest,hills} from '../mac/Scene/forest.js'
import {leaf,plantKey} from '../mac/Scene/floraMesh.js'

const scene=new Scene()
const U={lamps:{value:[new Vector3(12.99,.26,4.64)]}}
const beds=garden(scene,U),groves=forest(scene,U)

test('each flower has developing, mature and ageing geometry',()=>{
  const ages=Object.values(leaf).map(()=>new Set())
  let lit=0
  for(const {geometry:g} of beds){
    const {skin,flex}=g.attributes
    for(let i=0;i<skin.count;i++){
      ages[skin.array[i*4]].add(skin.array[i*4+2])
      if(flex.getW(i)>0)lit++
    }
  }
  for(const k of Object.values(leaf))assert.ok(ages[k].size)
  for(const k of [leaf.plumeria,leaf.spathe,leaf.bract,leaf.banana,leaf.glossy,leaf.split]){
    const age=[...ages[k]]
    assert.ok(age.some(a=>a<51)&&age.some(a=>a>=96&&a<=167)&&age.some(a=>a>202))
  }
  assert.ok(lit>50)
})

test('all roots, leaves and crowns have valid indexed geometry and wind attributes',()=>{
  for(const mesh of scene.children){
    const g=mesh.geometry,{position:p,normal:n}=g.attributes
    assert.ok(mesh.isMesh&&g.index.count%3===0)
    g.computeBoundingSphere()
    assert.ok(g.boundingSphere.radius>0&&Number.isFinite(g.boundingSphere.radius))
    const sway=g.attributes.flex??g.attributes.motion
    assert.equal(sway.count,p.count)
    assert.ok(sway.array.every(Number.isFinite))
    for(const i of g.index.array)if(i>=p.count)assert.fail(mesh.name+' index '+i)
    for(let i=0;i<n.count;i++){
      const length=n.getX(i)**2+n.getY(i)**2+n.getZ(i)**2
      if(!(length>.99&&length<1.01))assert.fail(mesh.name+' normal '+i)
    }
  }
})

test('the full gust envelope clears the windows and the east path',()=>{
  for(const mesh of scene.children){
    const {position:p,flex,motion}=mesh.geometry.attributes
    for(let i=0;i<p.count;i++){
      const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
      const sway=motion?motion.getX(i)*1.62:flex.getY(i)*1.25
      const flutter=motion?motion.getX(i):flex.getZ(i)*.25
      const left=x-.65*flutter-.15*sway,right=x+1.4*sway+.65*flutter
      const back=z-.68*sway-1.2*flutter,front=z+.084*sway+1.2*flutter
      const rear=right>=.16&&left<=23.8&&back<=-11.34&&front>=-20.5
      const east=right>=15.665&&left<=23.8&&front>=-20.5&&back<=18.85
      const lounge=right>=.15&&left<=12.6&&front>18.6&&back<26.1&&y>3.7&&y<7.55
      const path=right>=13.3&&left<=15.65&&front> -2.9&&back<0&&y>1&&y<2.7
      if(rear||east||lounge||path)assert.fail(mesh.name+' '+[x,y,z])
    }
  }
})

test('ridge trunks stay anchored as varied crowns sway above the four slopes',()=>{
  const seeds=new Set()
  for(const {geometry:g,userData} of groves){
    const {habit,motion}=g.attributes
    if(!motion)continue
    assert.ok(userData.treeCount>300)
    let fixed=0,moving=0
    for(let i=0;i<motion.count;i++){
      if(habit.getX(i)===1&&motion.getX(i)>0)moving++
      if(habit.getX(i)===0&&motion.getX(i)===0)fixed++
    }
    assert.ok(moving>fixed&&fixed>0)
  }
  for(let x=1;x<100;x++)for(let z=1;z<100;z++)seeds.add(plantKey(x,hills(x,-z),-z))
  assert.ok(seeds.size>9790)
  assert.ok(hills(100,0)>hills(27,0))
  assert.ok(hills(54,-110)>hills(54,-25))
})
