import * as T from 'three'
import { mergeVertices } from 'three/addons/utils/BufferGeometryUtils.js'
import { Joinery } from '../Scene/interiorModel.js'
import { bank, edge, lower, upper, poolLength } from '../Scene/layout.js'
import { halls, jamb, entryHalf, sill, south } from '../Scene/plan.js'
import { drains } from '../Scene/hydroAtlas.js'

// The shell and this extra joinery share the family 1 codes. Keep 3 on
// every luminous lens so secondary rays and diffuse transport see them too.
function surface(id, intensity=0){
  return {id, scale:1, rgb:[1,1,1], gloss:.25, intensity}
}
const black=surface(1), bronze=surface(9), lens=surface(3,1), opal=surface(3,2)
const nosing=surface(10), cap=surface(11), cleft=surface(12), spill=surface(13)
const materials=Array.from({length:11},(_,id)=>surface(id))

// A sealed, black baffle seats in a 110 mm cutout. Only the underside of
// the diffuser emits. The shoulder behind it stops rays entering the roof.
const diffuser=new T.CircleGeometry(.044,20),backplate=new T.CircleGeometry(.053,20)
function downlight(m,x,y,z){
  m.turn(x,y,z,[[.043,.013],[.043,.001],[.046,-.003],[.049,-.004],
    [.062,-.004],[.065,-.002],[.065,.001],[.053,.001],[.053,.013]],black,20)
  m.part(diffuser,new T.Matrix4().makeRotationX(Math.PI/2).setPosition(x,y+.002,z),lens)
  m.part(backplate,new T.Matrix4().makeRotationX(-Math.PI/2).setPosition(x,y+.013,z),black)
}

// The light grid in bake.mjs specifies the optical axes. The old box
// placeholders were offset by up to 50 mm, and overlapped at the elbow.
function soffits(m,lights){
  const court=[1.34,4.61,6.235,8.74,11.43,13.94,15.47].map(x=>[x,-10.86])
  const suite=Array.from({length:8},(_,i)=>[6.36+i*1.207,-10.04])
  const lounge=[1.7,3.94,5.55,6.84,8.43,10.5].map(x=>[x,17.54])
  const wing=[]
  for(let z=-10.35;z<south;z+=2.46)wing.push([15.27,z])
  const corner=wing.shift()
  court.push(corner)
  suite.push(corner)
  for(const [x,y,z,power] of [[.668,3.971,-11.011,5.18],[1.91,3.971,-11.011,6.31],
    [5.955,7.468,-11.105,3.18],[15.443,7.468,-11.105,2.91]]){
    const holes=y>5?suite:court
    holes.push([x,z])
    lights.push([x,y-.051,z,power,1,.055])
  }
  function board(x0,x1,z0,z1,y,depth,holes){
    const shape=new T.Shape()
    shape.moveTo(x0,z0).lineTo(x1,z0).lineTo(x1,z1).lineTo(x0,z1).closePath()
    for(const [x,z] of holes){
      const hole=new T.Path()
      hole.absarc(x,z,.055,0,Math.PI*2,false)
      shape.holes.push(hole)
      downlight(m,x,y,z)
    }
    const panel=new T.ExtrudeGeometry(shape,{depth,bevelEnabled:false,curveSegments:10})
    m.part(panel,new T.Matrix4().makeRotationX(Math.PI/2).setPosition(0,y+depth,0),materials[2])
  }
  // A butt joint leaves just one underside at the return of each L.
  board(.02,15.78,sill+.01,-10.14,3.971,.074,court)
  board(4.1,16,sill,-9.64,7.468,.062,suite)
  board(14.94,15.665,-10.14,south+.14,3.97,.066,wing)
  board(14.94,15.665,-9.64,south+.14,7.45,.066,wing)
  board(.24,12.5,17.25,18.606,7.19,.06,lounge)
}

