import { courtSolids } from './salon.js'
import { gymPlan } from '../Models/GymPlan.js'

// Construction lines of the two storeys. Footprints are in metres, y up.
// The joint between the existing deck and the new rooms is the window sill.
export const sill=-11.352, jamb=9.075, entryHalf=1.025
export const pier=15.665, spine=21.73, east=23.51, south=18.58
export const north=-20.12, rise=3.48, base=.96
export const eyeHeight=1.7
// Terrace sliding door plane and centre. layout.js re-exports both.
export const threshold=18.6, doorway=6.2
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
// The two entries marked "dead corner" reach the wall so the collision model
// no longer leaves an isolated pocket: the bath wardrobe runs to the south
// wall past the vanity, and the guest bedside table reaches the west wall.
export const footprints=[
  [[15.82,20.84,-3.62,-2.86],[16.01,16.69,-2.84,1.8],[17.78,19.07,-1.73,1.22],[19.25,19.79,-1.38,1.03],[20.93,21.61,1.14,3.63]],
  [[17.45,19.01,-1.67,1.67],[16.82,17.41,-1.45,1.45],[19.1,19.75,-1.45,1.45],[17.87,18.6,-2.42,-1.72],[17.87,18.6,1.72,2.42],[16.06,20.75,3.06,3.62],[20.99,21.58,-3.61,-1.54]],
  [[15.93,21.45,3.23,3.63],[17.7,21.39,-3.61,-3.12],[16.54,17.63,-2.45,-1.36],[16.61,17.64,.68,1.73],[16.87,17.52,-.73,.01],[18.86,19.69,1.23,2.85],[19.75,20.52,1.58,2.27],[20.91,21.59,-3.12,-1.43]],
  [[16.53,17.57,-1.05,1.05],[18.08,20.75,2.92,3.58],[16.2,18.35,-3.58,-2.21],[18.88,20.35,-3.58,-2.95],[20.86,21.6,1.3,3.58],[18.17,18.63,.61,1.07]],
  [[16.01,21.57,-3.61,-2.95],[16.01,21.57,2.95,3.61],[17.92,19.02,-1.36,1.36],[16.41,17.04,-.95,.95],[20.91,21.59,-2.97,-1.18],[20.91,21.59,1.18,2.97]],
  [[15.99,21.51,3.1,3.63],[16.83,19.88,-1.51,-.45],[17.29,19.41,-.32,.94],[16.51,20.21,-3.6,-3.27],[16.02,16.56,-1.39,-.73],[20.98,21.61,1.6,3.2]],
  [[16.88,19.07,-3.42,-.98],[15.88,16.79,-3.38,-2.79],[19.18,19.86,-3.38,-2.79],[17.16,18.8,-.86,-.38],[20.92,21.6,-3.61,-1.21],[17.3,20.36,2.83,3.53],[18.27,19.09,2.08,2.78],[16.2,17.22,1.36,2.4]],
  [[16.44,17.18,-2.66,.08],[17.35,18.12,-1.89,-1.08],[19.45,20.76,1.15,2.02],[18.08,18.86,.45,1.21],[16.04,21.53,-3.61,-3.13],[16.12,19.15,2.99,3.6],[20.79,21.56,-2.95,-1.62]]
]
export const wingSolids=footprints.flatMap((set,i)=>set.map(([l,r,a,b])=>[i>>2,l,r,a+centerOf(i%4),b+centerOf(i%4)]))
// Navigation adds the 0.2 m body radius to these boxes. The gym equipment is
// appended with its storey so fitsFurniture() is the complete collision list;
// export-paths still adds gymPlan.solids itself, keeping route.plan.solids the
// same 103 obstacles as before.
export { gymPlan }
export const gymSolids=gymPlan.solids.map(([left,right,back,front])=>[gymPlan.place.floor,left,right,back,front])
export const solids=[...courtSolids,...wingSolids]
const furniture=[...solids,...gymSolids]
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
// A round 0.21 m footprint passes through the 1.5 m gym doorway and cannot cut
// through either jamb; the longitudinal axis is 0.22 m at the threshold. This
// is the same test as Navigation.swift's Route.Gym.fits.
export function fitsGym(x,z){
  const r=.21,{left,right,back,front,openingLeft,openingRight}=gymPlan
  if(x<left+r||x>right-r||z>front-r)return false
  if(z>=back+r)return true
  const dx=Math.max(0,Math.min(x-openingLeft,openingRight-x))
  const dz=Math.max(0,south-z,z-back)
  const longitudinal=z<south?.22:r
  return dx*dx/(r*r)+dz*dz/(longitudinal*longitudinal)>=1
}
export function fitsFurniture(x,z,floor=0,r=.2){
  for(const [storey,a,b,c,d] of furniture){
    if(storey!==floor||x<a-r||x>b+r||z<c-r||z>d+r)continue
    const dx=Math.max(a-x,x-b,0),dz=Math.max(c-z,z-d,0)
    if(dx*dx+dz*dz<r*r)return false
  }
  return true
}
export function fitsHouse(x,z,floor=0,entry=1){
  if(z>south-.22){
    // The gym bay continues the upper gallery past the old south wall.
    if(!floor||!fitsGym(x,z))return false
    return fitsFurniture(x,z,floor)
  }
  if(z<north+.224||x>east-.21||x<(floor?6.526:.767))return false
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

// The eighteenth viewpoint "雨庭兰影" is a real spot on the lower rain-court
// paving, not only a camera preset: a 1.2 m radius around it keeps its own
// place id while walking. The guided tour comes no closer than 1.656 m, so the
// six-stop tour and the walk-location tests keep their old ids.
export const gardenView={u:10.46,v:-6.65,r:1.2}
export const onGardenView=(u,v)=>Math.hypot(u-gardenView.u,v-gardenView.v)<=gardenView.r

// ---------------------------------------------------------------------------
// 023 — rooms and openings for main-view filtering.
//
// The raster camera pass may draw a room only when it is the camera's own
// room or is reached from it through an opening that is visible in the view
// frustum. Everything else is left to the complete scene in the acceleration
// structures. Three rules make the filter safe:
//   * glass is see-through here. Both sliding doors are glazed leaves, so a
//     closed or half-open leaf never hides the court or lounge behind it; the
//     door opening values are for the transmission/reflection ray paths, which
//     still trace the whole scene (the "separate" glass/mirror judgement);
//   * a room is kept when any opening on the path from the camera is in view,
//     including a conservative sightline check through the earlier openings,
//     so a visible room is never dropped and furniture cannot pop in;
//   * unknown or shared batches (structure, doors, glazing, vegetation, water)
//     carry no room and are always drawn.
// ---------------------------------------------------------------------------
export const houseRooms=[
  {id:'outdoor',name:'室外',place:null,floor:null,cells:[]},
  {id:'tea',name:'茗香茶室',place:7,floor:0,cells:[[.767,.96,-20.12, 6.215,3.97,-11.352]]},
  {id:'living',name:'雨庭会客厅',place:6,floor:0,cells:[[6.215,.96,-20.12, 15.665,3.97,-11.352]]},
  {id:'master',name:'临海主卧',place:8,floor:1,cells:[[6.526,4.44,-20.12, 15.665,7.45,-11.352]]},
  // Stair hall, both landings and the long gallery corridor.
  {id:'gallery',name:'天井楼梯',place:17,floor:null,cells:[[15.665,.96,-20.12, 23.51,7.45,-11.352],[21.73,.96,-11.352, 23.51,7.45,18.58]]},
  {id:'kitchen',name:'岛台厨房',place:9,floor:0,cells:[[15.665,.96,-11.352, 21.73,3.97,-3.87]]},
  {id:'dining',name:'海景餐厅',place:10,floor:0,cells:[[15.665,.96,-3.87, 21.73,3.97,3.61]]},
  {id:'library',name:'藏书室',place:11,floor:0,cells:[[15.665,.96,3.61, 21.73,3.97,11.09]]},
  {id:'bath',name:'雨庭浴室',place:12,floor:0,cells:[[15.665,.96,11.09, 21.73,3.97,18.58]]},
  {id:'dressing',name:'衣帽间',place:13,floor:1,cells:[[15.665,4.44,-11.352, 21.73,7.45,-3.87]]},
  {id:'cinema',name:'影音室',place:14,floor:1,cells:[[15.665,4.44,-3.87, 21.73,7.45,3.61]]},
  {id:'guest',name:'花园客卧',place:15,floor:1,cells:[[15.665,4.44,3.61, 21.73,7.45,11.09]]},
  {id:'studio',name:'海风画室',place:16,floor:1,cells:[[15.665,4.44,11.09, 21.73,7.45,18.58]]},
  {id:'gym',name:'海景健身房',place:19,floor:1,cells:[[15.665,4.44,18.58, 23.51,7.45,26.02]]},
  {id:'lounge',name:'听雨客厅',place:5,floor:1,cells:[[.05,3.7,18.6, 12.67,7.25,26.08]]}
]
// Openings are axis-aligned rectangles: axis 'u' is the plane x=at with the
// opening spanning z in [lo,hi]; axis 'v' is the plane z=at spanning x.
// kind 'glass' is always see-through for the raster view; 'arch' is an open
// doorway; 'door' would consult the state (none of the current doors is
// opaque). The two sliding doors are glazed leaves inside the glass spans.
export const houseOpenings=[
  // Court south wall at the sill: floor-0 glazing, ceiling-height suite glass.
  {id:'court.glass.tea',a:'tea',b:'outdoor',axis:'v',at:sill,lo:2.48,hi:6.04,y:[.97,3.963],kind:'glass'},
  {id:'court.glass.living',a:'living',b:'outdoor',axis:'v',at:sill,lo:6.39,hi:15.11,y:[.97,3.963],kind:'glass'},
  {id:'suite.glass',a:'master',b:'outdoor',axis:'v',at:sill,lo:6.25,hi:15.09,y:[4.5,7.45],kind:'glass'},
  // Sea-facing lounge: fixed glass either side of the glazed sliding leaves.
  {id:'terrace.glass',a:'lounge',b:'outdoor',axis:'v',at:threshold,lo:.54,hi:12.1,y:[3.72,7.12],kind:'glass'},
  // A glass bay for every wing room, both storeys.
  {id:'bay.kitchen',a:'kitchen',b:'outdoor',axis:'u',at:pier,lo:halls[0],hi:halls[1],y:[.96,3.96],kind:'glass'},
  {id:'bay.dining',a:'dining',b:'outdoor',axis:'u',at:pier,lo:halls[1],hi:halls[2],y:[.96,3.96],kind:'glass'},
  {id:'bay.library',a:'library',b:'outdoor',axis:'u',at:pier,lo:halls[2],hi:halls[3],y:[.96,3.96],kind:'glass'},
  {id:'bay.bath',a:'bath',b:'outdoor',axis:'u',at:pier,lo:halls[3],hi:halls[4],y:[.96,3.96],kind:'glass'},
  {id:'bay.dressing',a:'dressing',b:'outdoor',axis:'u',at:pier,lo:halls[0],hi:halls[1],y:[4.44,7.44],kind:'glass'},
  {id:'bay.cinema',a:'cinema',b:'outdoor',axis:'u',at:pier,lo:halls[1],hi:halls[2],y:[4.44,7.44],kind:'glass'},
  {id:'bay.guest',a:'guest',b:'outdoor',axis:'u',at:pier,lo:halls[2],hi:halls[3],y:[4.44,7.44],kind:'glass'},
  {id:'bay.studio',a:'studio',b:'outdoor',axis:'u',at:pier,lo:halls[3],hi:halls[4],y:[4.44,7.44],kind:'glass'},
  // Gym: glass west wall to its courtyard and glass north wall to the sea.
  {id:'gym.west',a:'gym',b:'outdoor',axis:'u',at:pier,lo:gymPlan.back,hi:gymPlan.front,y:[4.461,7.419],kind:'glass'},
  {id:'gym.north',a:'gym',b:'outdoor',axis:'v',at:gymPlan.front,lo:gymPlan.left,hi:gymPlan.right,y:[4.461,7.419],kind:'glass'},
  // Interior doorways: 2.02 m tea arch and gallery doors, 1.8 m wing doors.
  {id:'tea.arch',a:'tea',b:'living',axis:'u',at:6.215,lo:-16.86,hi:-14.84,y:[.96,3.51],kind:'arch'},
  {id:'living.gallery',a:'living',b:'gallery',axis:'u',at:pier,lo:-16.86,hi:-14.84,y:[.96,3.51],kind:'arch'},
  {id:'master.gallery',a:'master',b:'gallery',axis:'u',at:pier,lo:-16.86,hi:-14.84,y:[4.44,6.99],kind:'arch'},
  {id:'kitchen.gallery',a:'kitchen',b:'gallery',axis:'u',at:spine,lo:centerOf(0)-.9,hi:centerOf(0)+.9,y:[.96,3.51],kind:'arch'},
  {id:'dining.gallery',a:'dining',b:'gallery',axis:'u',at:spine,lo:centerOf(1)-.9,hi:centerOf(1)+.9,y:[.96,3.51],kind:'arch'},
  {id:'library.gallery',a:'library',b:'gallery',axis:'u',at:spine,lo:centerOf(2)-.9,hi:centerOf(2)+.9,y:[.96,3.51],kind:'arch'},
  {id:'bath.gallery',a:'bath',b:'gallery',axis:'u',at:spine,lo:centerOf(3)-.9,hi:centerOf(3)+.9,y:[.96,3.51],kind:'arch'},
  {id:'dressing.gallery',a:'dressing',b:'gallery',axis:'u',at:spine,lo:centerOf(0)-.9,hi:centerOf(0)+.9,y:[4.44,6.99],kind:'arch'},
  {id:'cinema.gallery',a:'cinema',b:'gallery',axis:'u',at:spine,lo:centerOf(1)-.9,hi:centerOf(1)+.9,y:[4.44,6.99],kind:'arch'},
  {id:'guest.gallery',a:'guest',b:'gallery',axis:'u',at:spine,lo:centerOf(2)-.9,hi:centerOf(2)+.9,y:[4.44,6.99],kind:'arch'},
  {id:'studio.gallery',a:'studio',b:'gallery',axis:'u',at:spine,lo:centerOf(3)-.9,hi:centerOf(3)+.9,y:[4.44,6.99],kind:'arch'},
  {id:'gym.arch',a:'gym',b:'gallery',axis:'v',at:gymPlan.back-.2,lo:gymPlan.openingLeft,hi:gymPlan.openingRight,y:[4.44,6.99],kind:'arch'}
]
// Sliding door data for the glass/mirror path. `open` is the clear width in
// metres; the leaves themselves are glazed, so this never gates the raster
// room filter (see houseOpenings). Terrace uses Player state.entry.x,
// court uses Player state.entry.y.
export const houseDoors=[
  {id:'door',name:'Terrace sliding door',state:'door',axis:'v',at:threshold,center:doorway,half:1.25,leaf:1.25,y:[3.733,7.079],glazing:true,opening:'terrace.glass'},
  {id:'entry',name:'Court sliding door',state:'entry',axis:'v',at:sill,center:jamb,half:entryHalf,leaf:entryHalf,y:[.969,3.906],glazing:true,opening:'court.glass.living'}
]

export function roomAt(u,y,v){
  for(const room of houseRooms){
    for(const [u0,y0,v0,u1,y1,v1] of room.cells)
      if(u>=u0&&u<u1&&y>=y0&&y<y1&&v>=v0&&v<v1)return room.id
  }
  return 'outdoor'
}
export const roomIndex=id=>houseRooms.findIndex(r=>r.id===id)

// Render batch name -> room. Shared structure (masonry, gallery shell, slate),
// moving door leaves, glazing, vegetation and water return null and are always
// drawn. The gym's outdoor courtyard is mapped to the outdoor room so it is
// drawn from the terrace as well as through the gym glass.
const batchRooms=new Map([
  ['Tea room walls, coves and floor','tea'],['Reception walls, coves and floor','living'],['Master walls, coves and floor','master'],
  ['Tea room','tea'],['Court lounge','living'],['Sea suite','master'],['Sea suite · linen','master'],
  ['Open stair and pendant cascade','gallery'],['Gallery 0','gallery'],['Gallery 1','gallery'],['Lived · Gallery 0','gallery'],
  ['岛台厨房','kitchen'],['海景餐厅','dining'],['藏书室','library'],['雨庭浴室','bath'],
  ['衣帽间','dressing'],['衣帽间 · linen','dressing'],['影音室','cinema'],['花园客卧','guest'],['花园客卧 · linen','guest'],['海风画室','studio'],
  ['Rain lounge','lounge'],['Lived · Rain lounge','lounge'],
  ['Lived · Court lounge','living'],['Lived · Tea room','tea'],['Lived · 藏书室','library'],['Lived · 雨庭浴室','bath'],['Lived · 影音室','cinema'],['Lived · 海风画室','studio'],
  ['Gym · limestone court and bronze lighting','outdoor']
])
// Rooms whose cell is only a little larger than their furniture; anything
// outside every cell keeps the complete-scene default.
export function batchRoom(name,bounds,family){
  if(family!==undefined&&family!==2)return null
  if(name){
    if(batchRooms.has(name))return batchRooms.get(name)
    if(name.startsWith('Gym · '))return 'gym'
  }
  if(bounds&&bounds.length===6){
    const m=.35,hit=new Set()
    for(const room of houseRooms){
      if(room.id==='outdoor')continue
      for(const [u0,y0,v0,u1,y1,v1] of room.cells)
        if(bounds[0]>=u0-m&&bounds[3]<=u1+m&&bounds[1]>=y0-m&&bounds[4]<=y1+m&&bounds[2]>=v0-m&&bounds[5]<=v1+m)hit.add(room.id)
    }
    if(hit.size===1)return [...hit][0]
  }
  return null
}
export const batchRoomId=(name,bounds,family)=>{const id=batchRoom(name,bounds,family);return id===null?-1:roomIndex(id)}
export function housePlan(){return {rooms:houseRooms.map((r,index)=>({index,id:r.id,name:r.name,place:r.place,floor:r.floor,cells:r.cells})),openings:houseOpenings,doors:houseDoors}}

export function openingOpen(opening,state={}){
  if(opening.kind!=='door')return true
  const travel=state[opening.state]??1
  return Number.isFinite(travel)&&travel>0
}

const cross=(a,b)=>[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]
const dot=(a,b)=>a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
const SAMPLE=[.06,.28,.5,.72,.94]
// Samples may sit 12 cm outside the opening rect. A narrow sliver of a wide
// glazing span at the edge of the view must still admit the room; the wall
// beside the opening is never visible, so the slack only over-includes.
const PORTAL_MARGIN=.12
const FRUSTUM_MARGIN=.02
const GATE_MARGIN=.12
const CROSS_MARGIN=.5
const GATE_LIMIT=5

function portalPoint(o,fx,fy){
  const lo=o.lo-PORTAL_MARGIN,hi=o.hi+PORTAL_MARGIN
  const y0=o.y[0]-PORTAL_MARGIN,y1=o.y[1]+PORTAL_MARGIN
  if(o.axis==='u')return [o.at,y0+(y1-y0)*fy,lo+(hi-lo)*fx]
  return [lo+(hi-lo)*fx,y0+(y1-y0)*fy,o.at]
}
function inPortalRect(o,p,m){
  if(o.axis==='u')return p[2]>=o.lo-m&&p[2]<=o.hi+m&&p[1]>=o.y[0]-m&&p[1]<=o.y[1]+m
  return p[0]>=o.lo-m&&p[0]<=o.hi+m&&p[1]>=o.y[0]-m&&p[1]<=o.y[1]+m
}
// A sightline from the eye to a point of the far opening must pass through
// every earlier opening on the path. Axis-aligned planes make this a plane
// crossing plus a rectangle test.
function crossesGate(eye,target,gate,m){
  if(gate.axis==='u'){
    const d=target[0]-eye[0]
    if(Math.abs(d)<1e-8)return Math.abs(eye[0]-gate.at)<=2*m&&inPortalRect(gate,eye,m)
    const t=(gate.at-eye[0])/d
    if(t<-1e-6||t>1+1e-6)return false
    return inPortalRect(gate,[gate.at,eye[1]+t*(target[1]-eye[1]),eye[2]+t*(target[2]-eye[2])],m)
  }
  const d=target[2]-eye[2]
  if(Math.abs(d)<1e-8)return Math.abs(eye[2]-gate.at)<=2*m&&inPortalRect(gate,eye,m)
  const t=(gate.at-eye[2])/d
  if(t<-1e-6||t>1+1e-6)return false
  return inPortalRect(gate,[eye[0]+t*(target[0]-eye[0]),eye[1]+t*(target[1]-eye[1]),gate.at],m)
}
function portalVisible(eye,view,opening,gates){
  const normal=opening.axis==='u'?[1,0,0]:[0,0,1]
  const distance=Math.abs((opening.axis==='u'?eye[0]:eye[2])-opening.at)
  if(distance<=CROSS_MARGIN&&inPortalRect(opening,eye,GATE_MARGIN))return true
  // A wide glazing span can cross the eye plane even when its centre is
  // behind the eye, so classify each sample by its own depth instead of
  // rejecting the opening from its centre.
  for(const fx of SAMPLE)for(const fy of SAMPLE){
    const p=portalPoint(opening,fx,fy)
    const rel=[p[0]-eye[0],p[1]-eye[1],p[2]-eye[2]]
    const depth=dot(view.f,rel)
    if(depth<=.01)continue
    if(Math.abs(dot(view.side,rel))>depth*view.tanH+FRUSTUM_MARGIN)continue
    // PlayerState.matrix stores cot(vertical/2) as "tangent" and clips
    // y = tangent*yView + shift*viewZ. View z is -depth, so NDC y is
    // yView/(depth*tanV) minus the lens shift.
    const ndc=dot(view.up,rel)/(depth*view.tanV)-view.shift
    if(ndc<-1.01||ndc>1.01)continue
    let blocked=false
    for(const gate of gates)if(!crossesGate(eye,p,gate,GATE_MARGIN)){blocked=true;break}
    if(!blocked)return true
  }
  return false
}
// Reference camera lens shift, matching PlayerState.matrix in Player.swift.
function lensShift(yaw,pitch,y,aspect,indoors){
  const narrow=Math.max(0,Math.min(1,(1.36-aspect)/.7975))
  const coast=.5+.5*Math.cos(yaw-Math.asin(.37))
  const lift=Math.max(0,Math.min(1,(y-1.62)/3.78))*coast*(1-.72*indoors)*Math.cos(pitch)
  return -(0.40064-0.278*narrow)*(0.36+0.64*lift)
}
// Rooms that the raster camera pass has to draw for this view. `camera` uses
// the app's place coordinates: {u,v,floor=0,y?,yaw=0,pitch=0,fov=55.2,
// aspect=16/9,shift?,indoors?}; `state` carries the two sliding door travels
// {door,entry} for the separate glass/mirror path (they do not change the
// raster set because the leaves are glazed).
export function visibleRooms(camera,state={}){
  const floor=camera.floor||0
  const eye=[camera.u,camera.y??floorY(floor)+eyeHeight,camera.v]
  const yaw=camera.yaw??0,pitch=camera.pitch??0
  const fov=camera.fov??55.2,aspect=camera.aspect??16/9
  const home=roomAt(eye[0],eye[1],eye[2])
  const indoors=camera.indoors??(home==='outdoor'?0:1)
  const narrow=Math.max(0,Math.min(1,(1.36-aspect)/.7975))
  const shift=camera.shift??lensShift(yaw,pitch,eye[1],aspect,indoors)
  const cp=Math.cos(pitch),sp=Math.sin(pitch),cy=Math.cos(yaw),sy=Math.sin(yaw)
  const f=[-sy*cp,sp,-cy*cp],side=[cy,0,-sy],up=cross(side,f)
  const vertical=fov*(1+.45*narrow)*Math.PI/180
  const view={f,side,up,tanV:Math.tan(vertical/2),tanH:Math.tan(vertical/2)*aspect,shift}
  const seen=new Set([home]),expanded=new Set(),uses=new Map(),queue=[{room:home,gates:[]}]
  while(queue.length&&expanded.size<256){
    const {room:current,gates}=queue.shift()
    const signature=current+'|'+gates.map(g=>g.id).join('>')
    if(expanded.has(signature))continue
    expanded.add(signature)
    for(const opening of houseOpenings){
      const other=opening.a===current?opening.b:opening.b===current?opening.a:null
      if(!other||other===home||!openingOpen(opening,state))continue
      if(!portalVisible(eye,view,opening,gates))continue
      const next=gates.concat([opening])
      if(next.length>GATE_LIMIT)continue
      seen.add(other)
      if((uses.get(other)||0)>=2)continue
      uses.set(other,(uses.get(other)||0)+1)
      queue.push({room:other,gates:next})
    }
  }
  return houseRooms.map(r=>r.id).filter(id=>seen.has(id))
}
