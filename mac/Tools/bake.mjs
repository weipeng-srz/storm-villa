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
import {halls,batchRoomId,housePlan} from '../Scene/plan.js'
import {contactAtlas,eaveSites} from '../Scene/hydroAtlas.js'
import {collectLights,lightRecords,buildLightGrid,RADIUS2,GRID} from './light-audit.mjs'

const folder=resolve(process.argv[2]||'.mac-build/scenery')
fs.mkdirSync(folder,{recursive:true})
const write=(name,data)=>fs.writeFileSync(resolve(folder,name),data)
// Strictness switches. The defaults fail closed on data the exporter used to
// repair or drop silently; a tolerant run records the counts instead.
const env=process.env
const tolerant=env.CAPE_BAKE_TOLERANT==='1'
const limit=(name,fallback=0)=>{const v=Number(env[name]??fallback);return Number.isFinite(v)&&v>=0?v:fallback}
const maxDegenerate=limit('CAPE_BAKE_MAX_DEGENERATE')
const maxZeroNormals=limit('CAPE_BAKE_MAX_ZERO_NORMALS')
const maxRounded=limit('CAPE_BAKE_MAX_ROUNDED_DEGENERATE',-1)
const fail=(message)=>{throw Error('bake: '+message)}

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
scene.updateMatrixWorld(true)

// The light table comes from one shared module so the baker and the light
// auditor cannot drift. Fittings are world-space after the mesh position is
// added; six-element rows carry final power/profile/radius, four-element rows
// keep the legacy height-derived classification.
const rawLights={disabled:0,dropped:[]}
for(const args of facadeLights){
  const [x,y,z,power]=args
  if(![x,y,z,power].every(Number.isFinite)||power<=0)rawLights.dropped.push({source:'facade',args})
}
for(const v of U.lamps.value){
  if(![v.x,v.y,v.z].every(Number.isFinite))rawLights.dropped.push({source:'garden lamp',x:v.x,y:v.y,z:v.z})
}
scene.traverse(m=>{
  if(!m.isMesh||!m.visible)return
  for(const t of m.userData.fittings??[]){
    const [x,y,z,w,p,r]=t
    if(!(w>0)){rawLights.disabled++;continue}
    if(![x,y,z,w,p,r].filter(v=>v!==undefined).every(Number.isFinite))
      rawLights.dropped.push({source:m.name,row:t})
  }
})
if(rawLights.dropped.length)
  fail(`invalid light rows (${rawLights.dropped.length}): `+JSON.stringify(rawLights.dropped.slice(0,4)))
const collected=collectLights(scene,U,facadeLights)
const lights=lightRecords(collected.lights)
if(!lights.length)fail('light table is empty')
for(const row of lights){
  if(row.length!==8||!row.every(Number.isFinite)||row[3]<=0||row[5]<0)fail('invalid light record '+JSON.stringify(row))
}
const lightSourceCount={}
for(const l of collected.lights)lightSourceCount[l.source]=(lightSourceCount[l.source]??0)+1
// The table selection radius must stay identical to Light.metal: range2 = 29.
const LIGHT_RANGE2=29
if(RADIUS2!==LIGHT_RANGE2)fail(`light-audit RADIUS2=${RADIUS2} does not match Light.metal range2 = 29`)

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
  else if(a.tint)family=2
  else if(g.type==='BoxGeometry'){family=10;variant=Number(g.parameters.width<.08)}
  const vegetation=rig===5
  if(vegetation&&family!==4&&family!==5)fail(`${name}: rig 5 must be foliage`)
  if((family===4||family===5)&&!vegetation)fail(`${name}: foliage must use rig 5`)
  entries.push({m,family,rig,clear,variant})
})
// One bottom-level AS per rigid body. The rain curtain, animated sea and
// transparent media have dedicated passes and never block skylight rays.
entries.sort((a,b)=>Number(a.clear)-Number(b.clear)||Number([8,9].includes(a.family))-Number([8,9].includes(b.family))||a.rig-b.rig||a.family-b.family)
const f16=T.DataUtils.toHalfFloat
const vertexFile=fs.openSync(resolve(folder,'vertices.dat'),'w'),indexFile=fs.openSync(resolve(folder,'triangles.dat'),'w')
const deformFile=fs.openSync(resolve(folder,'deform.dat'),'w')
let nv=0,ni=0,leafFirst=null,leafCount=0,seenVegetation=false
const toByte=a=>Math.min(255,Math.max(0,Math.round(a*255)))
const box=new T.Box3(),q=new T.Vector3(),norm=new T.Vector3(),nm=new T.Matrix3()
const number=(value,what)=>{if(!Number.isFinite(value))fail(`${what} is not finite (${value})`);return value}

