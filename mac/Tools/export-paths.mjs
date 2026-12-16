// Run at build time after changing the floor plan, furnishings or tour.
// No JavaScript files are needed in the app bundle.
import { readFile, writeFile } from 'node:fs/promises'
import { course } from '../Scene/motion.js'
import { solids as lounge } from '../Scene/lounge.js'
import { destinations, eye, bank, edge, poolLength, upper, lower, threshold, doorway } from '../Scene/layout.js'
import { stair, halls, jamb, sill, entryHalf, pier, spine, east, north, south, base, rise, solids } from '../Scene/plan.js'
import { gymPlan } from '../Models/GymPlan.js'

const target=new URL('../Resources/route.json',import.meta.url)
// Menu order stays fixed. The new standing view looks towards the
// flowering cane and climbers across the paving.
const garden={name:'雨庭兰影',u:10.46,v:-6.65,yaw:2.58,pitch:-.34}
const places=[...destinations,garden,gymPlan.place].map(p=>({floor:0,...p}))

function box([level,left,right,back,front]){return {level,left,right,back,front}}
async function exportRoute(){
  const {place,solids:equipment,...gym}=gymPlan
  const obstacles=[...solids.map(box),...equipment.map(row=>box([place.floor,...row]))]
  const route={
    version:3,
    places,
    eye,bank,edge,poolLength,upper,lower,threshold,doorway,
    plan:{stair,halls,jamb,sill,entryHalf,pier,spine,east,north,south,base,rise,
      gym,solids:obstacles,lounge:lounge.map(row=>box([0,...row]))},
    course:course.map(([t,u,v,yaw,pitch])=>({t,u,v,yaw,pitch}))
  }
  const contents=JSON.stringify(route,null,2)+'\n'
  if(process.argv.includes('--check')){
    if(await readFile(target,'utf8')!==contents)throw Error('route.json needs to be regenerated')
  }else await writeFile(target,contents)
  console.log('Route:',route.places.length,'places,',obstacles.length+lounge.length,'obstacles,',course.length,'tour points')
}

// Stream a reproducible reference trace directly to navigation-check.
async function trace(){
  const {reference}=await import('./simulation.js')
  const {control,advance}=reference(places)
  const f=Math.fround
  const write=row=>process.stdout.write(JSON.stringify(row)+'\n')
  const group=name=>write({name})
  function command(key,value=0){
    const ok=control(key,value)
    write({key,value,ok})
    return ok
  }
  function frame(dt=0,x=0,z=0,fast=false,pan=0,tilt=0,bob=true){
    const input=[f(dt),f(x),f(z),Number(fast),f(pan),f(tilt),Number(bob)]
    const state=advance(...input).map(f)
    write({input,state})
    return state
  }
  function run(frames,hz,...stick){
    let last
    for(let i=0;i<frames;i++)last=frame(1/hz,...stick)
    return last
  }
  group('initial')
  frame()
  // Move in both directions at every place and turn into nearby obstacles.
  for(let id=0;id<places.length;id++){
    group('view '+id)
    command('snap',id); frame()
    command('goto',id); frame()
    run(68,30,0,-1,false,.003,-.001)
    run(33,36,.87,.38,true,-.023,.0021)
    run(15,12,-1,.52,false,.088,.034)
    command('stop');frame()
    command('zoom',-366.5);run(5,24,0,0,false,.11,1.3)
    command('zoom',503.125);run(7,24,0,0,false,-.06,-1.1)
  }
  group('all rooms in both directions')
  command('snap',0);frame()
  for(const n of [1,-1])for(let i=0;i<places.length;i++){command('next',n);frame()}
  command('unknown');frame()

  group('interior stairs')
  command('snap',17);frame()
  run(314,60,0,-1)
  run(306,60,0,1)
  run(34,30,1,0,true)
  run(32,60,0,-1)
  group('court door')
  command('snap',6)
  frame(0,0,0,false,Math.PI-destinations[6].yaw)
  run(148,60,0,-1)
  run(202,60,0,1)
  run(40,30)
  group('terrace door')
  command('snap',5)
  frame(0,0,0,false,-destinations[5].yaw)
  run(346,60,0,-1)
  run(302,60,0,1)

  for(const hz of [24,60,144]){
    group('rain court crossing @'+hz)
    const garden=places[18]
    command('snap',18)
    frame(0,0,0,false,-garden.yaw)
    run(Math.round(1.34*hz),hz,0,-1)
    command('stop')
    const left=run(3*hz,hz,-1,0,true)
    const right=run(3*hz,hz,1,0,true)
    if(left[0]>.64||right[0]<12||Math.abs(left[2]+8.55)>.12)throw Error('Obstructed rain court')
    command('stop')
    run(hz,hz,0,1,true)
  }
  group('retired actions')
  for(const key of ['ride','door','tripod','photo']){command(key);frame()}
  group('head motion switch on stairs')
  command('snap',17);frame()
  run(76,60,0,-1)
  run(168,60,0,-1,false,0,0,false)
  run(69,60,0,-1)
  run(281,60,0,1,false,0,0,false)
  group('takeover')
  command('tour');run(50,30)
  frame(1/30,0,0,false,.00001,0)
  frame(1/30,0,0,false,.00003,0)
  command('tour');run(20,60);command('tour');frame()
  command('tour');frame(.08,1,-1);command('stop');frame()
  for(const hz of [30,60,144]){
    group('82s tour @'+hz)
    command('tour')
    run(82*hz+4,hz)
  }
  write({end:true})
}

if(process.argv.includes('--trace'))await trace()
else await exportRoute()