// Local X follows the edge, +Z faces the rain. The section is in (out,
// up) coordinates. A folded return gives the metal thickness at eye level
// without a row of narrow, independently reflecting trim strips.
function section(m,start,end,points,material=black){
  const shape=new T.Shape(points.map(([out,up])=>new T.Vector2(-out,up)))
  const g=new T.ExtrudeGeometry(shape,{depth:end-start,bevelEnabled:false})
  m.part(g,new T.Matrix4().makeRotationY(Math.PI/2).setPosition(start,0,0),material)
}

function flashing(m){
  // Outermost vertices at the rain origins in hydroAtlas.eaveSites: the
  // lower and upper court eaves, the terrace return and the two east-wing
  // flashing runs. The gym's west and south eaves use its own eave board
  // and roof edge (Gym.js), whose outer top edge is the outlet there.
  // At the garden return, the fascia ends 68 mm above the drip edge.
  function run(x,y,z,angle,length,reach,drop,top){
    m.group(x,y,z,angle,()=>{
      section(m,0,length,[[-.016,drop+.029],[.004,drop+.029],[.006,drop+.022],
        [.006,drop+.014],[reach-.004,.006],[reach,.003],[reach,0],
        [reach-.006,.001],[.002,drop+.011],[-.004,drop+.018]])
      // Folded cap seats against the existing roof, inside its top plane.
      section(m,0,length,[[-.023,top-.001],[.010,top-.001],[.014,top-.005],
        [.014,top-.023],[.011,top-.026],[-.006,top-.026],[-.006,top-.005]])
    })
  }
  run(-.08,4.046,-10.06,0,14.98,.034,0,4.439-4.046)
  run(4.06,7.53,-9.59,0,10.84,.026,0,7.84-7.53)
  run(12.67,7.25,17.18,Math.PI,12.617,.029,0,.30)
  run(14.9,3.97,-10.026,-Math.PI/2,28.746,.030,.068,4.434-3.97)
  run(14.9,7.45,-9.564,-Math.PI/2,28.284,.020,.068,7.834-7.45)
}

function channels(m){
  // The threshold channels retain the original 44 mm footprint and sit on
  // the predicted drip lines of the eaves that feed them (hydroAtlas.drains):
  // the exposed lower court eave, the upper rain-court eave and the terrace
  // eave. A pair of narrow intakes flank the removable spine. Keep the rails
  // below the old 8–9 mm crown and break the polished metal at each joint.
  for(const [start,end,y,z] of [[.42,4.32,.96,drains.courtLower],
    [4.30,15.42,.96,drains.courtUpper],[.42,12.16,3.7,drains.terrace]]){
    const length=end-start,n=Math.ceil(length/1.2),pitch=length/n
    m.group(start,y,z,0,()=>{
      m.box(length/2,-.002,0,length,.006,.044,black)
      for(const sign of [-1,1]){
        section(m,0,length,[[.016,.0003],[.016,.004],[.018,.005],
          [.021,.005],[.022,.004],[.022,.0003]].map(([a,b])=>[sign*a,b]))
      }
      for(let i=0;i<n;i++){
        section(m,i*pitch+.002,(i+1)*pitch-.002,[[-.006,0],[-.006,.004],
          [-.004,.005],[.004,.005],[.006,.004],[.006,0]])
        for(let j=0;j<4;j++){
          const at=pitch*(i+(j+.5)/4)
          m.box(at,.0019,0,.009,.002,.033,black)
        }
        if(i)m.box(i*pitch,.0024,0,.003,.003,.032,bronze)
      }
    })
  }
}

// Turn the extrusion up the jamb. The side-step of the pressure cap and
// the rubber bead are wider than the central spine where they grip glass.
function upright(m,x,z,base,top,profile,material){
  m.group(x,0,z,[0,0,Math.PI/2],()=>section(m,base,top,profile,material))
}

