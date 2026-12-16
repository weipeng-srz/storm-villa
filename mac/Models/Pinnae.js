import {BufferAttribute,Vector3} from 'three'
import {Bed,clamp,leaf,plantKey,randSource,TAU} from '../Scene/floraMesh.js'

const {abs,cos,floor,min,round,sin,PI}=Math
const mix=(a,b,t)=>a+(b-a)*t
const v3=(a,i)=>new Vector3().fromBufferAttribute(a.position,i)
const target=(a,i)=>a.skin.array[i*4]===leaf.fern&&a.incident.array[i*4+3]===0

// Interpolate the old, already trained surface. A monotone cubic through
// each column rounds the coarse bends without overshooting either knot.
const slope=(a,b)=>a*b>0?2*a*b/(a+b):0
function curve(a,b,c,d,t){
  const q=c-b
  return mix(b,c,t)+t*(1-t)*((1-t)*(slope(b-a,q)-q)+t*(q-slope(q,d-c)))
}

function sheet(a,first,cols,rows){
  const last=first+cols*(rows-1),mid=first+(cols>>1),end=last+(cols>>1)
  const base=v3(a,mid),tip=v3(a,end),age=a.skin.getZ(mid)
  const rng=randSource(plantKey(base.x,base.y,base.z,plantKey(tip.x,tip.y,tip.z)))
  let length=0
  for(let i=mid;i<end;i+=cols)length+=v3(a,i).distanceTo(v3(a,i+cols))
  function sample(u,t){
    const x=clamp(u)*(cols-1),y=clamp(t)*(rows-1)
    const ix=min(cols-2,floor(x)),iy=min(rows-2,floor(y))
    const fx=x-ix,fy=y-iy,j=first+iy*cols+ix
    function value(attr,k,i){
      const n=attr.itemSize,r=attr.array,index=i*n+k
      return mix(r[index],r[index+n],fx)
    }
    const field=(attr,k)=>round(mix(value(attr,k,j),value(attr,k,j+cols),fy))
    const pos=k=>{
      const at=i=>value(a.position,k,i)
      const b=at(j),c=at(j+cols)
      return curve(iy?at(j-cols):2*b-c,b,c,iy<rows-2?at(j+2*cols):2*c-b,fy)
    }
    return {p:new Vector3(pos(0),pos(1),pos(2)),ao:field(a.skin,3),
      bend:field(a.flex,1),flutter:field(a.flex,2),light:field(a.flex,3),
      dx:field(a.incident,0),dy:field(a.incident,1),dz:field(a.incident,2)}
  }
  return {sample,base,length,age,rng,rows,hue:a.skin.array[4*mid+1],phase:a.flex.array[4*mid]}
}

// These attributes already include the host's eaves, glass clearances,
// bollards and wind phase. Applying Bed.root a second time would move the
// epiphytes off their bark. Keep the seed constant right through each joint.
function vertex(b,s,q,p,u,t,kind,age,light){
  b.xyz.push(p.x,p.y,p.z)
  b.uv.push(round(u*65535),round(t*65535))
  b.skin.push(kind,s.hue,round(255*clamp(age)),round(clamp(q.ao*light,0,255)))
  b.flex.push(s.phase,q.bend,q.flutter,q.light)
  b.incident.push(q.dx,q.dy,q.dz,kind===leaf.stem?0:1)
}

// Build a tube with an actual ring at every insertion, as well as at
// every original midrib knot. The ring and blade share one motion sample.
function rachis(b,s,joints,detail){
  const nodes=new Set(joints.map(j=>j.t))
  for(let i=0;i<s.rows;i++)nodes.add(i/(s.rows-1))
  const rings=[...nodes].sort((a,b)=>a-b),radial=detail?5:4
  const frames=new Map()
  let axis,across,normal,radius,t
  b.patch(radial,rings.length-1,(u,v)=>{
    if(u===0){
      t=rings[round(v*(rings.length-1))]
      axis=s.sample(.5,t)
      const forward=s.sample(.5,t+.004).p.sub(s.sample(.5,t-.004).p).normalize()
      across=s.sample(1,t).p.sub(s.sample(0,t).p)
      normal=across.clone().cross(forward).normalize()
      across.crossVectors(forward,normal).normalize()
      radius=min(.007,s.length*.0071)*(.097+.903*(1-t)**1.16)
      frames.set(t,{axis,normal})
    }
    const p=axis.p.clone().addScaledVector(across,radius*cos(TAU*u))
      .addScaledVector(normal,radius*sin(TAU*u))
    vertex(b,s,axis,p,u,t,leaf.stem,s.age,.92)
  })
  return frames
}

