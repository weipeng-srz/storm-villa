import { clamp, eye, ground, inPool, move, spots, threshold, doorway } from './layout.js'

import { stair,base,rise } from './plan.js'
// A timed walk through the same connected surfaces and door used for
// manual control. The camera can be taken over anywhere on the route.
export const course=[
  [0,spots[5].u,spots[5].v,spots[5].yaw,spots[5].pitch],
  [1.6,5.96,23.53,.295,.0],
  [4.3,6.21,20.40,.061,-.012],
  [7.3,6.18,17.23,.169,-.023],
  [10.1,5.59,14.03,spots[0].yaw,0],
  [11.8,5.59,14.03,.422,-.026],
  [14.3,5.32,11.92,.437,-.125],
  [17.5,4.94,8.96,.469,-.228],
  [20,4.52,7.18,.391,-.419],
  [23,3.95,4.51,.823,-.102],
  [25.9,3.09,1.81,.956,-.078],
  [29,2.01,-.65,1.476,-.016],
  [30.4,1.79,-.78,1.536,-.026],
  [34.6,3.25,-.96,-.844,.064],
  [36.9,5.18,-1.95,-.383,.056],
  [40.6,5.61,-5.59,.045,-.006],
  [43.5,8.65,-5.71,1.06,-.15],
  [45.8,9.25,-5.52,1.23,-.124],
  [49.8,6.68,-5.57,2.678,-.032],
  [51.3,5.63,-5.41,3.158,-.024],
  [54.7,5.6,-2.11,3.764,.008],
  [58.8,9.91,-.46,4.458,.109],
  [62.7,11.09,3.54,3.885,.179],
  [65.9,10.87,6.81,2.895,.039],
  [69.3,7.63,8.61,2.195,-.02],
  [71.6,7.04,9.48,2.91,.268],
  [75.3,6.15,12.36,3.037,.165],
  [77.8,5.59,14.03,2.34,.025],
  [82,spots[0].u,spots[0].v,spots[0].yaw,0]
]
export const duration=course[course.length-1][0]
function slope(i,k){
  if(!i||i===course.length-1)return 0
  const l=course[i-1],m=course[i],r=course[i+1]
  const a=(m[k]-l[k])/(m[0]-l[0]),b=(r[k]-m[k])/(r[0]-m[0])
  return a*b>0?2*a*b/(a+b):0
}
export function atTime(t) {
  t=clamp(t,0,duration)
  let i=0
  while(i<course.length-2&&course[i+1][0]<t)i++
  const l=course[i],r=course[i+1]
  const d=r[0]-l[0],f=(t-l[0])/d
  const interp=k=>l[k]+(r[k]-l[k])*f*f*(3-2*f)+d*f*(1-f)*((1-f)*slope(i,k)-f*slope(i+1,k))
  return {u:interp(1),v:interp(2),yaw:interp(3),pitch:interp(4)}
}

export function doorState(jamb=doorway,sill=threshold){
  let opening=false,travel=0
  return function tick(pos,dt,onChange){
    const dx=Math.abs(pos.u-jamb),dz=Math.abs(pos.v-sill)
    const ready=!pos.floor && dx<(opening?2.22:1.6) && dz<(opening?2.27:1.8)
    if(ready!==opening){
      opening=ready
      onChange?.(opening)
    }
    travel=clamp(travel+dt*(opening?1.8:-1.13))
    return travel*travel*(3-2*travel)
  }
}

// Average sole height longitudinally over a human foot. Collisions still
// follow actual steps, while the eyes rise smoothly instead of snapping.
export function stance(u,v,floor=0){
  const x=ground(u,v,floor)
  if(u>15||v< -11.3){
    if(u>stair.left&&u<stair.right&&v<stair.bottom&&v>stair.top){
      const progress=(stair.bottom-v)/(stair.bottom-stair.top)
      return base+rise*clamp(progress+.5/stair.n)
    }
    return x
  }
  if((v>8.76&&v<13.67)||(v< -2.67&&v> -5.21)){
    return (2*x+ground(u,v-.126)+ground(u,v+.126)+ground(u,v-.06)+ground(u,v+.06))/6
  }
  return x
}
export class Walker{
  constructor(pos,reduced=false){
    this.reduced=reduced
    this.reset(pos)
  }
  stop(){
    this.vx=this.vz=0
    this.amplitude=0
  }
  reset(pos){
    this.stop()
    this.phase=0
    this.floorY=pos.y-eye
    this.step=this.wash=0
    pos.roll=0
  }
  tick(pos,dt,stick,door,guide=null,entry=1){
    const {x,z,fast}=stick
    const beforeWater=inPool(pos.u,pos.v)
    const referenceSpeed=fast?4.30:2.16
    const speed=referenceSpeed*(beforeWater?.62:1)/Math.max(1,Math.hypot(x,z))
    const c=Math.cos(pos.yaw),s=Math.sin(pos.yaw)
    const weight=1-Math.exp(-dt*(x||z?12.8:21.4))
    this.vx+=((c*x+s*z)*speed-this.vx)*weight
    this.vz+=((c*z-s*x)*speed-this.vz)*weight
    const u=pos.u,v=pos.v
    if(guide){
      move(pos,guide.u-u,guide.v-v,door,entry)
      pos.yaw=guide.yaw
      pos.pitch=guide.pitch
    }else if(Math.abs(this.vx)+Math.abs(this.vz)>.003){
      move(pos,this.vx*dt,this.vz*dt,door,entry)
    }
    const distance=Math.hypot(pos.u-u,pos.v-v)
    const wet=inPool(pos.u,pos.v)
    const pace=dt>0?distance/dt:0
    this.step+=distance
    if(wet)this.wash+=distance
    else this.wash=0
    const length=wet?.615:pace>2.72?.97:.74
    const foot=this.step>=length
    const splash=wet&&(this.wash>.37||!beforeWater)
    if(foot)this.step%=length
    if(splash)this.wash%=.37
    this.phase+=Math.PI*distance/length
    const target=this.reduced?0:Math.min(1.22,pace/1.9)*(guide?.47:1)*(wet?.52:1)
    this.amplitude+=(target-this.amplitude)*(1-Math.exp(-dt*9.4))
    const offset=-.016*Math.cos(this.phase*2)*this.amplitude
    this.floorY+=(stance(pos.u,pos.v,pos.floor)-this.floorY)*(1-Math.exp(-dt*13.8))
    pos.y=eye+this.floorY+offset
    pos.roll=.00191*Math.sin(this.phase)*this.amplitude
    return {distance,wet,pace,foot,splash}
  }
}