function mullion(m,x,y,z,w,h,d){
  const side=d<w,terrace=z>17
  const a=(side?d:w)/2,back=-(side?w:d)/2
  const pane=side?x-15.665:(terrace?18.6:sill)-z
  const jambX=terrace?6.2:jamb,travel=terrace?1.25:entryHalf
  const sliding=!side && (terrace || y<4) && Math.abs(Math.abs(x-jambX)-travel)<.03
  // Leave the outside track free for the sliding leaves, 36 mm away.
  const front=sliding?pane+.012:-back
  const edge=[[back,a-.003],[back+.003,a],[back+.013,a],[back+.016,a-.004],
    [front-.015,a-.004],[front-.012,a],[front-.003,a],[front,a-.003]]
  m.group(x,0,z,side?-Math.PI/2:0,()=>{
    const mirror=edge.slice().reverse().map(([depth,r])=>[depth,-r])
    upright(m,0,0,y-h/2,y+h/2,[...edge,...mirror],black)
    m.box(0,y,pane,2*a+.006,h-.014,.011,black)
  })
}

function screens(m){
  // Stand the battens off their wet lower shoe on concealed steel tongues.
  // Separate the two storeys at the concrete band instead of continuing
  // one piece of timber through both the slab and the underside lights.
  function screen(n,pitch,w,depth,base,top,corner=false){
    const length=(n-1)*pitch+w
    const a=w/2,r=.004
    // Two downlights overlap the first bay in plan. A shallow back rail
    // and two flush battens keep both 130 mm bezel circles unobstructed.
    const rail=corner?.034:depth*.714+.018
    for(const y of [base+.014,top-.014]){
      m.box(length/2,y,(rail-.018)/2,length+.012,.028,rail+.018,black,.002)
    }
    for(let j=0;j<n;j++){
      const x=a+pitch*j+(corner && j===1?.03:0)
      const d=corner && (j===0 || j===3)?.034:depth
      const profile=[[.017,-a+r],[.021,-a],[d-.005,-a],[d,-a+r],
        [d,a-r],[d-.005,a],[.021,a],[.017,a-r]]
      upright(m,x,0,base+.037,top-.036,profile,materials[7])
      for(const y of [base+.033,top-.032])m.box(x,y,corner?.024:depth*.41,w-.014,.014,corner?.012:depth*.54,black)
    }
  }
  m.group(2.52,0,-11.29,0,()=>screen(13,.076,.034,.20,1.011,3.971))
  for(let i=0;i<4;i++){
    const start=i%2===0?halls[i]+.19:halls[i+1]-1.55
    m.group(15.576,0,start,-Math.PI/2,()=>{
      screen(14,.096,.042,.239,.963,3.97,i===0)
      screen(14,.096,.042,.239,4.443,i===0?7.468:7.45,i===0)
    })
  }
}

function shellGeometry(m){
  const geometry=m.build()
  geometry.setAttribute('style',new T.Float32BufferAttribute(m.detail.filter((_,i)=>i%3===0),1))
  // Index the repeated vertices from ExtrudeGeometry. Matching every
  // attribute preserves sharp normals, texture seams and emitter IDs.
  return mergeVertices(geometry,.00001)
}