// Rigid-model back-face eligibility follows the exported index stream only:
// closed two-manifold shells with positive signed volume and non-thin
// materials may be drawn single-sided. Everything else stays double-sided.
const FORCE_TWO_SIDED=new Set([7,8,10,11,14]) // art, leaf, silk, tea, shade
const CULL_MIN_VOLUME=1e-9
function classifyCull(name,family,n,pos,kept,codeLocal){
  const mTris=kept.length/3
  const st={triangles:mTris,closedOutward:0,closedInverted:0,closedZeroVolume:0,open:0,forcedTwoSided:0,single:0,double:0,mixedQuads:0,components:0,boundaryEdges:0,nonManifoldEdges:0,misorientEdges:0}
  if(!mTris)return {order:kept,cull:0,cullRuns:null,stats:st}
  // Weld identical float32 positions so separate box faces and lathe seams share edges.
  const weld=new Map(),wid=new Int32Array(n)
  let wn=0
  for(let i=0;i<n;i++){
    const key=pos[i*12]+','+pos[i*12+1]+','+pos[i*12+2]
    let id=weld.get(key)
    if(id===undefined){id=wn++;weld.set(key,id)}
    wid[i]=id
  }
  const edges=new Map()
  for(let t=0;t<mTris;t++){
    const a=wid[kept[t*3]],b=wid[kept[t*3+1]],c=wid[kept[t*3+2]]
    if(a===b||b===c||c===a)continue
    for(const [u,v] of [[a,b],[b,c],[c,a]]){
      const lo=u<v?u:v,hi=u<v?v:u
      const key=lo*wn+hi
      let e=edges.get(key)
      if(!e){e={c:0,t0:t,t1:-1,d0:0,d1:0,more:null};edges.set(key,e)}
      e.c++
      if(e.c===1){e.t0=t;e.d0=u<v?1:-1}
      else if(e.c===2){e.t1=t;e.d1=u<v?1:-1}
      else (e.more??=[]).push(t)
    }
  }
  const parent=new Int32Array(mTris)
  for(let i=0;i<mTris;i++)parent[i]=i
  const find=x=>{while(parent[x]!==x){parent[x]=parent[parent[x]];x=parent[x]}return x}
  const union=(a,b)=>{a=find(a);b=find(b);if(a!==b)parent[b]=a}
  const bad=new Uint8Array(mTris)
  for(const e of edges.values()){
    if(e.c===1){st.boundaryEdges++;bad[e.t0]=1;continue}
    union(e.t0,e.t1)
    if(e.c===2){
      if(e.d0===e.d1){st.misorientEdges++;bad[e.t0]=1;bad[e.t1]=1}
    }else{
      st.nonManifoldEdges++;bad[e.t0]=1;bad[e.t1]=1
      for(const t of e.more){bad[t]=1;union(e.t0,t)}
    }
  }
  const comps=new Map()
  for(let t=0;t<mTris;t++){
    const r=find(t)
    let c=comps.get(r)
    if(!c){c={tris:[],bad:false};comps.set(r,c)}
    c.tris.push(t)
    if(bad[t])c.bad=true
  }
  const cls=new Uint8Array(mTris)
  for(const c of comps.values()){
    if(c.bad){st.open+=c.tris.length;continue}
    // Signed volume around the first vertex keeps small shells far from the
    // origin accurate. Positive volume = outward winding for three.js CCW.
    const i0=kept[c.tris[0]*3]
    const ox=pos[i0*12],oy=pos[i0*12+1],oz=pos[i0*12+2]
    let vol=0
    for(const t of c.tris){
      const a=kept[t*3],b=kept[t*3+1],d=kept[t*3+2]
      const ax=pos[a*12]-ox,ay=pos[a*12+1]-oy,az=pos[a*12+2]-oz
      const bx=pos[b*12]-ox,by=pos[b*12+1]-oy,bz=pos[b*12+2]-oz
      const cx=pos[d*12]-ox,cy=pos[d*12+1]-oy,cz=pos[d*12+2]-oz
      vol+=(ax*(by*cz-bz*cy)+ay*(bz*cx-bx*cz)+az*(bx*cy-by*cx))/6
    }
    if(vol>CULL_MIN_VOLUME){
      st.closedOutward+=c.tris.length
      for(const t of c.tris){
        if(family===2&&FORCE_TWO_SIDED.has(codeLocal[kept[t*3]])){st.forcedTwoSided++;continue}
        cls[t]=1
      }
    }else if(vol<-CULL_MIN_VOLUME)st.closedInverted+=c.tris.length
    else st.closedZeroVolume+=c.tris.length
  }
  st.components=comps.size
  // Keep every 6-index quad block (the unit ForestPanels scans) intact: a
  // block is single-sided only when both of its triangles qualify.
  const blocks=Math.floor(mTris/2),tail=mTris-blocks*2
  let singleBlocks=0
  for(let b=0;b<blocks;b++){
    const a=cls[b*2],c=cls[b*2+1]
    if(a&&c)singleBlocks++
    else if(a||c)st.mixedQuads++
  }
  st.single=singleBlocks*2
  st.double=mTris-st.single
  let order=kept,cullRuns=null,cull=0
  if(singleBlocks>0){
    order=new Uint32Array(mTris*3)
    let w=0
    for(let b=0;b<blocks;b++)if(cls[b*2]&&cls[b*2+1])for(let j=0;j<6;j++)order[w++]=kept[b*6+j]
    for(let b=0;b<blocks;b++)if(!(cls[b*2]&&cls[b*2+1]))for(let j=0;j<6;j++)order[w++]=kept[b*6+j]
    for(let j=0;j<tail*3;j++)order[w++]=kept[blocks*6+j]
    cull=1
    const total=mTris*3,single=singleBlocks*6
    cullRuns=[{first:0,count:single,back:true}]
    if(total>single)cullRuns.push({first:single,count:total-single,back:false})
  }
  return {order,cull,cullRuns,stats:st}
}

