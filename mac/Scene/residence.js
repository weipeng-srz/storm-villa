import * as T from 'three'
import { Joinery,finish } from './interiorModel.js'
import { courtLights,furnishCourt } from './salon.js'
import { floorY,halls,centerOf,sill,pier,spine,east,north,south,base,rise,stair,suites } from './plan.js'
import { roomMesh } from './roomFinish.js'
import { furnishWing } from './wing.js'
import { printUV } from './guest.js'

const oak=finish('wood','8e5f41',.63,.25), ash=finish('wood','593c2a',.75,.26)
const bronze=finish('metal','665444',1,.68), black=finish('metal','1f1f1d',1,.46)
const plaster=finish('stone','c9c4ba',.46,.094), limestone=finish('stone','968675',.68,.22)
const floor=finish('floor','a89b87',1,.38), darkfloor=finish('floor','655d53',1,.45)
const timber=finish('wood','ad8060',.67,.28), basalt=finish('rock','464342',.79,.2)
const strip=finish('lit','ffbf70',1,0,.98),glassLite=finish('lit','ffe1aa',1,0,1.21)
const h=3.01

// Cut the apertures through each panel before it is batched. The light
// source is just below the opening, the actual diffuser inside the baffle.
function ceiling(m,l,r,n,s,y,thickness,material,lights,spots){
  const panel=new T.Shape()
  panel.moveTo(l,n)
  panel.lineTo(l,s)
  panel.lineTo(r,s)
  panel.lineTo(r,n)
  panel.closePath()
  for(const [x,z,power] of spots){
    if(x<=l||x>=r||z<=n||z>=s)continue
    const cut=new T.Path()
    cut.absarc(x,z,.064,0,2*Math.PI,false)
    panel.holes.push(cut)
    m.turn(x,y,z,[[.063,.032],[.063,.001],[.066,-.003],[.058,-.005],
      [.053,-.003],[.041,.01],[.037,.021],[.037,.032]],black)
    m.turn(x,y,z,[[.065,.001],[.071,0],[.071,-.002],[.069,-.004],[.061,-.004]],bronze)
    m.turn(x,y,z,[[0,.016],[.024,.0165],[.039,.019],[.039,.022]],glassLite)
    // Explicit six-field fitting: recessed lens, fixed power already scaled
    // for the downlight cone. The baker no longer infers the type from height.
    lights.push([x,y-.019,z,power*1.72,1,.066])
  }
  // Shape XY maps to the room's XZ plane. Its UVs are in metres, so the
  // grain runs continuously across the holes, including the narrow strips.
  const panelGeo=new T.ExtrudeGeometry(panel,{depth:thickness,bevelEnabled:false,curveSegments:16})
  const transform=new T.Matrix4().makeRotationX(Math.PI/2).setPosition(0,y+thickness,0)
  m.part(panelGeo,transform,material)
}
function trim(m,l,r,n,s,material,lights,spots){
  // Small shadow gap and an indirect light cove around the suspended roof.
  const dx=r-l,dz=s-n,x=(l+r)*.5,z=(n+s)*.5
  // 36 cm suspended roof instead of 42: its top stays at 4.33 m, 4 mm below
  // the upper floor slab (4.334), so the two never share a plane.
  m.box(x,h+.18,z,dx,.36,dz,material)
  ceiling(m,l+.295,r-.295,n+.295,s-.295,h-.0515,.061,material,lights,spots)
  for(const sign of [-1,1]){
    m.box(x,h-.037,z+sign*(dz*.5-.27),dx-.48,.029,.034,strip)
    m.box(x+sign*(dx*.5-.27),h-.037,z,.034,.029,dz-.5,strip)
  }
}
// x-facing full-height wall with a wide, square jamb and recessed track.
function portal(m,x,n,s,center,width,depth,wall=oak){
  const a=center-width*.5,b=center+width*.5
  for(const [lo,hi,j] of [[n,a,a],[b,s,b]]){
    m.box(x,h*.5,(lo+hi)*.5,depth,h,hi-lo,wall)
    m.box(x,.041,(lo+hi)*.5,depth+.021,.081,hi-lo,ash)
    m.box(x,1.28,j,depth+.051,2.56,.047,ash,.005)
    m.box(x,1.286,j,depth+.055,2.478,.009,bronze)
  }
  m.box(x,(h+2.55)*.5,center,depth,h-2.55,width,wall)
  m.box(x,2.55,center,depth+.051,.048,width,ash)
  m.box(x,-.049,center,depth+.002,.099,width,limestone)
  // Header above the ceiling stops at 4.33 m: it clears the upper-storey
  // threshold slab (bottom 4.3415) instead of running 1 mm beside it.
  m.box(x,h+.18,center,depth,.36,width,ash)
  m.box(x,.001,center,.019,.005,width,bronze)
}
function makeCourt(parent){
  for(const [name,l,r,storey] of [['Tea room',.53,6.04,0],['Reception',6.39,15.53,0],['Master',6.28,15.53,1]]){
    const m=new Joinery(),y=floorY(storey),x=(l+r)*.5,span=r-l
    const nw=north,z=(nw+sill)*.5,len=sill-nw
    const lights=courtLights.filter(([u,v])=>u>l&&u<r&&v>y&&v<y+h)
      .map(([u,v,z,w,profile,radius])=>[u,v-y,z,w,profile,radius])
    m.box(x,-.053,z,span,.106,len,storey?darkfloor:floor)
    const spots=[]
    for(const sx of span>6?[l+1.03,x,r-1.02]:[l+.84,r-.85]){
      for(const sz of [nw+1.18,sill-1.14])spots.push([sx,sz,.859])
    }
    for(const sz of [-14.3,-17.4])spots.push([x,sz,.791])
    trim(m,l,r,nw,sill,storey?plaster:oak,lights,spots)
    m.box(x,h*.5,nw-.1,span,h,.2,plaster)
    m.box(x,.049,nw+.014,span,.095,.028,ash)
    if(l===.53||storey){
      m.box(l-.107,h*.5,z,.214,h,len,limestone)
      m.box(l+.009,.043,z,.018,.086,len,ash)
    }
    if(l===.53)portal(m,6.215,nw,sill,-15.85,2.02,.35,basalt)
    if(r===15.53)portal(m,pier,nw,sill,-15.85,2.02,.27,oak)
    roomMesh(parent,m,{name:name+' walls, coves and floor',y,lights})
  }
}