function slidingDoors(scene){
  scene.traverse(o=>{
    const terrace=o.name==='Sliding door'
    if(!terrace && o.name!=='Court sliding door')return
    const m=new Joinery()
    const x=terrace?6.2:jamb,width=terrace?1.25:entryHalf
    const z=(terrace?18.6:sill)+.036
    const bottom=terrace?3.733:.969,top=terrace?7.079:3.906
    o.geometry.computeBoundingBox()
    const sign=o.geometry.boundingBox.getCenter(new T.Vector3()).x>x?1:-1
    for(const a of [.021,width-.019]){
      const cx=x+sign*a,y=(bottom+top)/2
      m.box(cx,y,z,.038,top-bottom,.034,black,.003)
      m.box(cx,y,z,.041,top-bottom-.012,.012,black)
    }
    for(const y of [bottom+.013,top-.013]){
      m.box(x+sign*width/2,y,z,width-.07,.026,.031,black,.003)
    }
    // The pull sits on the free side of the moving pane. The opposite
    // face has a flush finger grip within the overlap of the two tracks.
    const grip=x+sign*(terrace?.091:.108),mid=terrace?4.875:2.17
    m.box(grip,mid,z+.066,.025,.74,.026,bronze,.009,0,2)
    for(const y of [mid-.328,mid+.328]){
      m.pipe([grip,y,z-.007],[grip,y,z+.009],.022,black,.022,16)
      m.pipe([grip,y,z+.008],[grip,y,z+.058],.011,bronze,.011,12)
      m.pipe([grip,y,z-.009],[grip,y,z-.006],.016,bronze,.016,16)
    }
    const cx=x+sign*.021
    for(const dir of [-1,1]){
      m.box(cx+dir*.013,mid,z-.019,.005,.274,.007,bronze,.001)
      m.box(cx,mid+dir*.134,z-.019,.022,.006,.007,bronze,.001)
    }
    // Retain the four existing meshes, names and rig transforms.
    o.geometry=shellGeometry(m)
  })
}

function lanterns(m,lamps){
  for(const {x,y,z} of lamps){
    const ground=z>upper.start ? y-.28 : z<lower.start ? .96 :
      z<lower.end ? Math.ceil((lower.end-z)*lower.n/(lower.end-lower.start))*lower.rise/lower.n :
      z>0 ? .001 : 0
    const shoulder=y-.087
    m.box(x,ground+.009,z,.105,.02,.105,black,.004)
    m.box(x,(ground+shoulder)*.5,z,.073,shoulder-ground,.073,black,.005)
    m.box(x,shoulder-.012,z,.076,.006,.076,bronze,.001)
    m.box(x,shoulder+.006,z,.085,.012,.085,black,.002)
    // The fluted opal lens is visible on all four sides. Recess the
    // corner bars inside the overhanging cap to leave the path unobstructed.
    m.pipe([x,y-.076,z],[x,y+.071,z],.0305,opal,.0305,20)
    for(const a of [-1,1])for(const b of [-1,1])
      m.box(x+.034*a,y-.003,z+.034*b,.009,.151,.009,black,.0015)
    for(const h of [-.073,.069])m.pipe([x,y+h-.003,z],[x,y+h+.003,z],.036,bronze,.036,16)
    m.box(x,y+.077,z,.095,.015,.095,bronze,.003)
    m.box(x,y+.087,z,.102,.015,.102,black,.004)
  }
}

// Only the weather face of the stone needs a dressed edge. Three rings
// form a chipped 3–6 mm arris and the return into the mortar. The cut back
// is square, avoiding a full rounded box per stone behind the wall.
function block(m,l,r,b,t,z,depth){
  const a=.003+.0029*m.random()
  const rings=[],points=[],idx=[]
  for(const [inset,d] of [[0,0],[0,depth-a],[a,depth]]){
    rings.push([l+inset,b+inset,d],[r-inset,b+inset,d],
      [r-inset,t-inset,d],[l+inset,t-inset,d])
  }
  function quad(i,j,k,h){
    const n=points.length/3
    for(const p of [i,j,k,h])points.push(...rings[p])
    idx.push(n,n+1,n+2,n,n+2,n+3)
  }
  for(let i=0;i<8;i++){
    const j=i%4===3?i-3:i+1
    quad(i,j,j+4,i+4)
  }
  quad(8,9,10,11)
  quad(3,2,1,0)
  const g=new T.BufferGeometry()
  g.setAttribute('position',new T.Float32BufferAttribute(points,3))
  g.setAttribute('uv',new T.BufferAttribute(new Float32Array(points.length/3*2),2))
  g.setIndex(idx)
  g.computeVertexNormals()
  m.part(g,new T.Matrix4().makeTranslation(0,0,z),cleft)
}

