// Native furnishing pass. Joinery batches many unrelated objects together.
// Follow the indices of each panel or solid before removing it, so a corner
// inside a headboard or a hem below a drawer never gets cut off and left behind.
import * as T from 'three'
import { Joinery,kind } from '../Scene/interiorModel.js'
import { bed,nightstand } from './LinenBed.js'
import { dressing,looselyArrange } from './LinenWardrobe.js'
import { upholstery } from './LinenUpholstery.js'

function replace(room,select,make){
  const g=room.geometry,idx=g.index.array,{position:p,detail}=g.attributes
  const parent=Int32Array.from({length:p.count},(_,i)=>i)
  function root(i){
    while(parent[i]!==i){
      parent[i]=parent[parent[i]]
      i=parent[i]
    }
    return i
  }
  for(let j=0;j<idx.length;j+=3){
    const a=root(idx[j])
    parent[root(idx[j+1])]=a
    parent[root(idx[j+2])]=a
  }
  const removed=new Uint8Array(p.count)
  for(let i=0;i<p.count;i++){
    if(select(p.getX(i),p.getY(i),p.getZ(i),detail.getX(i)))removed[root(i)]=1
  }
  // Compact both buffers. The original UVs and the single list of practical
  // lights stay with the room. Added fabrics use the same local coordinates.
  const keep=[]
  for(let j=0;j<idx.length;j++)if(!removed[root(idx[j])])keep.push(idx[j])
  if(keep.length===idx.length)throw Error('Missing textile panels in '+room.name)
  const remap=new Int32Array(p.count)
  let n=0
  for(let i=0;i<p.count;i++)remap[i]=removed[root(i)]?-1:n++
  for(const [name,attr] of Object.entries(g.attributes)){
    const copy=new T.BufferAttribute(new attr.array.constructor(n*attr.itemSize),attr.itemSize,attr.normalized)
    for(let i=0;i<p.count;i++)if(remap[i]!==-1)copy.copyAt(remap[i],attr,i)
    g.setAttribute(name,copy)
  }
  g.setIndex(keep.map(i=>remap[i]))
  g.computeBoundingBox()
  g.computeBoundingSphere()

  const m=new Joinery()
  make(m)
  const mesh=new T.Mesh(m.build(),new T.Material())
  mesh.name=room.name+' · linen'
  room.add(mesh)
}

export function linen(scene,U){
  upholstery(scene)
  for(const [name,guest,x,y,z] of [
    ['Sea suite',false,9.61,.6505,-18.71],
    ['花园客卧',true,17.966,.6265,-2.27]
  ]){
    const room=scene.getObjectByName(name)
    replace(room,(u,v,w,material)=>{
      if(material!==kind.cloth || Math.abs(u-x)>1.32)return false
      const d=w-z
      // Only the coverlet and pillows clear the top face of each mattress.
      // The guest throw has one contrast stripe entirely below that face.
      return d>-.93 && d<1.29 && (v>y+.001 || guest && d>1.16 && v>.17)
    },m=>{
      m.group(x,y,z,0,()=>bed(m,guest))
      nightstand(m,guest)
    })
  }

  replace(scene.getObjectByName('衣帽间'),(x,y,z,id)=>{
    if(Math.abs(Math.abs(z)-3.287)>.307)return false
    const column=Math.round((x-18.785)/1.1082)
    const local=x-18.785-column*1.1082
    // A couple of open shoe spaces and an incomplete stack on either side.
    if(y>.16 && y<.286 && Math.abs(local)<.4 && Math.abs(local)>.046 &&
      ((z<0&&column===-1&&local<0)||(z>0&&column===2&&local>0)))return true
    if(id===kind.cloth && Math.abs(column)===1 &&
      ((z<0&&column===1&&local>0&&y>.68&&y<1.156) ||
       (z>0&&column===-1&&local<0&&y>1.19&&y<1.669)))return true
    const offset=Math.abs(x-18.785)
    if(Math.min(offset,Math.abs(offset-2.2164))>.482)return false
    if(y<(offset<.5?.50:.86) || y>2.15)return false
    // The brass rail crosses the whole bay. Sample its hook above the rail.
    return id===kind.cloth || id===kind.wood && y>1.84 ||
      id===kind.metal && (y>2.12 || y<1.85)
  },dressing)
  looselyArrange(scene.getObjectByName('衣帽间').geometry)
}
