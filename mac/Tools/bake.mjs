// Offline mesh and weather field exporter for the native Metal renderer.
import * as T from 'three'
import fs from 'node:fs'
import {resolve} from 'node:path'
import {estate} from '../Scene/estate.js'
import {assets} from '../Scene/assets.js'
import {inPool} from '../Scene/layout.js'
import {gym} from '../Models/Gym.js'
import {linen} from '../Models/Linen.js'
import {kitchen} from '../Models/Kitchen.js'
import {lived} from '../Models/Lived.js'
import {gallery} from '../Models/Gallery.js'
import {masonry} from '../Models/Masonry.js'
import {palms} from '../Models/Palms.js'
import {ferns} from '../Models/Ferns.js'
import {orchids} from '../Models/Orchids.js'
import {monstera} from '../Models/Monstera.js'
import {canopy} from '../Models/Canopy.js'
import {pinnae} from '../Models/Pinnae.js'
import {laminae,leafDimensions} from '../Models/Lamina.js'
import {ridge} from '../Models/Ridge.js'
import {bluffGarden} from '../Models/BluffGarden.js'
import {parapet} from '../Models/Parapet.js'
import {margin} from '../Models/Margin.js'
import {grove} from '../Models/Grove.js'
import {halls} from '../Scene/plan.js'
import {contactAtlas,eaveSites} from '../Scene/hydroAtlas.js'

const folder=resolve(process.argv[2]||'.mac-build/scenery')
fs.mkdirSync(folder,{recursive:true})
const write=(name,data)=>fs.writeFileSync(resolve(folder,name),data)
const scene=new T.Scene(),U={lamps:{value:[]}}
estate(scene,U)
gym(scene,U)
linen(scene,U)
kitchen(scene,U)
lived(scene,U)
gallery(scene,U)
const facadeLights=masonry(scene,U)
palms(scene,U)
ferns(scene,U)
orchids(scene,U)
monstera(scene,U)
canopy(scene,U)
grove(scene,U)
ridge(scene,U)
bluffGarden(scene,U)
parapet(scene,U)
margin(scene,U)
const curvedBlades=laminae(scene)
const convertedFerns=pinnae(scene)
console.log(curvedBlades,'broadleaf contours,',convertedFerns.length,'fern beds')
scene.updateMatrixWorld(true)

// Draw families 0 ground, 1 masonry, 2 furniture, 3 stone, 4 plants,
// 5 forest, 8 pool, 9 sea, 10 posts, 11 window panes.
const panes=[]
function pane(name,x,y,z,w,h,rot,rig=0){
  const mesh=new T.Mesh(new T.PlaneGeometry(w,h))
  mesh.name=name
  mesh.position.set(x,y,z);mesh.rotation.y=rot
  mesh.userData={pane:true,rig}
  mesh.updateMatrixWorld()
  scene.add(mesh)
}
for(const [left,right,centre,y0,y1,z,width,start] of [
  [.54,12.1,6.2,3.72,7.12,18.6,1.25,1],
  [2.48,15.11,9.075,.97,3.963,-11.352,1.025,3]
]){
  for(const sign of [-1,1]){
    const edge=sign>0?right:left
    const near=centre+sign*width,y=(y0+y1)/2
    pane('Fixed glass',(edge+near)*.5,y,z,Math.abs(edge-near),y1-y0,0)
    pane('Door glass',centre+sign*width/2,y,z+.036,width,y1-y0,0,start+Number(sign>0))
  }
}
pane('Suite glass',10.67,5.98,-11.352,8.84,2.967,0)
for(const y of [.96,4.44])for(let i=0;i<4;i++)
  pane('Bay glass',15.665,y+1.5,(halls[i]+halls[i+1])*.5,halls[i+1]-halls[i],3.,Math.PI/2)