// Raster cutout proof for foliage. Triangles that can hit a fragment discard
// (Monstera holes, aged tears, the dormant atlas-alpha branch or the garden
// wing openings) are propagated through every shared-vertex component, so a
// triangle is always wholly safe or wholly cut. The renderer rasterises the
// two halves with a cutout-free pipeline and the normal cutout pipeline, each
// masking the other set in its vertex shader. This mirrors floraLeafGap,
// floraGroveGap and floraSpecimen in Botany.metal; add the corresponding
// condition here when a new cutout is introduced. The proof depends only on
// per-vertex attributes, so it is deterministic and can run at bake time.
function leafCutoutProof(vb,ib,n,base,family){
  if(family===5){
    return {risk:new Uint8Array(n).fill(1),safe:0,cut:ib.length/3}
  }
  const parent=new Int32Array(n),risk=new Uint8Array(n),attr=new Uint32Array(n)
  for(let i=0;i<n;i++){
    parent[i]=i
    const at=48*i
    const k=vb[at+32],age=vb[at+34],layer=vb[at+39]
    attr[i]=(vb[at+12]&255)|(k<<8)|(age<<16)|(layer<<24)
    risk[i]=layer!==3&&(k===5||(k>0&&k<6&&age/255>.71)||(k<=3&&layer===0))?1:0
  }
  function find(x){
    let r=x
    while(parent[r]!==r)r=parent[r]
    let c=x
    while(parent[c]!==c){const next=parent[c];parent[c]=r;c=next}
    return r
  }
  function union(a,b){
    a=find(a);b=find(b)
    if(a===b)return a
    parent[b]=a;risk[a]|=risk[b]
    return a
  }
  let safe=0,cut=0
  for(let j=0;j<ib.length;j+=3){
    const a=ib[j]-base,b=ib[j+1]-base,c=ib[j+2]-base
    if(a<0||a>=n||b<0||b>=n||c<0||c>=n)fail('leaf cutout proof: foliage index outside its vertex span')
    union(a,b);union(a,c)
    if(attr[a]!==attr[b]||attr[a]!==attr[c])risk[find(a)]=1
  }
  for(let i=0;i<n;i++)risk[i]=risk[find(i)]
  for(let j=0;j<ib.length;j+=3){
    const ra=risk[ib[j]-base],rb=risk[ib[j+1]-base],rc=risk[ib[j+2]-base]
    if(ra!==rb||ra!==rc)fail('leaf cutout proof: triangle crosses the safe/cut boundary')
    if(ra)cut++;else safe++
  }
  return {risk,safe,cut}
}

