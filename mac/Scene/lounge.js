import { Joinery, finish, kind } from './interiorModel.js'
import { roomMesh } from './roomFinish.js'
import { textiles } from './interiorTextiles.js'
import { dress, loungeLanterns } from './interiorDetails.js'

export const loungeSpot={name:'听雨客厅',u:5.86,v:24.29,yaw:.351,pitch:.002}

// Room-local practical lights, explicit 6-tuples [x, y, z, power, profile,
// radius] (the room mesh sits at y=3.7; power is final, bake adds no gain).
// The ten recessed downlights sit on the visible lens x/z positions built in
// envelope(); the three pendants and two lanterns share the geometry lists.
// The six light positions with no fixture in the old bake table (including
// the 2.4 W one over the coffee table) are gone; their power moved to the
// nearest real lens. bake.mjs and light-audit.mjs consume this list.
export const downlightY=3.427      // visible lens height (local)
const downlightLightY=3.408        // practical light 1.9 cm below the lens
const downlights=[
  [1.02,20.36,.78],[3.38,20.36,2.4],[6.19,20.36,1.92],[9.75,20.36,2],[11.65,20.36,.89],
  [1.02,24.78,.88],[3.38,24.78,2],[6.19,24.78,1.93],[9.75,24.78,2.21],[11.65,24.78,1.1]
]
const pendants=[[8.737,1.92],[9.75,2.04],[10.763,1.92]]
export const loungeLights=[
  ...downlights.map(([x,z,power])=>[x,downlightLightY,z,power,1,.066]),
  [9.75,2.04,21.94,1.22,1,.18],[8.72,1.92,21.94,.95,1,.18],[10.78,1.92,21.94,.95,1,.18],
  ...loungeLanterns.map(([x,z,base,height,power])=>[x,+(base+height).toFixed(2),z,power,0,.18])
]

// Furniture footprints with a small clearance for the walking camera. The
// entrance and window-side aisle stay open. Wall and door limits belong to
// the estate movement code.
export const solids=[
  [.37,1.24,18.60,19.04],[11.44,12.31,18.60,19.04],
  [.37,2.02,20.08,21.44],[.37,2.78,21.43,22.77],
  [.37,5.34,22.43,24.04],[2.66,4.95,21.19,22.45],
  [.38,5.38,24.88,25.85],[7.35,12.31,24.84,25.85],
  [.38,1.53,24.04,25.23],[5.38,7.35,25.28,25.85]
]
export function loungeWalkable(x,z) {
  // At the corner of the dining table a small diagonal opening leads past
  // a planted pot. Test its footprint so the near-end chair can be rounded.
  if((x-11.805)**2+(z-20.301)**2<.425**2)return false
  const dx=Math.max(8.35-x,x-11.135,0),dz=Math.max(20.81-z,z-23.11,0)
  if(dx*dx+dz*dz<=.2*.2)return false
  return !solids.some(([l,r,f,b])=>x>=l&&x<=r&&z>=f&&z<=b)
}

function palette(){
  return {
    // Authored palette values are already normalised onto [0,1] (finish()
    // would do the same for >1 values, preserving the chromatic ratio).
    teak:finish('wood',[.752,.876,1],.74,.42),
    smoked:finish('wood',[.47,.53,.63],.88,.39),
    pale:finish('wood',[.724,.867,1],1.02,.31),
    slate:finish('rock',[.75,.8,.85],1.37,.19),
    travertine:finish('stone',[.94,.96,.99],.79,.51),
    floor:finish('floor',[.67,.69,.73],1,.47),
    bronze:finish('metal','735339',1,.87),
    brushed:finish('metal','795a3c',1,.54),
    cord:finish('paper','523c2a',1,.09),
    matte:finish('metal','241f1c',1,.42),
    umber:finish('metal','473630',1,.52),
    flax:finish('cloth',[.921,.956,1],2.47,.13),
    sand:finish('cloth',[.81,.79,.78],1.8,.14),
    russet:finish('cloth',[.8,.45,.29],1.92,.17),
    moss:finish('cloth',[.32,.41,.33],2.2,.16),
    rug:finish('rug',[.68,.64,.62],1.48,.09),
    leather:finish('cloth',[.72,.46,.32],2.6,.38),
    shade:finish('shade',[1,.706,.386],1,.18),
    gauze:finish('silk',[.965,.965,1],6,.11),
    lamp:finish('lit','ffd893',1,0,1.12),
    diffuser:finish('diffuser','ffb86d'),
    strip:finish('lit','ffb563',1,0,1.02),
    picture:finish('art','e6dccc'),
    cream:finish('porcelain','baafa2',1,.7),
    clay:finish('porcelain','5d5042',1,.55),
    black:finish('porcelain','2c2825',1,.73)
  }
}
// The diffuser is recessed into the timber face. Its height is evaluated
// on that same surface, avoiding a second razor-thin polygon at a distance.
const inlay=(wood,emitterY)=>({...wood,id:kind.cove,emitterY})

