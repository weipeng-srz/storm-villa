import * as T from 'three'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'

// Positions use the estate's x/z, heights here are relative to each room floor.
// Small, repeated details share one indexed mesh and one material.
export const kind = {
  wood:0, rock:1, cloth:2, stone:3, metal:4, porcelain:5, lit:6, art:7,
  leaf:8, floor:9, silk:10, tea:11, paper:12, rug:13, shade:14, diffuser:15, cove:16
}

export function finish(type, tint, scale=1, gloss=.24, intensity=0) {
  const rgb=typeof tint==='string' ? [0,2,4].map(i=>parseInt(tint.slice(i,i+2),16)/255) : tint
  return {id:kind[type],rgb,scale,gloss,intensity}
}

function transform(x,y,z,rot=0) {
  const angles=Array.isArray(rot)?rot:[0,rot,0]
  const m=new T.Matrix4().makeRotationFromEuler(new T.Euler(...angles,'YXZ'))
  return m.setPosition(x,y,z)
}

// Three's RoundedBoxGeometry expands the standard box grid to individual
// triangles. Recover one source vertex per grid point, retaining separate
// vertices at face seams so normals and texture coordinates remain exact.
function boxGrid(segments){
  const n=2*segments+1
  const g=new T.BoxGeometry(1,1,1,n,n,n)
  const vertex=new Uint32Array(g.attributes.position.count)
  for(let i=0;i<g.index.count;i++)vertex[g.index.getX(i)]=i
  return {vertex,index:g.index}
}

export class Joinery {
  constructor(){
    this.frame=new T.Matrix4()
    this.xyz=[];this.norm=[];this.uv=[];this.tint=[];this.detail=[];this.indices=[]
    this.cube=new T.BoxGeometry()
    this.rounded=new Map()
    this.grids=[]
    this.seed=7131
  }
  random(){
    this.seed=(Math.imul(this.seed,1664525)+1013904223)>>>0
    return this.seed/4294967296
  }
  group(x,y,z,rot,run){
    const save=this.frame
    this.frame=save.clone().multiply(transform(x,y,z,rot))
    run()
    this.frame=save
  }
  part(g,local,mat,metric=false,grid=null){
    const m=this.frame.clone().multiply(local)
    const nm=new T.Matrix3().getNormalMatrix(m)
    const {position,normal,uv}=g.attributes
    const base=this.xyz.length/3
    const p=new T.Vector3(),n=new T.Vector3()
    const offset=metric?this.random():0
    const scale=mat.scale
    const size=new T.Vector3().setFromMatrixScale(local)
    if(g.type==='RoundedBoxGeometry'){
      const {width,height,depth,radius}=g.parameters
      // Each pair of bevels replaces two straight radii with a quarter arc.
      size.set(width,height,depth).subScalar((2-Math.PI/2)*radius)
    }
    const count=grid?grid.vertex.length:position.count
    for(let i=0;i<count;i++){
      const j=grid?grid.vertex[i]:i
      p.fromBufferAttribute(position,j);n.fromBufferAttribute(normal,j)
      let s=uv.getX(j),t=uv.getY(j)
      if(metric){
        // Both box types emit six equally subdivided faces in XYZ order.
        // Reuse the bevel's continuous UV arc instead of switching projection
        // mid-triangle, which would stretch cloth into stripes at the edges.
        const face=Math.floor(3*i/count)
        s=(s-.5)*(face===0?size.z:size.x)
        t=(t-.5)*(face===1?size.z:size.y)
        if(size.y>size.x && size.y>size.z && mat.id===kind.wood)[s,t]=[t,s]
      }
      p.applyMatrix4(m);n.applyNormalMatrix(nm)
      this.xyz.push(p.x,p.y,p.z)
      this.norm.push(n.x,n.y,n.z)
      this.uv.push(s*scale+offset,t*scale+offset*.63)
      this.tint.push(...mat.rgb)
      this.detail.push(mat.id,mat.gloss,mat.emitterY??mat.intensity)
    }
    const index=grid?grid.index:g.index
    if(index)for(let i=0;i<index.count;i++)this.indices.push(base+index.getX(i))
    else for(let i=0;i<position.count;i++)this.indices.push(base+i)
  }
  box(x,y,z,w,h,d,material,r=0,rot=0,segments=1){
    if(r>0){
      const key=[w,h,d,r,segments].join(',')
      if(!this.rounded.has(key))this.rounded.set(key,new RoundedBoxGeometry(w,h,d,segments,r))
      const grid=this.grids[segments]??=boxGrid(segments)
      this.part(this.rounded.get(key),transform(x,y,z,rot),material,true,grid)
    }else{
      this.part(this.cube,transform(x,y,z,rot).scale(new T.Vector3(w,h,d)),material,true)
    }
  }
  turn(x,y,z,profile,material,segments=32,sx=1,sz=1){
    const g=new T.LatheGeometry(profile.map(([r,h])=>new T.Vector2(r,h)),segments)
    this.part(g,transform(x,y,z).scale(new T.Vector3(sx,1,sz)),material)
  }
  ball(x,y,z,rx,ry,rz,material,rot=0,segments=16){
    const g=new T.SphereGeometry(1,segments,Math.max(6,segments/2))
    this.part(g,transform(x,y,z,rot).scale(new T.Vector3(rx,ry,rz)),material)
  }
  pipe(a,b,r,mat,r2=r,segments=10){
    const from=new T.Vector3(...a),to=new T.Vector3(...b)
    const axis=to.clone().sub(from)
    const g=new T.CylinderGeometry(r2,r,axis.length(),segments)
    const q=new T.Quaternion().setFromUnitVectors(new T.Vector3(0,1,0),axis.normalize())
    const pos=from.add(to).multiplyScalar(.5)
    this.part(g,new T.Matrix4().makeRotationFromQuaternion(q).setPosition(pos),mat)
  }
  path(points,r,mat,closed=false,steps=20,sides=6){
    const curve=new T.CatmullRomCurve3(points.map(p=>new T.Vector3(...p)),closed)
    this.part(new T.TubeGeometry(curve,steps,r,sides,closed),new T.Matrix4(),mat)
  }
  sheet(cols,rows,position,mat,uv=(s,t)=>[s,t]){
    const xyz=[],idx=[],st=[]
    for(let j=0;j<=rows;j++)for(let i=0;i<=cols;i++){
      const s=i/cols,t=j/rows
      xyz.push(...position(s,t))
      st.push(...uv(s,t))
      if(i<cols && j<rows){
        const k=i+j*(cols+1)
        idx.push(k,k+1,k+cols+2,k,k+cols+2,k+cols+1)
      }
    }
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.Float32BufferAttribute(xyz,3))
    g.setAttribute('uv',new T.Float32BufferAttribute(st,2))
    g.setIndex(idx);g.computeVertexNormals()
    this.part(g,new T.Matrix4(),mat)
  }
  build(){
    const g=new T.BufferGeometry()
    for(const [name,array,size] of [
      ['position',this.xyz,3],['normal',this.norm,3],['uv',this.uv,2],
      ['tint',this.tint,3],['detail',this.detail,3]
    ]) g.setAttribute(name,new T.Float32BufferAttribute(array,size))
    g.setIndex(this.indices)
    g.computeBoundingBox();g.computeBoundingSphere()
    return g
  }
}
