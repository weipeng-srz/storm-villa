// Test-only reference. The shared building and timed route supply geometry
// and controls, while walking follows the independent native floor plan.
import {accessible,ground,clamp,place,eye,enclosure,inPool,upper,lower,poolLength,bank,edge} from '../Scene/layout.js'
import {jamb,sill,pier,south,nextStorey,insidePlan,stair,base,rise} from '../Scene/plan.js'
import {atTime,duration,doorState} from '../Scene/motion.js'
import {gymPlan} from '../Models/GymPlan.js'

function canStand(u,v,door,floor,entry){
  if(!floor||u<pier||v<=south-.22)return accessible(u,v,door,floor,entry)
  const room=gymPlan,r=.21
  if(u<room.left+r||u>room.right-r||v>room.front-r)return false
  if(v<room.back+r){
    const x=Math.max(0,Math.min(u-room.openingLeft,room.openingRight-u))
    const z=Math.max(0,south-v,v-room.back)
    if(Math.hypot(x/r,z/(v<south?.22:r))<1)return false
  }
  return !room.solids.some(([a,b,c,d])=>
    Math.hypot(Math.max(0,a-u,u-b),Math.max(0,c-v,v-d))<.2)
}

function move(pos,du,dv,door,entry){
  const steps=Math.ceil(Math.hypot(du,dv)/.07)
  function go(u,v){
    const floor=nextStorey(pos,u,v)
    if(!canStand(u,v,door,floor,entry))return
    if(Math.abs(ground(u,v,floor)-ground(pos.u,pos.v,pos.floor))>=.27)return
    Object.assign(pos,{u,v,floor})
  }
  for(let i=0;i<steps;i++){
    if(du)go(pos.u+du/steps,pos.v)
    if(dv)go(pos.u,pos.v+dv/steps)
  }
}

function ramp(progress,n,rise){
  const t=clamp(progress*n+.5,-.5,n+.5)
  if(t<.5)return .5*(t+.5)**2*rise/n
  if(t>n-.5)return rise-.5*(n+.5-t)**2*rise/n
  return t*rise/n
}

function stance({u,v,floor}){
  if(insidePlan(u,v)){
    if(u>stair.left&&u<stair.right&&v>stair.top&&(v<stair.bottom||!floor)){
      return base+ramp((stair.bottom-v)/(stair.bottom-stair.top),stair.n,rise)
    }
  }else if(v>=-.1&&v<=poolLength+.1){
    const d=Math.min(edge-(u+bank*v),poolLength-v,v)
    const step=clamp(Math.floor((d+.1)/.325),0,6)
    const mix=clamp((d-.325*step+.1)/.2)
    const depth=.19*Math.min(6,step+mix*mix*(3-2*mix))
    return (v>poolLength?ramp((v-upper.start)/(upper.end-upper.start),upper.n,upper.rise):0)-depth
  }else if(v>poolLength&&v<upper.end){
    return ramp((v-upper.start)/(upper.end-upper.start),upper.n,upper.rise)
  }else if(v<0&&v>lower.start){
    return ramp((lower.end-v)/(lower.end-lower.start),lower.n,lower.rise)
  }
  return ground(u,v,floor)
}

export function reference(choices){
  let point=0,tour=null,zoom=1,events=0,footPace=0
  const p={}
  const main=doorState(jamb,sill),deck=doorState()
  const moved=open=>{events|=open?16:32}
  let vx,vz,amplitude,phase,step,wash,support,floorY
  function stop(){vx=vz=amplitude=0}
  function reset(id){
    tour=null
    point=(id%choices.length+choices.length)%choices.length
    const s=choices[point]
    Object.assign(p,s,{y:eye+ground(s.u,s.v,s.floor),zoom:1,roll:0})
    zoom=1
    stop()
    phase=step=wash=0
    floorY=support=p.y-eye
  }
  reset(0)
  function control(key,extra){
    if(key==='goto'||key==='snap'){reset(extra);return true}
    if(key==='tour'){
      if(tour==null){reset(5);tour=0}else tour=null
      return true
    }
    if(key==='stop'){tour=null;stop();return true}
    if(key==='next'){reset(point+extra);return true}
    if(key==='zoom'){zoom=clamp(zoom*Math.exp(extra*.004),.48,1.26);return true}
    return false
  }
  function walk(dt,x,z,fast,guide,door,entry,bob){
    const {u,v}=p,wasWet=inPool(u,v)
    const speed=(fast?4.30:1.50)*(wasWet?.62:1)/Math.max(1,Math.hypot(x,z))
    const c=Math.cos(p.yaw),s=Math.sin(p.yaw),rate=x||z?12.8:21.4
    const tx=(c*x+s*z)*speed,tz=(c*z-s*x)*speed
    const weight=-Math.expm1(-dt*rate),ax=(tx-vx)*weight,az=(tz-vz)*weight
    vx+=ax;vz+=az
    if(guide){
      move(p,guide.u-u,guide.v-v,door,entry)
      p.yaw=guide.yaw;p.pitch=guide.pitch
    }else if(Math.abs(vx)+Math.abs(vz)>.003){
      move(p,tx*dt-ax/rate,tz*dt-az/rate,door,entry)
    }
    const distance=Math.hypot(p.u-u,p.v-v),wet=inPool(p.u,p.v)
    const pace=dt>0?distance/dt:0,length=wet?.615:pace>2.72?.97:.74
    step+=distance
    wash=wet?wash+distance:0
    if(step>=length){step%=length;events|=wet?2:1;footPace=pace}
    if(wet&&(wash>.37||!wasWet)){wash%=.37;events|=64}
    phase+=Math.PI*distance/length
    const target=Math.min(1.22,pace/1.9)*(guide?.47:1)*(wet?.52:1)
    amplitude=bob?amplitude+(target-amplitude)*(1-Math.exp(-dt*9.4)):0
    if(dt>0){
      const h=stance(p),k=dt*18,blend=-Math.expm1(-k)
      floorY+=(support-floorY)*blend+(h-support)*(1-blend/k)
      support=h
    }
    p.y=eye+floorY-.004*Math.cos(phase*2)*amplitude
    p.roll=.0004*Math.sin(phase)*amplitude
    if(distance>0)point=p.floor===1&&p.v>=gymPlan.back?19:place(p.u,p.v,p.floor)
  }
  function advance(dt,x,z,fast,pan,tilt,bob=true){
    if(x||z||Math.abs(pan)+Math.abs(tilt)>.00002)tour=null
    p.yaw+=pan*p.zoom
    p.pitch=clamp(p.pitch+tilt*p.zoom,-1.495,1.464)
    p.zoom+=(zoom-p.zoom)*(1-Math.exp(-dt*17))
    let door=0,entry=0
    const steps=Math.max(1,Math.ceil(dt*90)),delta=dt/steps
    for(let j=0;j<steps;j++){
      entry=main(p,delta,moved);door=deck(p,delta,moved)
      const guide=tour==null?null:atTime(tour+=delta)
      walk(delta,x,z,fast,guide,door,entry,bob)
      if(tour!=null&&tour>=duration)tour=null
    }
    const en=enclosure(p.u,p.v)
    const result=[p.u,p.y,p.v,p.yaw,p.pitch,p.roll,p.zoom,point,door,entry,
      en.indoors,en.shelter,events,footPace,Number(tour!=null),p.floor]
    events=0
    return result
  }
  return {control,advance}
}