const lights=[]
function light(x,y,z,power,profile=0,radius=.06){
  if(![x,y,z,power].every(Number.isFinite)||power<=0)return
  lights.push([x,y,z,power,profile,radius,0,0])
}
for(const args of facadeLights)light(...args)
for(const v of U.lamps.value)light(v.x,v.y,v.z,.59,2,.092)
for(const arr of [[1.12,1.49,23.28,.95],[4.62,1.31,25.28,.67],[3.38,3.36,21.78,2.4],
  [6.19,3.38,20.36,1.92],[6.19,3.38,24.77,1.93],[9.75,2.04,21.94,1.22],
  [8.72,1.92,21.94,.95],[10.78,1.92,21.94,.95],[10.28,3.33,24.26,2.21],
  [.89,3.19,20.97,.78],[.89,3.19,23.52,.88],[11.82,3.19,23.96,1.1],[11.82,3.19,20.12,.89]]){
  const [x,y,z,w]=arr
  light(x,y+3.7,z,w,y>1.9?1:0,y>3?.067:.18)
}
for(const z of [17.54,-10.86]){
  for(const x of (z>0?[1.7,3.94,5.55,6.84,8.43,10.5]:[1.34,4.61,6.235,8.74,11.43,13.94,15.47]))light(x,z>0?7.124:3.911,z,.93,1,.067)
}
for(let z=-10.35;z<18.58;z+=2.46)for(const h of [3.93,7.417])light(15.27,h,z,1.316,1,.065)
for(let j=0;j<8;j++)light(6.36+j*1.207,7.41,-10.04,1.26,1,.067)
const groups=[],entries=[]
scene.traverse(m=>{
  if(!m.isMesh||!m.visible)return
  const name=m.name,g=m.geometry,a=g.attributes
  let family=3,rig=0,clear=false,variant=0
  if(m.userData.pane){family=11;clear=true;rig=m.userData.rig}
  else if(name==='Storm swell')family=9
  else if(name==='Infinity pool')family=8
  else if(m.userData.paving)family=0
  else if(a.style){
    family=1
    if(name==='Sliding door'||name==='Court sliding door'){
      g.computeBoundingBox()
      const terrace=name==='Sliding door'
      rig=(terrace?1:3)+Number(g.boundingBox.getCenter(new T.Vector3()).x>(terrace?6.2:9.075))
    }
  }
  else if(a.skin){family=4;rig=5}
  else if(a.habit){family=5;rig=5}
  else if(a.tint){
    family=2
    for(const [x,y,z,w] of m.userData.fittings??[])if(w>0)light(x+m.position.x,y+m.position.y,z+m.position.z,
      w*(y>2.82?1.72:1.58),y>2.82?1:0,y>2.82?.066:.148)
  }
  else if(g.type==='BoxGeometry'){family=10;variant=Number(g.parameters.width<.08)}
  entries.push({m,family,rig,clear,variant})
})
// One bottom-level AS per rigid body. The rain curtain, animated sea and
// transparent media have dedicated passes and never block skylight rays.
entries.sort((a,b)=>Number(a.clear)-Number(b.clear)||Number([8,9].includes(a.family))-Number([8,9].includes(b.family))||a.rig-b.rig||a.family-b.family)
const f16=T.DataUtils.toHalfFloat
const vertexFile=fs.openSync(resolve(folder,'vertices.dat'),'w'),indexFile=fs.openSync(resolve(folder,'triangles.dat'),'w')
let nv=0,ni=0
const toByte=a=>Math.min(255,Math.max(0,Math.round(a*255)))
const box=new T.Box3(),q=new T.Vector3(),norm=new T.Vector3(),nm=new T.Matrix3()
const finite=a=>Number.isFinite(a)?a:0
for(const {m,family,rig,clear,variant} of entries){
  const g=m.geometry,a=g.attributes,n=a.position.count
  const vb=Buffer.alloc(n*48),f32=new Float32Array(vb.buffer,vb.byteOffset,n*12),u16=new Uint16Array(vb.buffer,vb.byteOffset,n*24)
  const col=a.tint||a.skin||a.habit
  const span=family===4?leafDimensions(g):null
  nm.getNormalMatrix(m.matrixWorld)
  box.makeEmpty()
  const d=a.detail,skin=a.incident,flex=a.flex||a.motion||a.stepData
  for(let i=0;i<n;i++){
    q.fromBufferAttribute(a.position,i).applyMatrix4(m.matrixWorld)
    norm.fromBufferAttribute(a.normal,i).applyNormalMatrix(nm)
    if(norm.lengthSq()<.0001)norm.set(0,1,0)
    if(!Number.isFinite(q.x+q.y+q.z+norm.x+norm.y+norm.z))throw Error('Invalid mesh '+m.name)
    box.expandByPoint(q)
    const j=i*12,v=i*24
    f32[j]=q.x; f32[j+1]=q.y; f32[j+2]=q.z
    u16[v+6]=family;u16[v+7]=span?span.widths[i]:Math.round(a.style?.getX(i)??d?.getX(i)??variant)
    u16[v+8]=f16(norm.x);u16[v+9]=f16(norm.y);u16[v+10]=f16(norm.z);u16[v+11]=f16(span?span.lengths[i]:d?.getY(i)??.25)
    f32[j+6]=finite(a.uv?.getX(i));f32[j+7]=finite(a.uv?.getY(i))
    for(let k=0;k<4;k++){
      vb[48*i+32+k]=col&&k<col.itemSize?toByte(col.getComponent(i,k)):255
      vb[48*i+36+k]=skin?toByte(skin.getComponent(i,k)):0
      const f=flex&&k<flex.itemSize?flex.getComponent(i,k):d&&k===0?d.getZ(i):0
      u16[v+20+k]=f16(finite(f))
    }
    if(a.center){
      for(let k=0;k<3;k++)u16[v+20+k]=f16(finite(a.extent.getComponent(i,k)))
    }
  }
  const idx=g.index?.array, count=idx?.length||n,ib=new Uint32Array(count)
  const flip=m.matrixWorld.determinant()<0
  if(count%3)throw Error(m.name+': Nontriangular mesh')
  for(let i=0;i<count;i+=3){
    for(let j=0;j<3;j++){
      const k=i+(flip&&j>0?3-j:j)
      ib[i+j]=nv+(idx?idx[k]:k)
      if(ib[i+j]>=nv+n)throw Error(m.name+': Index outside mesh')
    }
  }
  fs.writeFileSync(vertexFile,vb)
  fs.writeFileSync(indexFile,ib)
  groups.push({leaves:m.userData.leafCount,trees:m.userData.treeCount,name:m.name||(['Wet paving','Masonry','Interior','Slate'][family]??'Fixture'),family,rig,clear,
    first:ni,count,base:n,lo:box.min.toArray(),hi:box.max.toArray()})
  nv+=n;ni+=count
}
fs.closeSync(vertexFile);fs.closeSync(indexFile)
const locations=JSON.parse(fs.readFileSync(resolve('mac/Resources/route.json'),'utf8')).places
if(locations.length!==20||!locations[19].name.includes('健身'))throw Error('Missing gym position')
// World-space light bins for the deferred pass. The two-cell blending
// radius favours ceiling fixtures while excluding lights behind floors.
const bins=new Uint16Array(27*10*36*16).fill(65535)
for(let z=0;z<36;z++)for(let y=0;y<10;y++)for(let x=0;x<27;x++){
  const center=[(x+.5)*1.5-9,(y+.5)*1.5-3,(z+.5)*1.5-27]
  const close=[]
  lights.forEach(([px,py,pz,intensity,kind],idx)=>{
    const dx=px-center[0],dy=py-center[1],dz=pz-center[2]
    const d2=dx*dx+dz*dz+dy*dy
    if(d2>43||kind===1&&(dy< -1.09||dy>4.25))return
    const weight=intensity/(1+d2)*(kind===1?(.4+Math.max(0,dy)/Math.sqrt(.01+d2)):1.)
    close.push([idx,weight])
  })
  close.sort((a,b)=>b[1]-a[1])
  for(let j=0;j<Math.min(16,close.length);j++)bins[((z*10+y)*27+x)*16+j]=close[j][0]
}
write('light-grid.u16',bins)
const summary={stride:48,nv,ni,groups,lights,locations,assets:[...assets,'Gallery']}
write('scene.json',JSON.stringify(summary))
for(const name of assets)fs.copyFileSync(resolve('assets',name+'.png'),resolve(folder,name+'.png'))
for(const file of ['Gallery.png','Gallery.md'])fs.copyFileSync(resolve('mac/Resources',file),resolve(folder,file))
write('sea.rgba',U.seaDetail.value.image.data)
write('humidity.r8',U.humidity.value.image.data)
const hydro=contactAtlas(),pattern=[],seeds=[]
for(let j=0;j<hydro.waves.length;j+=4){
  const [x,z,phase,size]=hydro.waves.slice(j,j+4)
  seeds.push(x,z,phase,size,hydro.spread.get(phase)??0)
}
for(let j=0;j<hydro.events.length;j+=5){
  const [x,y,z,phase,size]=hydro.events.slice(j,j+5)
  pattern.push(x,y,z,phase,size,hydro.spread.get(phase)??0,inPool(x,z)?1:0)
}
write('rainSeeds.f32',new Float32Array(seeds))
write('splashes.f32',new Float32Array(pattern))
write('eaves.f32',new Float32Array(eaveSites()))
fs.copyFileSync(resolve('mac/Resources/route.json'),resolve(folder,'route.json'))
console.log(nv.toLocaleString(),'vertices,',(ni/3).toLocaleString(),'faces,',groups.length,'batches,',lights.length,'lights,',pattern.length/7,'precipitation contacts')