const report={
  version:2,
  geometry:{trianglesDropped:0,sourceDegenerate:0,worldRoundedDropped:0,zeroNormalsReplaced:0,nonFinite:0,negativeScaleMeshes:0,byGroup:[]},
  tint:{overVertices:0,overChannels:0,nonFinite:0,clamped:0},
  lights:{count:lights.length,dropped:rawLights.dropped.length,disabled:rawLights.disabled,bySource:lightSourceCount,loungeSource:collected.loungeSource,legacyFittings:collected.legacyFittings,explicitFittings:collected.explicitFittings,radius2:RADIUS2,slots:GRID.slots},
  route:{},
  wind:null,
  cull:{groups:0,singleSidedTriangles:0,doubleSidedTriangles:0,closedOutward:0,closedInverted:0,closedZeroVolume:0,open:0,forcedTwoSided:0,mixedQuads:0,negativeScaleMeshes:0,byGroup:[]}
}
let trianglesDropped=0,sourceDropped=0,roundedDropped=0,zeroNormalsReplaced=0,negativeScaleMeshes=0,interiorDoubleSided=0
let singleSidedTriangles=0,doubleSidedTriangles=0,classifiedDoubleSided=0,closedOutward=0,closedInverted=0,closedZeroVolume=0,openTris=0,forcedTwoSided=0,mixedQuads=0,cullGroups=0
const leafRiskChunks=[]
let leafRiskCount=0,leafSafeTriangles=0,leafCutTriangles=0