function makeStair(parent){
  const m=new Joinery()
  const {left:l,right:r,bottom:b,top:a,n}=stair
  const x=(l+r)*.5, dz=(b-a)/n, dy=rise/n
  // Solid stringers with an inset bronze channel at each tread's nose.
  for(let i=0;i<n;i++){
    const y=dy*(i+1),z=b-dz*i
    m.box(x,y*.5,z-dz*.5,r-l,y,dz+.0001,ash)
    m.box(x,y-.017,z-dz*.5+.011,r-l+.009,.039,dz+.022,timber,.005)
    // Twin inset grip strips mark each nosing when looking down the flight.
    m.box(x,y+.0024,z-.013,r-l-.087,.002,.009,bronze)
    m.box(x,y+.0024,z-.03,r-l-.087,.002,.006,black)
    m.box(x,y-.038,z+.013,r-l-.09,.007,.006,bronze)
    m.box(x,y-.05,z+.001,r-l-.084,.012,.003,strip)
  }
  for(const s of [-1,1]){
    const edge=x+.5*s*(r-l),u=edge-.036*s
    for(let i=0;i<=n*2;i++){
      const k=i*.5
      const z=b-dz*k,hand=.986+dy*k
      const shoe=Math.min(n,Math.floor(k)+1)*dy
      m.pipe([u,shoe-.023,z],[u,hand,z],.012,bronze,.012,10)
      m.pipe([u,shoe-.005,z],[u,shoe+.021,z],.022,black,.018,12)
      // Extend the guard above the floor surrounding the upper opening.
      m.pipe([edge,rise-.028,z],[edge,rise+.991,z],.011,black,.011,7)
    }
    m.pipe([u,.986,b],[u,rise+.986,a],.034,oak,.034,16)
    m.pipe([edge,rise+.991,b],[edge,rise+.991,a],.032,ash,.032,16)
    m.pipe([u,rise+.986,a],[edge,rise+.991,a],.034,bronze,.034,16)
  }
  for(let i=1;i<20;i++){
    const u=l+(r-l)*i/20
    m.pipe([u,rise,b],[u,rise+.99,b],.012,black,.012,8)
  }
  m.pipe([l,rise+.991,b],[r,rise+.991,b],.032,ash,.032,16)
  const lights=[]
  for(let i=0;i<7;i++){
    const dz1=-14.88-.6*i,dx=x+Math.sin(i*2)*.63,y=rise+1.4+.19*i
    m.pipe([dx,y,dz1],[dx,rise+3.013,dz1],.005,black)
    m.pipe([dx,y+.124,dz1],[dx,y+.21,dz1],.023,bronze)
    m.ball(dx,y,dz1,.104,.155,.104,finish('shade','ffda9b'),0,24)
    // Fabric globe: a broad shaded source whose stop clears its own shade.
    lights.push([dx,y,dz1,.42*1.72,0,.148])
  }
  // Handrail markers: a bronze channel with an opal diffuser tucked under
  // the oak handrail at three points per side, on the actual rail centreline.
  const railY=z=>.986+rise*(b-z)/(b-a)
  for(const z of [-14.45,-16.5,-18.2])for(const s of [-1,1]){
    const u=(s<0?l:r)-.036*s,y=railY(z)
    m.box(u,y-.047,z,.034,.024,.28,bronze,.007)
    m.box(u,y-.062,z,.02,.008,.24,glassLite,.003)
    lights.push([u,y-.069,z,.42*1.72,1,.06])
  }
  roomMesh(parent,m,{name:'Open stair and pendant cascade',y:base,lights})
}

