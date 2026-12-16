import { loungeWalkable,loungeSpot } from './lounge.js'
import { fitsHouse, insidePlan, shelterHeight, nextStorey, suiteIndex, suites, sill, jamb, entryHalf, pier } from './plan.js'
// Metres in a Y-up frame. u follows the front of the villa, v runs uphill
// toward the viewing terrace. The infinity edge follows the cliff's slant.
export const home = [5.59, 5.4, 14.03]
export const heading = Math.asin(.37)
export const eye = 1.7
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
export const threshold=18.60
export const doorway=6.2
export function enclosure(u,v) {
  const indoor=Math.max(clamp(.5+(v-threshold)*1.48),clamp(.5+(sill-v)*1.68),clamp(.5+(u-pier)*1.8))
  const overhang=clamp((v-16.79)*1.76)
  const court=clamp((-v-9.87)*1.55)
  const eave=clamp((u-14.34)*1.73)
  return {
    indoors:indoor,
    shelter:Math.max(indoor,court*.69,eave*.62,overhang*(.8+.2*indoor))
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
  if(v>=upper.end) return u>.65 && u<12
  if(v>=upper.start) return u>2.12 && u<8.50
  if(v>poolLength) return u>.4 && u<12.9
  if(v>=0) return lane(u,v)>.29 && u<12.9
  if(v>lower.end) return u>.17 && !(u<3.85 && v< -2.22)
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
  if(insidePlan(u,v))return 6+suiteIndex(u,v,floor)
  if(v>=threshold) return 5
  if(v>=upper.start) return 0
  if(v<lower.end) return 3
  if(inPool(u,v)) return 1
  return u>8.35 ? 4:2
}
