import { courtSolids } from './salon.js'

// Construction lines of the two storeys. Footprints are in metres, y up.
// The joint between the existing deck and the new rooms is the window sill.
export const sill=-11.352, jamb=9.075, entryHalf=1.025
export const pier=15.665, spine=21.73, east=23.51, south=18.58
export const north=-20.12, rise=3.48, base=.96
export const floorY=level=>base+rise*level
export const stair={left:18.52,right:20.9,bottom:-12.97,top:-18.35,n:20}
export const halls=[-11.352,-3.87,3.61,11.09,18.58]
export const centerOf=i=>(halls[i]+halls[i+1])*.5
export const suites=[
  {name:'雨庭会客厅',u:9.06,v:-12.29,floor:0,yaw:-.27,pitch:-.037},
  {name:'茗香茶室',u:5.49,v:-15.74,floor:0,yaw:.92,pitch:-.136},
  {name:'临海主卧',u:14.04,v:-15.34,floor:1,yaw:.94,pitch:-.112},
  {name:'岛台厨房',u:21.32,v:centerOf(0),floor:0,yaw:1.29,pitch:-.168},
  {name:'海景餐厅',u:21.34,v:centerOf(1),floor:0,yaw:1.25,pitch:-.088},
  {name:'藏书室',u:21.31,v:centerOf(2),floor:0,yaw:1.89,pitch:-.08},
  {name:'雨庭浴室',u:20.99,v:centerOf(3),floor:0,yaw:1.42,pitch:-.138},
  {name:'衣帽间',u:21.38,v:centerOf(0),floor:1,yaw:1.46,pitch:-.074},
  {name:'影音室',u:21.33,v:centerOf(1),floor:1,yaw:1.92,pitch:-.097},
  {name:'花园客卧',u:21.03,v:centerOf(2),floor:1,yaw:1.12,pitch:-.121},
  {name:'海风画室',u:21.31,v:centerOf(3),floor:1,yaw:1.378,pitch:-.118},
  {name:'天井楼梯',u:19.65,v:-12.16,floor:0,yaw:0,pitch:.25}
]
// The same footprints determine navigation clearance, soft contact shadows
// and the tested aisle through each room. Local z=0 is its doorway axis.
export const footprints=[
 [[15.82,20.84,-3.62,-2.86],[16.01,16.69,-2.84,1.8],[17.78,19.07,-1.73,1.22],[19.25,19.79,-1.38,1.03],[20.93,21.61,1.14,3.63]],
 [[17.45,19.01,-1.67,1.67],[16.82,17.41,-1.45,1.45],[19.1,19.75,-1.45,1.45],[17.87,18.6,-2.42,-1.72],[17.87,18.6,1.72,2.42],[16.06,20.75,3.06,3.62],[20.99,21.58,-3.61,-1.54]],
 [[15.93,21.45,3.23,3.63],[17.7,21.39,-3.61,-3.12],[16.54,17.63,-2.45,-1.36],[16.61,17.64,.68,1.73],[16.87,17.52,-.73,.01],[18.86,19.69,1.23,2.85],[19.75,20.52,1.58,2.27],[20.91,21.59,-3.12,-1.43]],
 [[16.53,17.57,-1.05,1.05],[18.08,20.75,2.92,3.58],[16.2,18.35,-3.58,-2.21],[18.88,20.35,-3.58,-2.95],[20.86,21.6,1.3,2.64],[18.17,18.63,.61,1.07]],
 [[16.01,21.57,-3.61,-2.95],[16.01,21.57,2.95,3.61],[17.92,19.02,-1.36,1.36],[16.41,17.04,-.95,.95],[20.91,21.59,-2.97,-1.18],[20.91,21.59,1.18,2.97]],
 [[15.99,21.51,3.1,3.63],[16.83,19.88,-1.51,-.45],[17.29,19.41,-.32,.94],[16.51,20.21,-3.6,-3.27],[16.02,16.56,-1.39,-.73],[20.98,21.61,1.6,3.2]],
 [[16.88,19.07,-3.42,-.98],[16.11,16.79,-3.38,-2.79],[19.18,19.86,-3.38,-2.79],[17.16,18.8,-.86,-.38],[20.92,21.6,-3.61,-1.21],[17.3,20.36,2.83,3.53],[18.27,19.09,2.08,2.78],[16.2,17.22,1.36,2.4]],
 [[16.44,17.18,-2.66,.08],[17.35,18.12,-1.89,-1.08],[19.45,20.76,1.15,2.02],[18.08,18.86,.45,1.21],[16.04,21.53,-3.61,-3.13],[16.12,19.15,2.99,3.6],[20.79,21.56,-2.95,-1.62]]
]
export const wingSolids=footprints.flatMap((set,i)=>set.map(([l,r,a,b])=>[i>>2,l,r,a+centerOf(i%4),b+centerOf(i%4)]))
export const solids=[...courtSolids,...wingSolids]
export const insidePlan=(u,v)=>v<sill||u>=pier
export const onStair=(u,v)=>u>stair.left && u<stair.right && v<stair.bottom && v>stair.top
export const shelterHeight=(u,v,level=0)=>{
  if(!onStair(u,v))return floorY(level)
  return base+Math.ceil((stair.bottom-v)/(stair.bottom-stair.top)*stair.n)*rise/stair.n
}
export function suiteIndex(x,z,floor=0){
  if(x<pier)return floor?2:x<6.215?1:0
  if(z<sill || x>spine)return 11
  const row=Math.min(3,halls.findIndex(h=>h>z)-1)
  return 3+4*floor+Math.max(0,row)
}
export function fitsFurniture(x,z,floor=0,r=.2){
  for(const [storey,a,b,c,d] of solids){
    if(storey!==floor||x<a-r||x>b+r||z<c-r||z>d+r)continue
    const dx=Math.max(a-x,x-b,0),dz=Math.max(c-z,z-d,0)
    if(dx*dx+dz*dz<r*r)return false
  }
  return true
}
export function fitsHouse(x,z,floor=0,entry=1){
  if(z<north+.224||z>south-.22||x>east-.21||x<(floor?6.526:.767))return false
  if(x<pier && z>sill-.26 && (floor||Math.abs(x-jamb)+.215>entry*entryHalf))return false
  if(z<sill){
    if((Math.abs(x-pier)<.31||(!floor&&Math.abs(x-6.215)<.365))&&Math.abs(z+15.85)>.782)return false
    if(x>pier&&z>sill-.297&&x<spine+.285)return false
    if(z>stair.top-.204&&z<stair.bottom+.204){
      if(Math.abs(x-stair.left)<.253||Math.abs(x-stair.right)<.253)return false
      if(x>stair.left&&x<stair.right){
        if(!floor&&z<stair.top-.001)return false
      }
    }
    // The guard on the upper landing closes only the low end of the void.
    if(floor&&z>=stair.bottom&&z<stair.bottom+.238&&x>stair.left-.23&&x<stair.right+.23)return false
    if(!floor&&z<stair.top&&z>stair.top-.26&&x>stair.left-.22&&x<stair.right+.22)return false
  }else{
    if(x<pier+.224)return false
    if(x<spine+.278){
      const i=Math.min(3,Math.max(0,halls.findIndex(v=>v>z)-1))
      if(z<halls[i]+.304||z>halls[i+1]-.304)return false
      if(x>spine-.26&&Math.abs(z-centerOf(i))>.668)return false
    }
  }
  return fitsFurniture(x,z,floor)
}

// Traversing the flight updates the storey only at an actual landing.
// A side rail closes both long edges on the two floors.
export function nextStorey(pos,x,z){
  const level=pos.floor||0
  if(pos.u>stair.left&&pos.u<stair.right&&x>stair.left&&x<stair.right){
    if(pos.v>stair.top&&pos.v<stair.bottom&&z<=stair.top)return 1
    if(pos.v<stair.bottom&&pos.v>stair.top&&z>=stair.bottom)return 0
  }
  return level
}