function envelope(m,k){
  m.box(6.34,-.080,22.2,11.96,.16,7.20,k.floor)
  m.box(.215,1.77,22.2,.28,3.56,7.2,k.slate)
  m.box(12.463,1.77,22.2,.28,3.56,7.2,k.slate)
  m.box(6.34,1.77,25.92,12.52,3.56,.23,k.smoked)
  // Side walls: split stone on the seaward side, warm timber opposite.
  for(let i=0;i<6;i++)for(let j=0;j<5;j++){
    m.box(.383,.356+j*.71,19.2+i*1.2,.054,.704,1.194,k.slate,.003)
  }
  for(let i=0;i<13;i++){
    m.box(12.271,1.77,18.88+i*.551,.083,3.54,.545,k.smoked,.004)
  }
  for(const x of [.43,12.205]){
    m.box(x,.054,22.21,.039,.107,7.18,k.umber)
    m.box(x,3.39,22.202,.17,.128,6.855,inlay(k.smoked,3.414))
  }
  m.box(6.34,3.54,22.2,12.0,.018,7.2,k.smoked)
  for(let i=0;i<49;i++){
    m.box(.581+i*.24,3.487,22.20,.235,.074,6.87,k.smoked)
  }
  for(const z of [18.69,25.714]){
    m.box(6.34,3.39,z,11.87,.128,.169,inlay(k.smoked,3.414))
  }
  for(const [x,z] of downlights){
    // The outer collar only surrounds the luminous lens. No opaque disc
    // sits immediately behind the diffuser.
    m.turn(x,downlightY,z,[[.033,.004],[.039,.001],[.051,.002],[.058,.011],[.058,.029]],k.matte,28)
    m.turn(x,downlightY,z,[[0,0],[.03,.001],[.033,.004]],k.lamp,28)
  }
  // Recessed pivot entrance with a continuous brass pull.
  for(let i=0;i<23;i++)m.box(5.33+i*.094,1.69,25.743,.078,3.38,.102,k.teak,.003)
  m.box(6.281,1.512,25.653,1.46,3.023,.09,k.matte)
  m.box(6.29,1.497,25.591,1.421,2.98,.086,k.smoked,.009)
  m.pipe([5.803,.67,25.461],[5.803,1.59,25.461],.015,k.bronze)
  for(const y of [.756,1.51])m.pipe([5.803,y,25.47],[5.803,y,25.57],.011,k.bronze)
  // Weighted curtain folds, held to either side of the glass.
  for(const sign of [1,-1]){
    m.sheet(120,20,(s,t)=>{
      const phase=s*37.699+.24*Math.cos(t*5+s*4)
      const width=.677+.113*(1-t)
      const x=(sign>0?.382:12.248)+sign*width*s
      return [x,.032+t*3.338+.014*Math.sin(phase),18.816+.069*Math.cos(phase)+.024*Math.sin(phase*2)+.05*(1-t)]
    },k.gauze)
  }
}