for(const {m,family,rig,clear,variant} of entries){
  const g=m.geometry,a=g.attributes,n=a.position.count
  const name=m.name||'(unnamed)'
  if(!Number.isInteger(n)||n<=0)fail(`${name}: empty position stream`)
  if(!a.normal)fail(`${name}: missing normals`)
  const vb=Buffer.alloc(n*48),f32=new Float32Array(vb.buffer,vb.byteOffset,n*12),u16=new Uint16Array(vb.buffer,vb.byteOffset,n*24)
  const isVeg=rig===5
  let wb=null,wf=null,wh=null,wb8=null
  if(isVeg){
    if(seenVegetation===false){seenVegetation=true;leafFirst=nv}
    if(leafFirst===null||nv!==leafFirst+leafCount)fail(`${name}: foliage vertex range is not contiguous`)
    wb=Buffer.alloc(n*32)
    wf=new Float32Array(wb.buffer,wb.byteOffset,n*8)
    wh=new Uint16Array(wb.buffer,wb.byteOffset,n*16)
    wb8=new Uint8Array(wb.buffer,wb.byteOffset,n*32)
  }else if(seenVegetation&&!clear&&family!==8&&family!==9){fail(`${name}: rigid mesh after foliage stream`) }
  const col=a.tint||a.skin||a.habit
  const span=family===4?leafDimensions(g):null
  const leafWidth=a.leafwidth,leafLength=a.leaflength
  const skin=a.incident,flex=a.flex||a.motion||a.stepData,d=a.detail
  const style=a.style
  nm.getNormalMatrix(m.matrixWorld)
  box.makeEmpty()
  const codeLocal=new Uint16Array(n)
  let zeroNormals=0
  for(let i=0;i<n;i++){
    const at=`${name} vertex ${i}`
    q.fromBufferAttribute(a.position,i).applyMatrix4(m.matrixWorld)
    number(q.x,at+' position.x');number(q.y,at+' position.y');number(q.z,at+' position.z')
    norm.fromBufferAttribute(a.normal,i).applyNormalMatrix(nm)
    number(norm.x,at+' normal.x');number(norm.y,at+' normal.y');number(norm.z,at+' normal.z')
    if(norm.lengthSq()<.0001){zeroNormals++;norm.set(0,1,0)}
    box.expandByPoint(q)
    const j=i*12,v=i*24
    f32[j]=q.x; f32[j+1]=q.y; f32[j+2]=q.z
    let styleCode=variant
    if(style){styleCode=style.getX(i);if(!Number.isFinite(styleCode))fail(at+' style is not finite')}
    let detailX=0,detailY=.25,detailZ=0
    if(d){detailX=d.getX(i);detailY=d.getY(i);detailZ=d.getZ(i);if(!Number.isFinite(detailX+detailY+detailZ))fail(at+' detail is not finite')}
    let code
    if(span){
      // family 4: nominal blade width in mm and blade length in metres.
      const widths=span.widths,lengths=span.lengths
      if(!widths||!lengths||widths.length<n||lengths.length<n)fail(`${name}: leaf dimensions do not cover the mesh`)
      code=leafWidth&&leafWidth.getX(i)>0?Math.round(leafWidth.getX(i)*1000):widths[i]
      if(!Number.isFinite(code))fail(at+' leaf width is not finite')
      u16[v+7]=code // original float-to-uint16 truncation
    }else{
      code=style?styleCode:d?detailX:variant
      if(!Number.isFinite(code)||code<0||code>65535)fail(at+' material code '+code+' is out of range')
      u16[v+7]=Math.round(code)
    }
    codeLocal[i]=u16[v+7]
    let normW=span?(leafLength&&leafLength.getX(i)>0?leafLength.getX(i):span.lengths[i]):d?detailY:.25
    if(!Number.isFinite(normW))fail(at+' gloss/length is not finite')
    u16[v+6]=family
    u16[v+8]=f16(norm.x);u16[v+9]=f16(norm.y);u16[v+10]=f16(norm.z);u16[v+11]=f16(normW)
    let u=0,uv=0
    if(a.uv){u=a.uv.getX(i);uv=a.uv.getY(i);if(!Number.isFinite(u+uv))fail(at+' uv is not finite')}
    f32[j+6]=u;f32[j+7]=uv
    let overTint=false
    for(let k=0;k<4;k++){
      let c=255
      if(col&&k<col.itemSize){
        const raw=col.getComponent(i,k)
        if(!Number.isFinite(raw))fail(at+` colour channel ${k} is not finite`)
        if(family===2&&k<3){
          if(raw>1+1e-6){
            report.tint.overChannels++
            if(!overTint){report.tint.overVertices++;overTint=true}
            if(tolerant)report.tint.clamped++
            else fail(`${name} tint channel ${k}=${raw} at vertex ${i} exceeds 1; normalise the palette`)
          }else if(raw<0)fail(`${at} tint channel ${k}=${raw} is negative`)
        }
        c=toByte(raw)
      }
      vb[48*i+32+k]=c
      let s=0
      if(skin&&k<skin.itemSize){s=skin.getComponent(i,k);if(!Number.isFinite(s))fail(at+` incident channel ${k} is not finite`)}
      vb[48*i+36+k]=toByte(s)
      let f
      if(flex&&k<flex.itemSize){f=flex.getComponent(i,k);if(!Number.isFinite(f))fail(at+` flex channel ${k} is not finite`)}
      else if(d&&k===0)f=detailZ
      else f=0
      u16[v+20+k]=f16(f)
    }
    if(a.center){
      const ext=a.extent
      if(!ext)fail(`${name}: center without extent`)
      for(let k=0;k<3;k++){
        const e=ext.getComponent(i,k);if(!Number.isFinite(e))fail(at+' extent is not finite')
        u16[v+20+k]=f16(e)
      }
    }
    if(wb){
      // 32-byte compact deformation stream; every field is the exact value
      // stored in MeshVertex (f16 bits are copied, not recomputed).
      wf[i*8]=f32[j];wf[i*8+1]=f32[j+1];wf[i*8+2]=f32[j+2]
      wh[i*16+6]=u16[v+8];wh[i*16+7]=u16[v+9];wh[i*16+8]=u16[v+10]
      wh[i*16+9]=u16[v+20];wh[i*16+10]=u16[v+21];wh[i*16+11]=u16[v+22]
      const layer=vb[48*i+39]
      if(layer>=128)fail(`${name}: layer ${layer} does not fit the compact wind stream (>=128)`)
      wb8[i*32+24]=vb[48*i+32]   // dye.x: kind / palm test
      wb8[i*32+25]=vb[48*i+33]   // dye.y: seed / hue
      wb8[i*32+26]=layer|(family===5?0x80:0) // layer + family in high bit
      wb8[i*32+27]=vb[48*i+35]   // dye.w: family 5 flutter
      wf[i*8+7]=f32[j+7]         // uv.y: family 4 palm delayed phase
    }
  }
  if(zeroNormals>maxZeroNormals) fail(`${name}: ${zeroNormals} zero-length normals (limit ${maxZeroNormals}); repair the source or set CAPE_BAKE_MAX_ZERO_NORMALS`)
  zeroNormalsReplaced+=zeroNormals
  const det=m.matrixWorld.determinant()
  const flip=det<0
  if(flip){negativeScaleMeshes++;report.cull.negativeScaleMeshes=negativeScaleMeshes}
  const rawIndex=g.index?.array
  const count0=rawIndex?rawIndex.length:n
  if(count0%3)fail(`${name}: nontriangular index count ${count0}`)
  // Build the triangle stream, validate every index, then drop zero-area
  // triangles measured on the exported float32 positions.
  const cullFamily=(family===1||family===2||family===3)&&!clear
  const kept=cullFamily?[]:null
  const out=cullFamily?null:new Uint32Array(count0)
  let outLen=0,dropped=0,sourceDegenerate=0,worldRounded=0
  const sourcePosition=a.position
  for(let i=0;i<count0;i+=3){
    let a,b,c
    if(rawIndex){
      if(flip){a=rawIndex[i];b=rawIndex[i+2];c=rawIndex[i+1]}
      else {a=rawIndex[i];b=rawIndex[i+1];c=rawIndex[i+2]}
    }else{
      if(flip){a=i;b=i+2;c=i+1}
      else {a=i;b=i+1;c=i+2}
    }
    if(a<0||a>=n||b<0||b>=n||c<0||c>=n)fail(`${name}: index outside [0,${n}) at triangle ${i/3}`)
    const ax=f32[a*12],ay=f32[a*12+1],az=f32[a*12+2]
    const ux=f32[b*12]-ax,uy=f32[b*12+1]-ay,uz=f32[b*12+2]-az
    const vx=f32[c*12]-ax,vy=f32[c*12+1]-ay,vz=f32[c*12+2]-az
    const nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx
    if(nx*nx+ny*ny+nz*nz<1e-20){
      // Distinguish a triangle that is degenerate in the source geometry
      // (a real modelling error) from one that only collapses after the
      // float32 world translate (a sliver from a rounded thin box, still
      // non-degenerate in local coordinates). The first fails the limit; the
      // second is filtered and reported as a rounding loss.
      const lax=sourcePosition.getX(a),lay=sourcePosition.getY(a),laz=sourcePosition.getZ(a)
      const lux=sourcePosition.getX(b)-lax,luy=sourcePosition.getY(b)-lay,luz=sourcePosition.getZ(b)-laz
      const lvx=sourcePosition.getX(c)-lax,lvy=sourcePosition.getY(c)-lay,lvz=sourcePosition.getZ(c)-laz
      const lnx=luy*lvz-luz*lvy,lny=luz*lvx-lux*lvz,lnz=lux*lvy-luy*lvx
      if(lnx*lnx+lny*lny+lnz*lnz<1e-20)sourceDegenerate++
      else worldRounded++
      dropped++;continue
    }
    if(cullFamily)kept.push(a,b,c)
    else {out[outLen++]=nv+a;out[outLen++]=nv+b;out[outLen++]=nv+c}
  }
  if(sourceDegenerate>maxDegenerate)fail(`${name}: ${sourceDegenerate} zero-area triangles in the source geometry (limit ${maxDegenerate}); fix the source or set CAPE_BAKE_MAX_DEGENERATE`)
  const roundedLimit=maxRounded>=0?maxRounded:Math.max(32,Math.ceil(count0/3*5e-4))
  if(worldRounded>roundedLimit)fail(`${name}: ${worldRounded} triangles collapse only after the float32 world translate (limit ${roundedLimit}); check thin rounded boxes or set CAPE_BAKE_MAX_ROUNDED_DEGENERATE`)
  if(dropped){trianglesDropped+=dropped;sourceDropped+=sourceDegenerate;roundedDropped+=worldRounded}
  let ib,cullRuns=null,cull=0
  const label=m.name||(['Wet paving','Masonry','Interior','Slate'][family]??'Fixture')
  // 023: tag batches that belong to one room so the camera pass can filter
  // rooms by visible openings; -1 keeps shared structure always drawn.
  const bounds=[box.min.x,box.min.y,box.min.z,box.max.x,box.max.y,box.max.z]
  const room=family===2?batchRoomId(label,bounds,family):-1
  if(cullFamily){
    if(!kept.length)fail(`${name}: all triangles are degenerate`)
    if(room>=0){
      // Interior room shell: the camera is inside the closed volume, so
      // back-face culling would remove the walls facing the viewer (the
      // batch8 dark-interior regression). Keep the source order and draw the
      // whole group double-sided; only exterior shells may carry cullRuns.
      ib=new Uint32Array(kept.length)
      for(let i=0;i<kept.length;i++)ib[i]=nv+kept[i]
      const tris=kept.length/3
      classifiedDoubleSided+=tris
      interiorDoubleSided+=tris
      report.cull.byGroup.push({name,family,rig,verts:n,tris,cull:0,interior:1,single:0,double:tris,runs:null,
        closedOutward:0,closedInverted:0,closedZeroVolume:0,open:0,forcedTwoSided:0,mixedQuads:0})
    }else{
      const result=classifyCull(name,family,n,f32,kept,codeLocal)
      cullRuns=result.cullRuns;cull=result.cull
      if(cull)cullGroups++
      singleSidedTriangles+=result.stats.single
      doubleSidedTriangles+=cull?result.stats.double:0
      classifiedDoubleSided+=result.stats.double
      closedOutward+=result.stats.closedOutward
      closedInverted+=result.stats.closedInverted
      closedZeroVolume+=result.stats.closedZeroVolume
      openTris+=result.stats.open
      forcedTwoSided+=result.stats.forcedTwoSided
      mixedQuads+=result.stats.mixedQuads
      report.cull.byGroup.push({name,family,rig,verts:n,tris:result.stats.triangles,cull:cull?1:0,
        single:result.stats.single,double:result.stats.double,runs:cullRuns,
        closedOutward:result.stats.closedOutward,closedInverted:result.stats.closedInverted,
        closedZeroVolume:result.stats.closedZeroVolume,open:result.stats.open,
        forcedTwoSided:result.stats.forcedTwoSided,mixedQuads:result.stats.mixedQuads})
      ib=new Uint32Array(result.order.length)
      for(let i=0;i<result.order.length;i++)ib[i]=nv+result.order[i]
    }
  }else{
    if(!outLen)fail(`${name}: all triangles are degenerate`)
    ib=out.subarray(0,outLen)
  }
  fs.writeFileSync(vertexFile,vb)
  fs.writeFileSync(indexFile,ib)
  if(wb){
    fs.writeSync(deformFile,wb)
    leafCount+=n
  }
  if(rig===5){
    const proof=leafCutoutProof(vb,ib,n,nv,family)
    leafRiskChunks.push({offset:nv,risk:proof.risk})
    leafRiskCount+=n
    leafSafeTriangles+=proof.safe
    leafCutTriangles+=proof.cut
  }
  const group={leaves:m.userData.leafCount,trees:m.userData.treeCount,name:label,family,rig,clear,
    room,
    first:ni,count:ib.length,base:n,lo:box.min.toArray(),hi:box.max.toArray()}
  if(cull){group.cull=1;group.cullRuns=cullRuns}
  groups.push(group)
  report.geometry.byGroup.push({name:group.name,family,rig,verts:n,triangles:ib.length/3,degenerate:dropped,sourceDegenerate,worldRounded,zeroNormals,cull:cull?1:0})
  nv+=n;ni+=ib.length
}
fs.closeSync(vertexFile);fs.closeSync(indexFile);fs.closeSync(deformFile)
report.geometry.trianglesDropped=trianglesDropped
report.geometry.sourceDegenerate=sourceDropped
report.geometry.worldRoundedDropped=roundedDropped
report.geometry.zeroNormalsReplaced=zeroNormalsReplaced
report.geometry.negativeScaleMeshes=negativeScaleMeshes
if(leafFirst===null||!leafCount)fail('empty foliage stream')
if(leafRiskCount!==leafCount)fail(`leafcut.bin covers ${leafRiskCount} vertices, expected ${leafCount}`)
{
  const leafRisk=new Uint8Array(nv)
  for(const chunk of leafRiskChunks)leafRisk.set(chunk.risk,chunk.offset)
  write('leafcut.bin',Buffer.from(leafRisk.buffer,leafRisk.byteOffset,leafRisk.byteLength))
  report.leafCut={file:'leafcut.bin',bytes:nv,safeTriangles:leafSafeTriangles,cutTriangles:leafCutTriangles}
  console.log('leafcut:',nv.toLocaleString(),'vertices;',leafSafeTriangles.toLocaleString(),'cut-free triangles,',leafCutTriangles.toLocaleString(),'cutout triangles')
}
const deformSize=fs.statSync(resolve(folder,'deform.dat')).size
if(deformSize!==leafCount*32)fail(`deform.dat size ${deformSize} != ${leafCount*32}`)

