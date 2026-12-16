// A fifth bay at the end of the upper gallery. All solids, the mirror and
// both banks of glass take part in the native renderer. Heights here are
// local to the finished floor, and X/Z are estate coordinates in metres.
import * as T from 'three'
import {Joinery, finish} from '../Scene/interiorModel.js'
import {floorY} from '../Scene/plan.js'
import t,{drum,torus,outwardTurn,pi,tau} from './GymFinishes.js'
import {cardio} from './GymCardio.js'
import {strength} from './GymStrength.js'
import {recovery} from './GymRecovery.js'
import {courtyard,plantAtrium,cornerPlant} from './GymGarden.js'
import {gymPlan} from './GymPlan.js'

const {left:l,right:r,front:s,back:n,openingLeft:a,openingRight:b}=gymPlan
const deck=floorY(1),h=3.01,centre=(l+r)*.5,depth=(n+s)*.5
const fresh=()=>new Joinery()
function openGallery(scene){
  // Only the twelve faces of the full-height end panel should disappear.
  // It shares a batch, but no vertices, with the ceiling and gallery floor.
  const hall=scene.getObjectByName('Gallery 1')
  if(!hall)throw Error('Upper gallery is required for the gym')
  const g=hall.geometry,ix=g.index.array,v=g.attributes.position
  const keep=[]
  const near=(v,a,b)=>Math.min(Math.abs(v-a),Math.abs(v-b))<.0001
  const corner=i=>near(v.getX(i)+hall.position.x,21.73,23.51)
      &&near(v.getY(i)+hall.position.y,deck,deck+h)
      &&near(v.getZ(i)+hall.position.z,18.58,n)
  for(let j=0;j<ix.length;j+=3){
    if(corner(ix[j])&&corner(ix[j+1])&&corner(ix[j+2]))continue
    keep.push(ix[j],ix[j+1],ix[j+2])
  }
  if(ix.length-keep.length!==36)throw Error('Gym doorway does not match the end panel of the upper gallery')
  g.setIndex(keep)
}
function room(scene,name,build){
  const m=fresh(),lights=[]
  build(m,lights)
  // A lathed cap collapses one edge of each quad to its axis. Drop those
  // zero-area triangles, including the pinched ends of modeled leaves,
  // before feeding the native acceleration structure.
  const geometry=m.build(),p=geometry.attributes.position,ix=geometry.index.array
  const a=new T.Vector3(),b=new T.Vector3(),c=new T.Vector3()
  let tail=0
  for(let k=0;k<ix.length;k+=3){
    a.fromBufferAttribute(p,ix[k])
    b.fromBufferAttribute(p,ix[k+1]).sub(a)
    c.fromBufferAttribute(p,ix[k+2]).sub(a)
    if(b.cross(c).lengthSq()<4e-24)continue
    ix[tail++]=ix[k];ix[tail++]=ix[k+1];ix[tail++]=ix[k+2]
  }
  if(tail<ix.length)geometry.setIndex(new T.BufferAttribute(ix.subarray(0,tail),1))
  // Collapsed leaf bases leave a few unreferenced vertices with a zero
  // normal. Give them the same neutral fallback the baker uses.
  const n=geometry.attributes.normal
  for(let k=0;k<n.count;k++)if(n.getX(k)**2+n.getY(k)**2+n.getZ(k)**2<1e-6)n.setXYZ(k,0,1,0)
  const mesh=new T.Mesh(geometry,new T.Material())
  mesh.userData.fittings=lights
  mesh.name=name;mesh.position.y=deck
  scene.add(mesh)
}
function pane(scene,x,z,w,rotation){
  const window=new T.Mesh(new T.PlaneGeometry(w,2.958))
  window.name='Gym glass'
  window.userData={pane:true,rig:0}
  window.position.set(x,deck+1.50,z)
  window.rotation.y=rotation
  scene.add(window)
}
function opening(m){
  const width=b-a,x=(a+b)/2
  m.box((l+21.73)*.5,h*.5,n-.055,21.73-l,h,.11,t.plaster)
  for(const [lo,hi] of [[21.73,a],[b,r]]){
    // The jamb sinks 3mm below the floor and runs 5mm into the roof slab:
    // at the left reveal a flush ash top/bottom would otherwise sit in the
    // same planes as the studio wall top (7.45) and base (4.44).
    m.box((lo+hi)*.5,(h+.002)*.5,n-.155,hi-lo,h+.008,.09,t.ash)
    m.box((lo+hi)*.5,(h+.002)*.5,n-.055,hi-lo,h+.008,.11,t.ash)
  }
  m.box(x,(h+2.55)*.5,n-.1,width,h-2.55,.2,t.ash)
  for(const [j,sign] of [[a,-1],[b,1]]){
    // Smoked casing wraps the ash jamb and both wall faces. Its reveal face
    // sits 1mm behind the ash plane at x=j; flush would leave the two woods
    // coincident over the full reveal height (1.02 m² z-fight).
    m.box(j+.015*sign,1.279,n-.104,.028,2.558,.274,t.smoked,.0032)
    m.box(j+.011*sign,1.257,n+.036,.008,2.51,.004,t.bronze)
    m.box(j+.011*sign,1.257,n-.243,.008,2.51,.004,t.bronze)
  }
  m.box(x,2.56,n-.104,width,.025,.274,t.smoked,.003)
  m.box(x,-.048,n-.100,width,.096,.2,t.stone)
  for(const z of [n-.175,n-.018])m.box(x,.0012,z,width-.012,.0024,.011,t.bronze)
}
function wallClock(m){
  const porcelain=finish('porcelain','d5d1be',1,.06)
  m.group(r-.006,1.844,20.372,-pi*.5,()=>{
    drum(m,0,0,.016,.222,.039,t.smoked,64)
    drum(m,0,0,.036,.212,.011,porcelain,64)
    torus(m,0,0,.043,.214,.0084,t.bronze,0,64,8)
    for(let k=0;k<60;k++){
      const hour=k%5===0
      m.group(0,0,.0426,[0,0,k*tau/60],()=>{
        m.box(0,hour?.173:.185,0,hour?.007:.0018,hour?.036:.012,.0013,t.black)
      })
    }
    for(const [a,h,w,z] of [[6.75*tau/12,.124,.011,.048],[45*tau/60,.177,.006,.054]]){
      m.group(0,0,z,[0,0,-a],()=>m.box(0,(h-.026)*.5,0,w,h+.026,.004,t.black,.001))
    }
    drum(m,0,0,.055,.011,.011,t.bronze,24)
    drum(m,0,0,.061,.004,.002,t.inox,16)
  })
}
function envelope(m,lights){
  opening(m)
  // Full-depth masonry plinth and shadow line beneath the cantilever.
  m.box(centre,-2.278,depth,r-l+.115,3.94,s-n,t.slate)
  // The smoked band overlaps the slate plinth by 5mm so the two layers do
  // not merely meet at a single plane (the joint is hidden behind the plinth).
  m.box(centre,-.213,depth,r-l+.21,.2,s-n+.093,t.smoked)
  m.box(centre,-.061,depth,r-l,.122,s-n,t.floor)
  m.box(r+.105,1.49,depth,.21,3.1,s-n+.004,t.plaster)
  // The east skirting stops 6.5mm short of the south glazing corner post;
  // running it to z=26.02 puts its back face in the wall plane beside the
  // black frame's end faces (both face +x at x=23.51).
  m.box(r-.008,.051,depth-.04,.016,.102,s-n-.08,t.trim)
  wallClock(m)
  // Textured rubber inset for the strength area. Narrow metal thresholds
  // define a neat boundary where the mat meets the limestone.
  const x0=15.829,z0=18.841,w=4.462,d=5.884
  for(let row=0;row<6;row++)for(let k=0;k<5;k++){
    const grey=.202+.021*m.random()
    const tile=finish('rug',[grey,grey*1.038,grey*1.083],2.64+m.random()*.13,.09)
    // Sink the rubber 1mm into the oak floor: the mat base must not share
    // the floor's top plane, or the exposed edges can depth-fight.
    m.box(x0+(k+.5)*w/5,.006,z0+(row+.5)*d/6,w/5-.0012,.014,d/6-.0012,tile,.0011)
  }
  m.box(x0+w+.009,.0056,z0+d/2,.018,.0132,d,t.raw,.002)
  m.box(x0+w/2,.0056,z0+d+.009,w+.037,.0132,.018,t.raw,.002)
  // A structural ceiling, a set-back lighting slot and matte oak planks.
  m.box(centre,h+.188,depth,r-l+.398,.376,s-n+.29,t.plaster)
  // West eave: x 14.9335..15.665, i.e. 0.7315m past the glazing plane at
  // x=15.665; the trim beam below reaches x=14.905 (0.76m). The main roof
  // only reaches x=15.466. Sound/Droplets/Rain/hydro share the 0.785m
  // (x=14.88) weather line; keep them in sync if the eave moves.
  m.box(l-.366,h+.207,depth-.023,.731,.279,s-n+.10,t.slate)
  m.box(l-.38,h+.038,depth,.76,.056,s-n+.05,t.trim)
  const cx=centre-.023
  for(let i=0;i<35;i++){
    const wood=finish('wood',[.459+m.random()*.041,.374+m.random()*.035,.28+m.random()*.048],.576,.167)
    m.box(cx+(i-17)*.209,2.976,depth,.2057,.057,s-n-.525,wood)
  }
  for(const z of [n+.226,s-.226])m.box(centre,2.98,z,r-l-.437,.013,.022,t.diode)
  for(const x of [l+.212,r-.234])m.box(x,2.975,depth,.024,.015,s-n-.479,t.diode)
  for(const [x,z,intensity] of [
    [16.83,19.96,.79],[18.62,19.96,.84],[20.63,19.96,.927],[22.63,19.96,.669],
    [17.23,22.44,.965],[19.56,22.44,.839],[21.827,22.44,.913],
    [17.23,24.86,.614],[19.56,24.86,.818],[21.827,24.86,.389]
  ]){
    // The trim is a hollow cup; its outer wall and lip must face away from
    // the fitting, toward the ceiling void and the room below.
    outwardTurn(m,x,2.884,z,[[.048,.065],[.049,.009],[.046,.002],[.041,.002],[.036,.004],[.032,.016]],t.black,24)
    m.turn(x,2.884,z,[[0,.001],[.028,.002],[.037,.005]],t.diode,24)
    // Explicit fitting: [x, y, z, final power, profile, radius]. Recessed
    // ceiling downlight: downward cone, 6.6cm effective source.
    lights.push([x,2.864,z,intensity*1.29*1.72,1,.066])
  }
  // Two offset banks of low-iron glass with anodized frames.
  for(const x of [l,l+2.53,l+5.091,r-.036]){
    m.box(x,1.5,s,.072,3.002,.147,t.black,.004)
    m.box(x,1.52,s-.075,.016,2.919,.005,t.bronze)
  }
  for(const z of [n+.021,n+2.234,n+4.91,s-.032]){
    m.box(l,1.5,z,.138,3.003,.065,t.black,.004)
    m.box(l+.068,1.49,z,.007,2.91,.013,t.bronze)
  }
  for(const y of [.038,2.957]){
    m.box(centre,y,s,r-l,.087,.147,t.black,.003)
    m.box(l,y,depth,.147,.087,s-n+.041,t.black,.003)
  }
  // Three concealed linear luminaires between the west sill mullions give
  // grazing light on the runners, the flywheel and the underside of the bench.
  for(const [z,length] of [[20.177,1.437],[22.254,2.21],[24.765,1.737]]){
    m.box(l+.082,.077,z,.026,.036,length+.046,t.bronze,.004)
    m.box(l+.096,.081,z,.005,.013,length,t.diode,.002)
    // Concealed linear strip: omni, but never the .148 fabric-shade stop.
    lights.push([l+.169,.136,z,.231*1.58,0,.12])
  }
  for(let i=0;i<7;i++){
    m.box(l-.181,1.503,n+.042+i*.105,.163,2.975,.035,t.trim,.003,.261)
  }
  // Three frameless mirrored panels above protective ash skirting.
  const mw=1.234,mc=17.91
  m.box(mc,1.462,n+.033,3*mw+.127,2.266,.065,t.smoked,.009)
  m.box(mc,.183,n+.029,3*mw+.163,.35,.058,t.oak)
  for(let k=-1;k<=1;k++){
    const x=mc+k*mw
    m.box(x,1.462,n+.069,mw-.001,2.17,.012,t.raw,.003)
    m.box(x,1.462,n+.078,mw-.005,2.164,.007,t.mirror,.002)
  }
  m.box(mc,2.574,n+.057,3*mw+.108,.031,.047,t.bronze,.005)
  m.box(mc,2.56,n+.089,3*mw-.015,.014,.021,t.diode,.003)
  for(const x of [16.812,18.998])lights.push([x,2.494,n+.223,.337*1.58,0,.12])
  for(let k=0;k<17;k++)m.box(19.988+k*.109,h*.5,n+.024,.070,h-.03,.048,t.ash,.0028)
  // Just enough timber on the east wall to settle the pulley columns.
  m.box(r-.044,1.46,22.475,.087,2.71,2.085,t.smoked,.012)
  for(let i=0;i<22;i++)m.box(r-.105,1.455,21.497+i*.093,.043,2.632,.067,i%7===3?t.trim:t.ash,.003)
  m.box(r-.157,2.754,22.467,.076,.032,1.915,t.bronze,.005)
  m.box(r-.174,2.737,22.467,.024,.006,1.854,t.diode,.002)
  for(const z of [21.977,22.962])lights.push([r-.221,2.68,z,.247*1.58,0,.12])
}
export function gym(scene,U){
  openGallery(scene)
  room(scene,'Gym · gallery, ceiling, smoked mirrors and rubber floor',envelope)
  room(scene,'Gym · cycle and running deck',cardio)
  room(scene,'Gym · free weights, bench and cable station',strength)
  room(scene,'Gym · mobility and recovery',recovery)
  room(scene,'Gym · limestone court and bronze lighting',courtyard)
  room(scene,'Gym · west window pot',cornerPlant)
  plantAtrium(scene,U)
  pane(scene,l,depth,s-n,pi*.5)
  pane(scene,centre,s,r-l,0)
}
