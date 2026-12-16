import { loungeWalkable,loungeSpot } from './lounge.js'
import { fitsHouse, insidePlan, shelterHeight, nextStorey, suiteIndex, suites, sill, jamb, entryHalf, pier,
  gymPlan, onGardenView, eyeHeight, threshold, doorway } from './plan.js'
export { threshold, doorway }
// Metres in a Y-up frame. u follows the front of the villa, v runs uphill
// toward the viewing terrace. The infinity edge follows the cliff's slant.
export const home = [5.59, 5.4, 14.03]
export const heading = Math.asin(.37)
export const eye = eyeHeight
export const bank = .49
export const edge = 8.25
export const poolLength = 8.76
export const lane = (u,v) => u + bank*v
export const inPool = (u,v) => v>=0 && v<=poolLength && lane(u,v)>=0 && lane(u,v)<=edge
export const clamp = (x,lo=0,hi=1) => Math.max(lo, Math.min(hi,x))
export const upper = {start:8.96,end:13.5,n:21,rise:3.7}
export const lower = {start:-4.98,end:-2.92,n:6,rise:.96}
export const spots = [
  {name:'观景露台', u:home[0], v:home[2], yaw:heading, pitch:0},
  {name:'无边泳池', u:4.52, v:5.18, yaw:.62, pitch:-.037},
  {name:'临海步道', u:.7, v:-.63, yaw:1.52, pitch:-.064},
  {name:'临海雨庭', u:7.42, v:-5.493, yaw:.855, pitch:-.093},
  {name:'棕榈花园', u:10.96, v:7.36, yaw:-.325, pitch:.099},
  loungeSpot,
]
export const destinations=[...spots,...suites]
export function ground(u,v,floor=0) {
  if(insidePlan(u,v))return shelterHeight(u,v,floor)
  if(inPool(u,v)){
    const fromCoping=Math.min(edge-lane(u,v),poolLength-v,v)
    return -Math.min(1.14,.19*(1+Math.floor(fromCoping/.325)))
  }
  if(v>upper.start) return upper.rise/upper.n*Math.ceil(clamp((v-upper.start)/(upper.end-upper.start))*upper.n)
  if(v<lower.end) return lower.rise/lower.n*Math.ceil(clamp((lower.end-v)/(lower.end-lower.start))*lower.n)
  return 0
}
// Connected outdoor footprint. Planter rims and cliff edges are solid.
export function enclosure(u,v) {
  const indoor=Math.max(clamp(.5+(v-threshold)*1.48),clamp(.5+(sill-v)*1.68),clamp(.5+(u-pier)*1.8))
  // The planted light well between the upper lounge and the gym is open to
  // the sky. Neither room encloses it and the lounge roof does not cover it.
  const well=clamp((u-12.70)*3.4)*clamp((15.58-u)*3.4)*clamp((v-18.74)*3.4)*clamp((26.04-v)*3.4)
  const overhang=clamp((v-16.79)*1.76)*(1-well)
  const court=clamp((-v-9.87)*1.55)
  // The upper rain-court eave projects 47 cm beyond the lower flashing and
  // shelters x in [4.06,14.82] back to z=-9.59. Its ramp matches the court's
  // so the two eaves meet without a step.
  const upper=clamp((u-4.06)*1.8)*clamp((14.82-u)*1.8)*clamp((-v-9.59)*1.55)
  const eave=clamp((u-14.34)*1.73)
  // Under the gym's west eave the light well is roofed though still outdoors.
  const gymEave=clamp((u-14.88)*3.4)*well*.62
  const inside=indoor*(1-well)
  return {
    indoors:inside,
    shelter:Math.max(inside,court*.69,eave*.62,upper*.69,overhang*(.8+.2*inside),gymEave)
  }
}
export function accessible(u,v,door=1,floor=0,entry=1) {
  if(insidePlan(u,v))return fitsHouse(u,v,floor,entry)
  if(floor)return false
  if(v>25.42)return false
  if(Math.abs(v-threshold)<.25 && Math.abs(u-doorway)+.22>door*1.25)return false
  if(v>=threshold) return u>.65 && u<12 && loungeWalkable(u,v)
  if(v< -10.48 && (Math.abs(u-jamb)>.805 || (v<sill+.245&&Math.abs(u-jamb)+.215>entry*entryHalf)))return false
  if(u>14.9)return false
  // The terrace's tall east piers stand at u=.56 and u=12.0, the low coping
  // walls at .35 and 12.05. A 0.2 m body radius keeps the camera (and its
  // 3.5 cm near plane) clear of both.
  if(v>=upper.end) return u>.76 && u<11.80
  if(v>=upper.start) return u>2.12 && u<8.50
  if(v>poolLength) return u>.4 && u<12.9
  if(v>=0) return lane(u,v)>.29 && u<12.9
  // Left planter + coping runs to u=4.062 and v=-2.536, the right one starts
  // at u=7.028 and its coping ends at v=-2.866. Keep the walking radius out.
  if(v>lower.end) return u>.17 && !(u<4.262 && v< -2.22) && !(u>6.828 && v< -2.666)
  if(v>lower.start) return u>4.27 && u<6.83
  if(u<.57 || (v>-5.35 && (u<4.27 || u>6.83))) return false
  return true
}
export function move(pos,du,dv,door=1,entry=1) {
  const steps=Math.ceil(Math.hypot(du,dv)/.07)
  for(let i=0;i<steps;i++){
    const go=(u,v)=>{
      const level=nextStorey(pos,u,v)
      if(!accessible(u,v,door,level,entry))return
      if(Math.abs(ground(u,v,level)-ground(pos.u,pos.v,pos.floor))>=.27)return
      if(pos.floor!==undefined||level)pos.floor=level
      pos.u=u
      pos.v=v
    }
    if(du)go(pos.u+du/steps,pos.v)
    if(dv)go(pos.u,pos.v+dv/steps)
  }
}
export function place(u,v,floor=0) {
  if(insidePlan(u,v)){
    // The gym is the fifth bay of the upper gallery, past the old south wall.
    if(floor && v>=gymPlan.back) return 19
    return 6+suiteIndex(u,v,floor)
  }
  if(v>=threshold) return 5
  if(v>=upper.start) return 0
  // "雨庭兰影" keeps its own standing spot in the lower rain court.
  if(v<lower.end) return onGardenView(u,v) ? 18:3
  if(inPool(u,v)) return 1
  return u>8.35 ? 4:2
}
