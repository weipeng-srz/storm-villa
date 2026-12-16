import * as T from 'three'
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js'

// Positions use the estate's x/z, heights here are relative to each room floor.
// Small, repeated details share one indexed mesh and one material.
export const kind = {
  wood:0, rock:1, cloth:2, stone:3, metal:4, porcelain:5, lit:6, art:7,
  leaf:8, floor:9, silk:10, tea:11, paper:12, rug:13, shade:14, diffuser:15, cove:16
}

export function finish(type, tint, scale=1, gloss=.24, intensity=0) {
  const raw=typeof tint==='string' ? [0,2,4].map(i=>parseInt(tint.slice(i,i+2),16)/255) : tint
  // The export stores tint in 8-bit sRGB (see bake.mjs / Shared.metal dye).
  // Authored values above 1 only express a brighter/warmer relation; keep
  // that relation by normalising the brightest channel onto 1 instead of
  // letting the byte conversion flatten the colour to pure white.
  let r=Math.max(0,Number.isFinite(raw[0])?raw[0]:0)
  let g=Math.max(0,Number.isFinite(raw[1])?raw[1]:0)
  let b=Math.max(0,Number.isFinite(raw[2])?raw[2]:0)
  const peak=Math.max(r,g,b)
  if(peak>1){r/=peak;g/=peak;b/=peak}
  const rgb=[r,g,b]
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

// Restore a usable direction for vertices whose authored normal collapsed to
// zero (pinched leaf rows, duplicate lathe seams). Non-degenerate incident
// face normals are summed in area-weighted form; vertices whose every
// incident triangle is degenerate borrow the nearest resolved normal. The
// vertex order and positions are left untouched, so the export layout stays
// identical and the repair is deterministic.
function repairNormals(g){
  const normal=g.attributes.normal,pos=g.attributes.position,ix=g.index
  if(!normal)return null
  let zeros=0
  for(let i=0;i<normal.count;i++){
    const x=normal.getX(i),y=normal.getY(i),z=normal.getZ(i)
    if(x*x+y*y+z*z<1e-8)zeros++
  }
  if(!zeros)return null
  const n=normal.count,out=new Float32Array(n*3),acc=new Float32Array(n*3),done=new Uint8Array(n)
  const faces=ix?ix.count:pos.count
  for(let i=0;i<faces;i+=3){
    const a=ix?ix.getX(i):i,b=ix?ix.getX(i+1):i+1,c=ix?ix.getX(i+2):i+2
    const ax=pos.getX(a),ay=pos.getY(a),az=pos.getZ(a)
    const ux=pos.getX(b)-ax,uy=pos.getY(b)-ay,uz=pos.getZ(b)-az
    const vx=pos.getX(c)-ax,vy=pos.getY(c)-ay,vz=pos.getZ(c)-az
    const nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx
    if(nx*nx+ny*ny+nz*nz<1e-20)continue
    for(const v of [a,b,c]){
      acc[v*3]+=nx;acc[v*3+1]+=ny;acc[v*3+2]+=nz
    }
  }
  for(let i=0;i<n;i++){
    const x=normal.getX(i),y=normal.getY(i),z=normal.getZ(i)
    if(x*x+y*y+z*z>=1e-8){
      out[i*3]=x;out[i*3+1]=y;out[i*3+2]=z;done[i]=1;continue
    }
    const ax=acc[i*3],ay=acc[i*3+1],az=acc[i*3+2],l=Math.hypot(ax,ay,az)
    if(l>1e-12){out[i*3]=ax/l;out[i*3+1]=ay/l;out[i*3+2]=az/l;done[i]=1}
  }
  for(let i=0;i<n;i++){
    if(done[i])continue
    let best=-1,bd=Infinity
    const x=pos.getX(i),y=pos.getY(i),z=pos.getZ(i)
    for(let j=0;j<n;j++){
      if(!done[j])continue
      const dx=pos.getX(j)-x,dy=pos.getY(j)-y,dz=pos.getZ(j)-z,d=dx*dx+dy*dy+dz*dz
      if(d<bd){bd=d;best=j}
    }
    if(best<0){out[i*3+1]=1;continue}
    out[i*3]=out[best*3];out[i*3+1]=out[best*3+1];out[i*3+2]=out[best*3+2]
    done[i]=1
  }
  return out
}

// Counts accumulated by Joinery.build(): half-degenerate quads whose live
// triangle was kept and packed with the next survivor, and fully degenerate
// quads/trailing triangles that were dropped. Audit/reporting only; the
// vertex stream is not affected.
export const joineryAudit={collapsed:0,dropped:0}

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
    const fixed=repairNormals(g)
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
      p.fromBufferAttribute(position,j)
      if(fixed)n.fromArray(fixed,j*3);else n.fromBufferAttribute(normal,j)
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
      // RoundedBoxGeometry pinches its straight band to nothing when the
      // corner radius reaches half the smallest dimension; the bevel rows
      // then differ by nanometres and can collapse into zero-area slivers
      // once the room translation is rounded to float32 by the export.
      // Keep a narrow straight band so the bevel rows stay distinct.
      r=Math.min(r,Math.min(w,h,d)*.49)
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
    // A lathe axis or a pinched sheet edge collapses one triangle of a quad
    // (two triangles = six indices). ForestPanels reads the opaque streams in
    // fixed six-index blocks, so dropping single triangles would shift every
    // later panel. Keep every intact quad at its block boundary, drop only
    // fully degenerate quads, and pack the surviving triangle of a
    // half-degenerate quad together with the next survivor into a new block.
    // A collapsed quad never forms a rectangular panel, so the panel set
    // seen by ForestPanels is unchanged while no zero-area triangle remains.
    const source=this.indices,xyz=this.xyz,kept=[]
    const live=(i0,i1,i2)=>{
      const a=i0*3,b=i1*3,c=i2*3
      // Quantise to float32 before measuring: the attribute stream stores
      // float32, and a triangle that only collapses after that rounding must
      // not survive as a zero-area face in the export.
      const ax=Math.fround(xyz[a]),ay=Math.fround(xyz[a+1]),az=Math.fround(xyz[a+2])
      const ux=Math.fround(xyz[b])-ax,uy=Math.fround(xyz[b+1])-ay,uz=Math.fround(xyz[b+2])-az
      const vx=Math.fround(xyz[c])-ax,vy=Math.fround(xyz[c+1])-ay,vz=Math.fround(xyz[c+2])-az
      const nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx
      return nx*nx+ny*ny+nz*nz>=1e-20
    }
    let pending=null,i=0
    const hold=tri=>{
      if(pending)kept.push(...pending,...tri),pending=null
      else pending=tri
    }
    for(;i+6<=source.length;i+=6){
      const a=live(source[i],source[i+1],source[i+2])
      const b=live(source[i+3],source[i+4],source[i+5])
      if(a&&b){
        kept.push(source[i],source[i+1],source[i+2],source[i+3],source[i+4],source[i+5])
        continue
      }
      if(!a&&!b){joineryAudit.dropped++;continue}
      joineryAudit.collapsed++
      hold(a?[source[i],source[i+1],source[i+2]]:[source[i+3],source[i+4],source[i+5]])
    }
    // Meshes whose index count is not a multiple of six (extruded panels)
    // leave a trailing triangle that ForestPanels never reads as a block.
    for(;i<source.length;i+=3){
      if(!live(source[i],source[i+1],source[i+2])){joineryAudit.dropped++;continue}
      hold([source[i],source[i+1],source[i+2]])
    }
    if(pending)kept.push(...pending)
    g.setIndex(kept)
    g.computeBoundingBox();g.computeBoundingSphere()
    return g
  }
}
