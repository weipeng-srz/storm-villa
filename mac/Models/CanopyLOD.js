// Continuous geometric level of detail for the cliff canopy.
//
// The scene is baked before the camera exists, so the LOD field is resolved
// from the real viewing corridor: every route sample of the tour plus the
// named viewpoints. Each plant is scored by the largest projected leaf width
// it ever reaches along that corridor. Near plants keep their individual
// folded blades; distant plants fuse each spray into a geometric leaf
// cluster built from the same folded blades (never a camera-facing card).
//
// A hysteresis ladder decides between singles and clusters so a plant that
// sits near the threshold does not chatter as the viewer walks or zooms. The
// density inside the single-leaf tier is a continuous function of projected
// width and is thinned with a deterministic low-discrepancy sequence, so the
// canopy thins out continuously instead of stepping.
import {course} from '../Scene/motion.js'
import {spots, ground, eye} from '../Scene/layout.js'
import {clamp} from '../Scene/floraMesh.js'

const {hypot, tan, PI}=Math
// 1080p, vertical field of view 55.2 deg and the largest player zoom (1.26).
export const focal=540/Math.tan(55.2*PI/360)*1.26
// Characteristic leaf width of a full-detail spray, in metres.
export const leafWidth=.028

// The walking route, sampled densely, plus every named viewpoint.
export function corridor(step=.55){
  const pts=[]
  const add=(u,v)=>pts.push([u,ground(u,v)+eye,v])
  for(let i=0;i<course.length;i++){
    const [t,u,v]=course[i]
    add(u,v)
    if(i===course.length-1)continue
    const [t1,u1,v1]=course[i+1]
    const n=Math.max(1,Math.ceil(hypot(u1-u,v1-v)/step))
    for(let k=1;k<n;k++){
      const f=k/n
      add(u+(u1-u)*f,v+(v1-v)*f)
    }
  }
  for(const s of spots)add(s.u,s.v)
  return pts
}

export function distanceToCorridor(pts,x,y,z){
  let best=Infinity
  for(const p of pts){
    const dx=p[0]-x,dy=p[1]-y,dz=p[2]-z
    const d=dx*dx+dy*dy+dz*dz
    if(d<best)best=d
  }
  return Math.sqrt(best)
}

// Projected width in pixels of a `width` metre feature at `dist` metres.
export const projectedWidth=(width,dist)=>width*focal/Math.max(.6,dist)

// Hysteresis ladder: a coarse state enters the single-leaf tier only after
// the projected width clears `enter`, and leaves it only below `exit`.
export function lodLadder({enter=6.6,exit=4.7,initial=0}={}){
  let state=initial
  return {
    get state(){return state},
    step(px){
      if(state===1&&px<=exit)state=0
      else if(state===0&&px>=enter)state=1
      return state
    },
  }
}

// Continuous leaf density inside the single-leaf tier. 0.46 is the thinnest
// single-leaf coverage; it rises smoothly to 1 at `high`. `low` matches the
// ladder's `enter` threshold so the thinnest tier is the one a plant gets
// when it first enters single leaves (no 0 -> 0.73 density step at the seam).
export function leafDensity(px,{low=6.6,high=8.4,floor=.46}={}){
  const t=clamp((px-low)/(high-low))
  const s=t*t*(3-2*t)
  return floor+(1-floor)*s
}

// Deterministic, stable per-leaf threshold. The same leaf index always has
// the same rank, so raising the density only adds leaves.
export function hash01(i,salt){
  const v=Math.sin((i+1)*12.9898+salt*78.233)*43758.5453
  return v-Math.floor(v)
}
export const keepLeaf=(i,salt,density)=>hash01(i,salt)<density
// Preserve leaf area while thinning: fewer, slightly longer/wider blades.
export const areaScale=density=>1/Math.sqrt(Math.max(.3,density))

// Resolve the LOD state of one plant. `ladder` is shared by a planting row so
// the hysteresis runs along the row instead of resetting per plant.
export function plantLOD(pts,x,y,z,{width=leafWidth,ladder,low=6.6,high=8.4,floor=.46}={}){
  const dist=distanceToCorridor(pts,x,y,z)
  const px=projectedWidth(width,dist)
  const tier=ladder?ladder.step(px):(px>=6.6?1:0)
  const density=tier===1?leafDensity(px,{low,high,floor}):0
  return {dist,px,tier,density}
}