// A pointed blade uses one vertex at each end. Between them two curved
// flanks rise to the vein. Offset the auricle and a torn edge separately.
function pinna(b,s,joint,frame,detail){
  const {axis,normal}=frame,{t,side,span,sweep,width}=joint
  const {rng}=s,age=clamp(s.age+.137*(rng()-.5))
  const curl=.083+.197*rng(),roll=.31*(rng()-.5)
  const nick=age>.61&&rng()<.39?(rng()<.5?-1:1):0
  const torn=.28+.53*rng(),lean=.051*(rng()-.5)
  const steps=detail?5:3
  const tip=s.sample(.5+side*span*.5,t+sweep)
  const length=axis.p.distanceTo(tip.p)
  let prev=b.xyz.length/3
  vertex(b,s,axis,axis.p,.5,0,leaf.lance,age,.883)
  for(let i=1;i<steps;i++){
    const v=i/steps,arc=sin(PI*v)
    const wing=width*sin(PI*v**.732)**.65*(1.21-.487*v)
    const row=b.xyz.length/3
    for(let k=-1;k<=1;k++){
      const bite=k===nick&&k&&abs(v-torn)<.128?.46:1
      const delta=wing*k*bite*(k===1&&i===1?1.23:1)
      const x=.5+side*.5*span*(v-.81*delta+lean*arc)+(side?0:delta)
      const y=t+sweep*v*(.737+.263*v)+(side?delta:0)
      const q=s.sample(x,y)
      const lift=clamp(length*arc*(.074-.15*v+.44*roll*k)
        +s.length*wing*(.153-curl*abs(k)),-.009,.009)
      const p=q.p.clone().addScaledVector(normal,lift)
      vertex(b,s,q,p,.5+.5*k,v,leaf.lance,age,.888+.161*v+.064*abs(k))
    }
    for(let k=0;k<2;k++){
      if(i===1)b.indices.push(prev,row+k+1,row+k)
      else b.indices.push(prev+k,prev+k+1,row+k,row+k,prev+k+1,row+k+1)
    }
    prev=row
  }
  const last=b.xyz.length/3
  vertex(b,s,tip,tip.p,.5,1,leaf.lance,age,1.08)
  b.indices.push(prev,prev+1,last,prev+1,prev+2,last)
}

function frond(b,s){
  const {rng,age,length,base}=s
  const detail=base.x<24&&base.z> -21&&base.y> -2.3
  const pairs=floor((detail?12:9)+min(7,length*5)+3*rng())
  const bare=.067+.046*rng(),gap=(.901-bare)/pairs
  const missing=.012+.227*clamp((age-.606)*2.86)
  const joints=[]
  for(let i=0;i<pairs;i++){
    const station=bare+gap*(i+.49+.31*(rng()-.5))
    for(const side of [-1,1]){
      if(i>0&&rng()<missing)continue
      const t=station+side*gap*(.091+.126*rng())
      const envelope=sin(PI*(t-.034))**.67*(1.362-.765*t)
      const tail=1-.43*clamp((t-.54)*2.33)
      const worn=age>.672&&rng()<.118?.35+.39*rng():1
      const span=min(.994,envelope*tail*(.84+.197*rng()))*worn
      const sweep=(.021+.066*t)*(.713+.491*rng())*worn
      joints.push({t,side,span,sweep,width:gap*(.341+.192*rng())*(1-.34*t*t)})
    }
  }
  joints.push({t:.915,side:0,span:0,sweep:.085,width:.051})
  const frames=rachis(b,s,joints,detail)
  for(const joint of joints)pinna(b,s,joint,frames.get(joint.t),detail)
  return joints.length
}

// Surfaces in Bed are separate indexed strips. Copy untouched attributes
// as raw typed-array ranges, including their quantized normals and lighting.
function replace(host){
  const g=host.geometry,a=g.attributes,n=a.position.count
  const b=new Bed(host.parent,host.material,[])
  const keep=[],remap=new Int32Array(n)
  let count=0,leaflets=0
  for(let i=0;i<n;){
    const first=i
    if(!target(a,i)){
      while(i<n&&!target(a,i))remap[i++]=count++
      keep.push([first,i])
      continue
    }
    while(i<n&&target(a,i)&&a.uv.getY(i)===0)i++
    const cols=i-first
    while(i<n&&target(a,i)&&a.uv.getY(i)>0)i++
    const rows=(i-first)/cols
    if(cols<3||cols%2===0||rows<2||!Number.isInteger(rows))
      throw Error('Malformed fern grid in '+host.name)
    remap.fill(-1,first,i)
    leaflets+=frond(b,sheet(a,first,cols,rows))
  }
  const indices=[]
  for(let i=0;i<g.index.count;i+=3){
    const x=remap[g.index.array[i]],y=remap[g.index.array[i+1]],z=remap[g.index.array[i+2]]
    if(x>=0&&y>=0&&z>=0)indices.push(x,y,z)
    else if(x>=0||y>=0||z>=0)throw Error('Shared fern vertex in '+host.name)
  }
  for(const [name,attr] of Object.entries(a)){
    const size=attr.itemSize,values=new attr.array.constructor(count*size)
    for(const [start,end] of keep)
      values.set(attr.array.subarray(size*start,size*end),size*remap[start])
    g.setAttribute(name,new BufferAttribute(values,size,attr.normalized))
  }
  g.setIndex(new BufferAttribute(new g.index.array.constructor(indices),1))
  if(g.boundingBox)g.computeBoundingBox()
  g.computeBoundingSphere()
  g.boundingSphere.radius+=1.4
  const mesh=b.finish(host.name+' · fern pinnae')
  mesh.userData.leafCount=leaflets
  mesh.position.copy(host.position)
  mesh.quaternion.copy(host.quaternion)
  mesh.scale.copy(host.scale)
  if(!count)host.removeFromParent()
  return mesh
}

export function pinnae(scene){
  const hosts=[]
  scene.traverse(m=>{
    if(!m.isMesh)return
    const a=m.geometry.attributes
    if(!a.skin||!a.incident)return
    for(let i=0;i<a.skin.count;i++)if(target(a,i)){
      hosts.push(m)
      break
    }
  })
  return hosts.map(replace)
}