function cabinetry(m,k){
  for(let i=0;i<4;i++)m.box(2.223+i*.873,1.67,25.709,.867,3.34,.183,k.travertine,.004)
  m.box(3.42,.693,25.371,3.67,.282,.514,k.smoked,.026)
  m.box(3.42,.853,25.368,3.74,.047,.532,k.travertine,.007)
  for(let i=0;i<5;i++)m.box(1.956+i*.731,.69,25.101,.726,.254,.026,k.teak,.006)
  m.box(3.41,.55,25.231,3.51,.012,.018,k.strip)
  // Deep display niche and gallery print.
  m.box(1.101,1.682,25.524,1.32,3.34,.48,k.smoked)
  for(let i=0;i<5;i++){
    const y=.41+i*.607
    m.box(1.1,y,25.218,1.23,.049,.393,inlay(k.teak,y-.011),.005)
  }
  // The mat and print share one face, with a 30 mm air gap to the backing.
  // Four solid rails cover just the edge of the sheet.
  m.group(3.505,2.06,25.529,0,()=>{
    const w=2.285,h=1.345,r=.026
    m.box(0,0,.056,w,h,.052,k.umber,.006)
    for(const side of [-1,1]){
      m.box(side*(w-r)*.5,0,.005,r,h,.071,k.brushed,.004)
      m.box(0,side*(h-r)*.5,.005,w-2*r,r,.071,k.brushed,.004)
    }
    m.sheet(1,1,(s,t)=>[(.5-s)*(w-.041),(t-.5)*(h-.041),0],k.picture)
  })
  // Patinated bronze wall relief. Each ring catches a different band of
  // incoming cool daylight as the viewer turns past the dining table.
  m.group(12.158,1.83,22.21,[0,0,Math.PI/2],()=>{
    // The raised metal ribs stand proud of a flat slate bed. Keep their
    // visible flanks clear of the backing, even at a grazing angle.
    m.turn(0,0,0,[[0,-.077],[.54,-.077],[.554,-.013],[.68,0],[.667,.034],[.653,.047],[.638,.034],[0,.034]],k.slate,72)
    for(let i=0;i<12;i++){
      const r=.17+i*.041
      const h=.069+.007*Math.sin(i*1.78)
      m.turn(0,0,0,[[r-.018,.03],[r-.018,.052],[r,h+.008],[r+.008,.053],[r+.008,.03]],i%3===0?k.bronze:k.umber,72)
    }
    m.turn(0,0,0,[[.147,.028],[.149,.049],[.142,.073],[0,.068]],k.bronze,64)
  })
  // Tea bar, with warm concealed strips below each shelf.
  m.box(9.825,1.78,25.721,4.714,3.17,.148,k.slate)
  m.box(9.825,.399,25.44,4.735,.796,.612,k.smoked)
  m.box(9.824,.895,25.411,4.767,.104,.741,k.travertine,.011)
  for(let i=0;i<8;i++){
    m.box(7.758+.59*i,.496,25.111,.584,.677,.04,k.teak,.005)
    m.box(7.758+.59*i,.733,25.075,.267,.012,.039,k.bronze)
  }
  m.box(9.826,.137,25.155,4.6,.011,.015,k.strip)
  for(const h of [1.83,2.547]){
    m.box(9.816,h,25.473,4.705,.074,.387,inlay(k.teak,h-.017),.009)
  }
}
function seating(m,k){
  m.box(3.207,.012,22.13,4.55,.024,3.447,k.rug,.012)
  // A low modular sofa, chaise and two courses of upholstered back cushions.
  m.box(3.28,.053,23.252,3.42,.069,.857,k.smoked,.016)
  m.box(2.088,.051,22.278,.918,.063,1.09,k.smoked,.014)
  m.box(3.28,.171,23.252,3.644,.233,.973,k.sand,.065,0,2)
  m.box(3.28,.539,23.709,3.63,.685,.232,k.sand,.079,0,2)
  m.box(2.023,.177,22.28,1.087,.226,1.03,k.sand,.077,0,2)
  for(const x of [1.535,5.023])m.box(x,.378,23.205,.245,.515,1.107,k.flax,.085,0,2)
  for(let i=0;i<3;i++){
    const x=2.19+i*1.09
    m.box(x,.367,i===0?22.642:23.103,1.085,.223,i===0?1.818:.944,k.flax,.096,0,3)
    m.box(x,.687,23.452,1.094,.628,.314,k.flax,.126,[.192,0,.011*i],3)
  }
  textiles(m,k)
  // Slab coffee table with recessed cross supports.
  m.box(3.79,.17,21.819,1.58,.268,.691,k.smoked,.034)
  m.box(3.79,.36,21.819,1.921,.153,.94,k.travertine,.044,0,2)
  // The single reading chair is skewed slightly toward the centre of the room.
  m.group(1.287,0,20.845,-2.43,()=>{
    for(const x of [-.386,.386]){
      m.pipe([x,.012,.367],[x,.698,.42],.038,k.smoked)
      m.pipe([x,.011,-.295],[x,.586,-.245],.035,k.smoked)
      m.box(x,.613,0,.09,.055,.84,k.teak,.022,[-.091,0,0])
    }
    m.box(0,.29,0,.818,.068,.776,k.smoked,.029)
    m.box(0,.38,0,.739,.156,.756,k.leather,.067,0,2)
    m.box(0,.658,.31,.723,.65,.167,k.leather,.075,[.212,0,0],2)
  })
}
function dining(m,k){
  for(const x of [8.88,10.62]){
    m.turn(x,.002,21.94,[[0,0],[.268,0],[.235,.08],[.158,.652],[.207,.702],[0,.702]],k.smoked,32,1,1.3)
  }
  const diningTop=finish('wood',[.633,.821,1],.585,.43)
  m.box(9.75,.737,21.94,2.951,.096,1.159,diningTop,.046,0,3)
  for(const [x,h] of pendants){
    for(const side of [-1,1]){
      const z=21.94+side*.793
      m.group(x,0,z,side===1?0:Math.PI,()=>{
        for(const sx of [-1,1])for(const sz of [-1,1]){
          const u=sx*.234,v=sz*.202
          m.pipe([u,0,v],[u*.84,.416,v*.83],.016,k.smoked,.026,12)
        }
        m.box(0,.398,0,.494,.059,.432,k.smoked,.027)
        m.box(0,.457,0,.484,.084,.447,k.leather,.039,0,2)
        for(const up of [-.201,.201])m.pipe([up,.389,.174],[up,.817,.225],.02,k.smoked)
        m.sheet(14,6,(s,t)=>{
          const a=(s-.5)*2.31,r=.279+.032*t
          return [Math.sin(a)*r,.528+.286*t+t*.044*Math.cos(a),.031+Math.cos(a)*r*.693]
        },k.leather)
        m.path([[-.283,.831,.125],[-.196,.853,.201],[0,.869,.25],[.196,.853,.201],[.283,.831,.125]],.018,k.teak)
        m.path([[-.255,.531,.11],[-.196,.531,.167],[0,.531,.224],[.196,.531,.167],[.255,.531,.11]],.011,k.smoked)
      })
    }
    // Spun metal pendants with an inset luminous diffuser.
    m.pipe([x,h+.214,21.94],[x,3.46,21.94],.007,k.cord,.007,8)
    m.turn(x,h,21.94,[[.243,0],[.238,.035],[.205,.109],[.156,.161],[.076,.196],[.034,.201],[.031,.263],[0,.265]],k.bronze,40)
    m.turn(x,h,21.94,[[0,-.019],[.16,-.016],[.218,-.008],[.236,.002]],k.diffuser,40)
    m.turn(x,h,21.94,[[.236,.002],[.239,-.003],[.244,-.003],[.243,0]],k.bronze,40)
  }
}
export function createLounge(parent){
  const m=new Joinery(), materials=palette(), lights=[...loungeLights]
  envelope(m,materials)
  cabinetry(m,materials)
  seating(m,materials)
  dining(m,materials)
  dress(m,materials)
  return roomMesh(parent,m,{name:'Rain lounge',y:3.7,lights})
}