// Split-faced courses have real shadow joints, recessed by the variation
// in the depth of each block. Return the cladding around the stair cheeks.
function courses(m,x0,x1,y0,y1,z,rows,pitch){
  const dy=(y1-y0)/rows
  for(let i=0;i<rows;i++){
    let l=x0
    while(l<x1){
      const width=pitch*(.78+.46*m.random())*(l===x0 && i%2 ? .55 : 1)
      const r=l+width+.34*pitch>x1 ? x1 : l+width
      const depth=.026+.013*m.random()
      block(m,l+.0025,r-.0025,y0+dy*i+.002,y0+dy*(i+1)-.002,z-.009,depth)
      l=r
    }
  }
}

function garden(m,lights){
  courses(m,-.049,4.028,-.014,1.177,-2.58,5,.69)
  courses(m,7.062,15.6,-.014,1.007,-2.91,4,.69)
  m.group(4.03,0,-2.58,Math.PI/2,()=>courses(m,0,2.41,-.014,1.177,0,5,.65))
  m.group(7.06,0,-2.91,-Math.PI/2,()=>courses(m,-2.08,0,-.014,1.007,0,4,.65))
  m.group(.18,0,-5,Math.PI/2,()=>courses(m,0,6.32,.953,1.297,0,2,.61))
  m.box(-.045,1.316,-8.20,.522,.039,6.45,cap,.006)
  m.group(13.2,0,0,-Math.PI/2,()=>courses(m,0,9.077,-.01,.518,0,2,.74))
  m.box(13.29,.533,4.54,.26,.038,9.09,cap,.006)
  for(const [layout,l,r,dir] of [[upper,.95,9.65,1],[lower,4.03,7.06,-1]]){
    const {start,end,n,rise}=layout
    for(let j=0;j<n;j++){
      const y=(j+1)*rise/n,z=(dir>0?start:end)+dir*j*(end-start)/n
      // The stone overhang is below the contact plane except for a 2 mm
      // eased rim. A bronze fillet sits in the shadow under the drip lip.
      m.box((l+r)*.5,y-.021,z+.004*dir,r-l,.046,.054,nosing,.005)
      m.box((l+r)*.5,y-.049,z-.005*dir,r-l-.012,.009,.011,bronze,.001)
      m.box((l+r)*.5,y+.001,z+.048*dir,r-l-.038,.0025,.011,black,.001)
    }
  }
  // Recessed step lights beneath the caps on the five pairs of plinths.
  // The hood shields the lens from above, leaving a pool on the tread.
  for(const z of [9.45,10.48,11.48,12.47,13.30]){
    const y=Math.ceil(upper.n*(z-upper.start)/(upper.end-upper.start))*upper.rise/upper.n
    for(const x of [1.65,9.01]){
      const cx=x+(x<5?.158:-.158),cz=z-.14
      m.box(cx,y+.17,cz-.004,.206,.072,.017,black,.005)
      m.box(cx,y+.161,cz-.013,.145,.016,.009,lens,.002)
      m.box(cx,y+.184,cz-.021,.196,.022,.032,black,.003)
      lights.push([cx,y+.137,cz-.034,.224,1,.059])
    }
  }
}