const route=JSON.parse(fs.readFileSync(resolve('mac/Resources/route.json'),'utf8'))
if(route.version!==3)fail(`route.json version ${route.version} (expected 3)`)
if(!Array.isArray(route.places)||route.places.length!==20)fail('route.json must contain 20 places')
if(!route.places[19]?.name?.includes('健身'))fail('route.json is missing the gym position')
if(!Array.isArray(route.course)||route.course.length<2)fail('route.json course is empty')
if(!Array.isArray(route.plan?.halls)||route.plan.halls.length!==5)fail('route.json plan.halls must have 5 boundaries')
if(!Array.isArray(route.plan?.solids)||!Array.isArray(route.plan?.lounge))fail('route.json plan obstacles are missing')
for(const [i,p] of route.places.entries()){
  if(!p||typeof p.name!=='string'||!p.name.length||![p.u,p.v,p.yaw,p.pitch].every(Number.isFinite))
    fail(`route.json places[${i}] is invalid`)
}
const locations=route.places
report.route={version:route.version,places:locations.length,course:route.course.length,
  obstacles:route.plan.solids.length,lounge:route.plan.lounge.length,gymPlace:19}
// World-space light bins for the deferred pass. Room isolation and the 29 m
// selection radius match Light.metal's range2 test and 16-slot lookup.
const {bins}=buildLightGrid(collected.lights)
const expectedBins=GRID.nx*GRID.ny*GRID.nz*GRID.slots
if(bins.length!==expectedBins)fail('light grid has the wrong length')
let fullCells=0,usedCells=0
for(let b=0;b<GRID.nx*GRID.ny*GRID.nz;b++){
  let used=0
  for(let j=0;j<GRID.slots;j++){
    const id=bins[b*GRID.slots+j]
    if(id===65535)continue
    if(id>=lights.length)fail(`light grid cell ${b} slot ${j} references light ${id}`)
    used++
  }
  if(used)usedCells++
  if(used===GRID.slots)fullCells++
}
write('light-grid.u16',bins)
report.lights.grid={cells:GRID.nx*GRID.ny*GRID.nz,slots:GRID.slots,usedCells,fullCells}
const windMeta=leafCount?{file:'deform.dat',stride:32,first:leafFirst,count:leafCount,version:1}:null
if(windMeta){
  report.wind={...windMeta,bytes:deformSize,legacyReadBytesPerFrame:leafCount*48,packedReadBytesPerFrame:leafCount*32,savedBytesPerDirtyVertex:16,fullDirtySaving:leafCount*16}
}
report.cull.groups=cullGroups
report.cull.interiorDoubleSidedTriangles=interiorDoubleSided
report.cull.singleSidedTriangles=singleSidedTriangles
report.cull.doubleSidedTriangles=doubleSidedTriangles
report.cull.classifiedDoubleSidedTriangles=classifiedDoubleSided
report.cull.classifiedTriangles=singleSidedTriangles+classifiedDoubleSided
report.cull.closedOutward=closedOutward
report.cull.closedInverted=closedInverted
report.cull.closedZeroVolume=closedZeroVolume
report.cull.open=openTris
report.cull.forcedTwoSided=forcedTwoSided
report.cull.mixedQuads=mixedQuads
report.cull.negativeScaleMeshes=negativeScaleMeshes
report.cull.scope='family 1/2/3'
report.scene={nv,ni,triangles:ni/3,groups:groups.length,lights:lights.length,assets:[...assets,'Gallery']}
const summary={version:2,stride:48,nv,ni,groups,lights,locations,assets:[...assets,'Gallery']}
if(windMeta)summary.wind=windMeta
summary.lightTable={radius2:RADIUS2,slots:GRID.slots,cells:[GRID.nx,GRID.ny,GRID.nz],cell:GRID.cell}
summary.cull={singleSidedTriangles,doubleSidedTriangles,groups:cullGroups}
// 023: room/opening table for the camera-pass room filter (Visibility.swift).
const house=housePlan()
summary.house=house
report.house={rooms:house.rooms.length,openings:house.openings.length,doors:house.doors.length,
  taggedGroups:groups.filter(g=>g.room>=0).length,sharedGroups:groups.filter(g=>g.room<0).length}
write('scene.json',JSON.stringify(summary))
write('bake-report.json',JSON.stringify(report,null,1))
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
console.log('cull:',singleSidedTriangles.toLocaleString(),'single-sided,',doubleSidedTriangles.toLocaleString(),'double-sided of',cullGroups,'groups;',
  'inverted',closedInverted.toLocaleString(),'open',openTris.toLocaleString(),'forced',forcedTwoSided.toLocaleString(),
  'dropped',trianglesDropped,'(source',sourceDropped,'+ world rounding',roundedDropped+')')
console.log('wind:',windMeta?`${windMeta.file} ${deformSize.toLocaleString()} bytes (${leafCount.toLocaleString()} vertices x 32B)`:'none',
  '| tint over',report.tint.overVertices,'| zero normals',zeroNormalsReplaced,'| negative scale',negativeScaleMeshes)