// One continuous print across a set of independently framed panels. Keep
// the border, shadow reveal and metal fillet separate from the paper.
const prints=[
  [1,1.93,1.352,.13,'eedecb'],[3,2.16,1.23,4.12,'cbe0e5'],
  [2,1.83,1.38,1.47,'f2dbc2'],[1,2.21,1.17,3.29,'ffebdc'],
  [2,2.09,1.22,5.63,'dae4dc'],[1,1.78,1.42,1.16,'dacdb6'],
  [3,2.27,1.31,2.02,'f2e3c8'],[1,1.72,1.39,4.89,'dee5db']
]
function galleryPrint(m,z,index){
  const [count,span,height,series,tint]=prints[index]
  const pitch=span/count,w=pitch-.049,margin=count===1?.098:.055
  const art=finish('art',tint,1,.2,series)
  const support=index%2?black:ash
  for(let i=0;i<count;i++){
    const offset=(i-(count-1)/2)*pitch
    m.group(east,1.553,z+offset,-Math.PI/2,()=>{
      m.box(0,0,.024,w,height,.05,support,.006)
      m.box(0,0,.049,w-.043,height-.043,.01,bronze,.002)
      m.box(0,0,.053,w-.058,height-.058,.008,plaster)
      m.sheet(1,1,(u,v)=>[(u-.5)*(w-2*margin),(v-.5)*(height-2*margin),.059],art,
        printUV(series,w-2*margin,height-2*margin,{index:i,count,pitch}))
    })
  }
}
function makeHall(parent,level){
  const m=new Joinery(),y=floorY(level),lights=[]
  const {left,right,top,bottom}=stair
  const leftEdge=pier+.135
  const spots=[]
  for(let j=0;j<4;j++)for(const dz of [0,2.9])spots.push([east-.982,centerOf(j)+dz,1.605])
  for(const x of [leftEdge+1.235,right+1.319]){
    for(const z of [north+1.36,-15.85,sill-1.11])spots.push([x,z,1.441])
  }
  const panels=[[leftEdge,left,north,sill],[right,east,north,sill],[left,right,north,top],[left,right,bottom,sill],[spine+.085,east,sill,south]]
  for(const [x0,x1,z0,z1] of panels){
    const x=(x0+x1)*.5,z=(z0+z1)*.5
    m.box(x,-.055,z,x1-x0,.11,z1-z0,level?floor:darkfloor)
    // The gallery ceiling stops at 4.33 m, clear of the upper floor (4.334).
    ceiling(m,x0,x1,z0,z1,h,.36,plaster,lights,spots)
  }
  if(level)m.box((left+right)*.5,h+.203,(top+bottom)*.5,right-left,.406,bottom-top,oak)
  m.box((leftEdge+east)*.5,h*.5,north-.103,east-leftEdge,h,.206,limestone)
  m.box(east+.102,h*.5,(south+north)*.5,.204,h,south-north,plaster)
  m.box((spine+east)*.5,h*.5,south+.1,east-spine,h,.2,ash)
  m.box((leftEdge+spine+.08)*.5,h*.5,sill-.086,spine+.08-leftEdge,h,.172,oak)
  m.box(east-.012,.05,(south+north)*.5,.024,.1,south-north,ash)
  m.box(east-.048,h-.043,(south+north)*.5,.067,.046,south-north,ash)
  m.box(east-.068,h-.065,(south+north)*.5,.024,.009,south-north,strip)
  // Recessed panels are visible along the corridor and across the stair.
  for(let j=0;j<4;j++){
    const z=centerOf(j)
    galleryPrint(m,z,level*4+j)
    for(let k=-4;k<=4;k++)m.box(east-.049,1.488,z+2.64+.073*k,.08,2.955,.033,oak)
  }
  roomMesh(parent,m,{name:'Gallery '+level,y,lights})
}

function makeRoom(parent,i){
  const m=new Joinery(),bay=i%4,z=centerOf(bay),y=floorY(i>>2),lights=[]
  const l=pier,r=spine-.085,n=halls[bay]-z+.083,s=halls[bay+1]-z-.083
  m.box((l+r)*.5,-.053,0,r-l,.106,s-n,i===3?darkfloor:floor)
  const spots=[]
  for(const x of [l+1.19,r-.962])for(const p of [n+1.041,.0,s-1.041]){
    spots.push([x,p,i===5?.45:1.19])
  }
  trim(m,l,r,n,s,i===5?ash:i%3===0?plaster:oak,lights,spots)
  portal(m,spine,n,s,0,1.8,.17,i===3?basalt:ash)
  m.box(spine,.018,0,.154,.035,1.79,bronze)
  if(!bay)m.box((l+spine+.085)*.5,h*.5,n-.0415,spine+.085-l,h,.083,plaster)
  m.box((l+spine+.085)*.5,h*.5,s+.083,spine+.085-l,h,.166,i===5?ash:plaster)
  for(const a of [n+.013,s-.013])m.box((l+r)*.5,.042,a,r-l,.084,.026,ash)
  furnishWing(i,m,lights)
  roomMesh(parent,m,{name:suites[3+i].name,y,z,lights})
}
export function residence(parent){
  makeCourt(parent)
  furnishCourt(parent)
  makeStair(parent)
  makeHall(parent,0)
  makeHall(parent,1)
  for(let i=0;i<8;i++)makeRoom(parent,i)
}