function facade(m,lights){
  courses(m,.282,2.466,.968,3.969,-11.2,18,.49)
  courses(m,6.047,6.38,.968,3.969,-11.12,17,.67)
  courses(m,15.073,15.865,.968,3.969,-11.12,17,.53)
  courses(m,5.665,6.275,4.446,7.463,-11.29,12,.85)
  courses(m,14.935,15.407,4.446,7.463,-11.29,12,.85)
  for(const z of halls.slice(1)){
    m.group(15.41,0,z,-Math.PI/2,()=>{
      for(const y of [.96,4.44])courses(m,-.178,.178,y+.006,y+3.002,0,12,.86)
    })
  }
  for(const [x,w] of [[.185,.37],[12.005,.55]]){
    m.group(x+w,0,17.96,Math.PI,()=>courses(m,0,w,3.735,7.188,0,13,.9))
  }
  soffits(m,lights)
  for(const [x,z] of [[.668,-10.975],[1.91,-10.975]]){
    m.pipe([x,.957,z],[x,.966,z],.057,black,.057,20)
    m.pipe([x,.965,z],[x,.969,z],.047,bronze,.047,20)
    m.pipe([x,.968,z],[x,.970,z],.032,lens,.032,20)
    lights.push([x,1.011,z,.59,0,.062])
  }
  flashing(m)
  channels(m)
  screens(m)
}

// Local Z follows the sheared weir at x + bank*z = 0. Stay outside the
// basin traced by the water shader, including at the sealed ends. Its
// underwater pane and this wet top share the same seven expansion joints.
function pool(m){
  const scale=Math.hypot(1,bank),angle=-Math.atan(bank)
  const span=poolLength*scale
  const panel=span/7
  m.group(0,0,0,angle,()=>{
    for(let j=0;j<7;j++){
      const z=(j+.5)*panel
      m.box(-.033,-.051,z,.066,.1,panel-.003,spill,.0025)
      m.box(-.068,-.624,z,.014,1.146,panel-.003,spill,.002)
      if(j>0)m.box(-.035,-.602,z-panel*.5,.068,1.198,.003,black)
    }
    m.box(-.074,-1.197,span*.5,.058,.048,span,black,.005)
  })
  // Pool-side coping, separate stones with rounded edges on the long
  // diagonal and cut returns on the landings.
  m.group(edge,0,0,angle,()=>{
    const n=11,pitch=(span-.158)/n
    for(let i=0;i<n;i++)m.box(.106,-.018,.055+(i+.5)*pitch,.217,.045,pitch-.004,cap,.004)
  })
  for(const [z,start,end] of [[-.108,0,edge],[poolLength+.108,.014,edge-bank*poolLength]]){
    const n=Math.ceil((end-start)/.89),pitch=(end-start)/n
    for(let i=0;i<n;i++)m.box(start+(i+.5)*pitch,-.019,z,pitch-.004,.045,.219,cap,.004)
  }
}

export function masonry(scene,U){
  const shell=scene.getObjectByName('Stone piers, architectural lighting and warm cedar soffits')
  const m=new Joinery(),lights=[]
  // Blockwork exports one 24-vertex cuboid per component.
  const {center,extent,style}=shell.geometry.attributes
  for(let i=0;i<style.count;i+=24){
    const x=center.getX(i),y=center.getY(i),z=center.getZ(i)
    const w=2*extent.getX(i),h=2*extent.getY(i),d=2*extent.getZ(i),type=style.getX(i)
    if(type===10 || type===2 || type===3 || type===7)continue
    if(type===9 && h>2.8)continue
    if(type===1 && h>2.8){
      mullion(m,x,y,z,w,h,d)
      continue
    }
    if((type===1 || type===9) && (Math.abs(z+9.968)<.01 || Math.abs(z-17.057)<.01))continue
    if(type===1 && Math.abs(z+11.36)<.001 && y<1.02){
      // The fixed sill ends 7 mm before the passing sash.
      m.box(x,y,sill-.033,w,h,.09,black,.003)
      continue
    }
    const r=Math.min(.26*Math.min(w,h,d),type===1 ? .0025 : type===5 ? .014 : .006)
    m.box(x,y,z,w,h,d,materials[type],r)
  }
  facade(m,lights)
  garden(m,lights)
  lanterns(m,U.lamps.value)
  pool(m)
  shell.geometry=shellGeometry(m)
  slidingDoors(scene)
  return lights
}
