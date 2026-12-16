import { residence } from './residence.js'
import { buildings } from './architecture.js'
import { coast } from './coast.js'
import { createLounge } from './lounge.js'
import * as T from 'three'
import { lower, upper, bank, edge, poolLength } from './layout.js'
import { forest } from './forest.js'
import { garden } from './garden.js'

// Build batches by material so every stair, planter and shoreline can be
// a real solid with separate top / side UVs without hundreds of draw calls.
class Batch {
  constructor(parent,paving=false) {
    this.parent=parent; this.paving=paving
    this.xyz=[];this.st=[];this.steps=[];this.step=[0,0,0]
  }
  quad(a,b,c,d,uv=[0,0,1,0,1,1,0,1]){
    this.xyz.push(...a,...b,...c,...a,...c,...d)
    for(let i=0;i<6;i++)this.steps.push(...this.step)
    this.st.push(...uv.slice(0,6),...uv.slice(0,2),...uv.slice(4))
  }
  wall(x,z,u,v,y,h,uv){
    const span=Math.hypot(x-u,z-v)/3
    this.quad([x,y,z],[u,y,v],[u,h,v],[x,h,z],uv||[0,0,span,0,span,(h-y)/3,0,(h-y)/3])
  }
  flat(ax,az,bx,bz,cx,cz,dx,dz,y){
    const pts=[[ax,y,az],[bx,y,bz],[cx,y,cz],[dx,y,dz]]
    this.quad(...pts,pts.flatMap(([u,,v])=>[u/3,v/3]))
  }
  slab(x,z,u,v,y,base=-1.6){
    this.flat(x,v,u,v,u,z,x,z,y)
    this.wall(x,v,u,v,base,y)
    this.wall(u,v,u,z,base,y)
    this.wall(u,z,x,z,base,y)
    this.wall(x,z,x,v,base,y)
    this.flat(x,z,u,z,u,v,x,v,base)
  }
  add(){
    if(!this.xyz.length) return
    const geo=new T.BufferGeometry()
    geo.setAttribute('position',new T.Float32BufferAttribute(this.xyz,3))
    geo.setAttribute('uv',new T.Float32BufferAttribute(this.st,2))
    if(this.paving)geo.setAttribute('stepData',new T.Float32BufferAttribute(this.steps,3))
    geo.computeVertexNormals()
    const mesh=new T.Mesh(geo,new T.Material())
    mesh.userData.paving=this.paving
    this.parent.add(mesh)
    return mesh
  }
}

export function estate(scene,uniforms){
  const architecture=new T.Group(), ground=new T.Group()
  scene.add(architecture,ground)
  coast(architecture,uniforms)
  const pavement=new Batch(ground,true)
  const stone=new Batch(architecture)
  const L=poolLength, k=bank, W=edge
  // Displace a subdivided surface as well as the sub-pixel capillary normals.
  const poolGeo=new T.PlaneGeometry(W,L,272,288)
  const poolXYZ=poolGeo.getAttribute('position')
  for(let i=0;i<poolXYZ.count;i++){
    const z=poolXYZ.getY(i)+L/2
    poolXYZ.setXYZ(i,poolXYZ.getX(i)+W/2-k*z,0,z)
  }
  poolGeo.computeVertexNormals()
  const basin=new T.Mesh(poolGeo)
  basin.name='Infinity pool'
  ground.add(basin)
  // 6 cm overflow lip on the ocean side.
  stone.flat(-k*L-.07,L,-k*L,L,0,0,-.07,0,-.09)
  stone.wall(-k*L-.07,L,-.07,0,-4,-.09)
  pavement.flat(W-k*L,L,15.6,L,15.6,0,W,0,.001)
  pavement.wall(W-k*L,L,W,0,-1.6,0)
  pavement.slab(-.04,-2.92,15.6,0,0)
  pavement.slab(.01,L,14,upper.start,0)
  pavement.slab(.15,-11.352,15.6,lower.start,.96)
  pavement.slab(.24,upper.end,12.6,18.6,3.7)
  function stairs(x,u,{start,end,n,rise},up){
    const step=(end-start)/n
    for(let i=0;i<n;i++){
      const h=(up?i+1:n-i)*rise/n
      // Signed step number, actual tread height and riser Z. The light
      // follows this tread even at the last step of the opposite flight.
      pavement.step=[up?i+1:i-n,h,start+(up?i:i+1)*step]
      pavement.slab(x,start+i*step,u,start+(i+1)*step,h,Math.max(-.25,h-rise/n-.15))
    }
  }
  stairs(.95,9.65,upper,true)
  stairs(4.03,7.06,lower,false)
  stone.slab(-.05,-4.99,4.03,-2.58,1.18)
  stone.slab(7.06,-4.99,15.62,-2.91,1.01)
  stone.slab(-.28,-11.75,.18,-5,1.3)
  stone.slab(12.05,upper.end,12.92,18.6,4.06)
  stone.slab(.02,upper.end,.35,18.6,3.99)
  // The sunken beds sit between the high viewing deck and the garden
  // windows. Continue the masonry down to the cliff, including the narrow
  // sill recess. This also closes the view under the stair from the bath.
  stone.slab(13.2,.0,15.685,9.09,.52)
  stone.slab(10.535,8.952,12.968,13.535,.127)
  stone.slab(12.875,9.067,15.69,18.675,.197)
  stone.slab(12.851,8.955,13.225,9.143,.199)
  stone.slab(10.58,8.96,13.2,9.082,.225)
  stone.slab(15.519,9.09,15.679,18.675,.278)
  stone.slab(12.86,18.548,15.69,18.709,.291)
  stone.slab(15.54,-11.342,15.681,-4.98,.954)
  stone.slab(15.554,-4.982,15.675,0.,-.006)
  stone.slab(12.58,13.5,12.902,18.6,3.691)
  stone.slab(.97,upper.start,9.66,upper.end,.002,-1.62)
  for(let i=0;i<upper.n;i++){
    const z=upper.start+i*(upper.end-upper.start)/upper.n
    for(const x of [.02,9.65])stone.slab(x,z,x+.93,z+(upper.end-upper.start)/upper.n,(i+1)*3.7/upper.n+.17)
  }
  buildings(architecture)
  residence(architecture)
  createLounge(architecture)
  pavement.add()
  stone.add()
  uniforms.lamps.value=gardenLights()
  garden(architecture,uniforms)
  forest(architecture,uniforms)
}

function gardenLights(){
  const pts=[
    [.81,.28,-.67],[3.83,.28,-2.46],[7.25,.28,-2.73],[10.44,.28,-2.72],
    [13.03,.26,-2.72],[14.8,.26,-2.73],[.46,1.24,-6.15],[.46,1.24,-9.62],
    [7.66,1.24,-10.87],[12.26,1.24,-10.87],[14.8,1.24,-5.56],
    [12.99,.26,1.42],[12.99,.26,4.64],[12.99,.26,7.64],
    [.65,3.98,14.22],[.65,3.98,16.93],[11.83,3.98,14.22],[11.83,3.98,16.93],
    [4.11,.76,-3.81],[6.98,.76,-3.81],
    [.89,1.33,10.02],[9.7,1.33,10.02],[.89,3.27,12.22],[9.7,3.27,12.22]
  ]
  return pts.map(p=>new T.Vector3(...p))
}
