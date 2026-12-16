import {BufferAttribute,BufferGeometry} from 'three'
import {clamp,leaf} from '../Scene/floraMesh.js'

const {sin,cos,pow,abs,floor,round,hypot,PI,exp}=Math

// Bed emits each shoot, leaf side or tear strip as an independent run
// of triangles. Keep the order and bytes of the untouched sheets.
function scan(g,visit){
  const ix=g.index.array
  let lo=0,high=-1,first=0
  for(let i=0;i<ix.length;i+=3){
    const a=ix[i],b=ix[i+1],c=ix[i+2]
    if(a>high&&b>high&&c>high&&i>0){
      visit(lo,high+1,first,i)
      first=i;lo=high+1
    }
    high=Math.max(high,a,b,c)
  }
  if(high>=lo)visit(lo,high+1,first,ix.length)
}

// Convert the old square-bound banana and waxy leaf grids into curved
// silhouettes. The attachment point, age, local light and wind weights
// are resampled from the old surface; no second plant is superimposed.
function form(g,name){
  const data=g.attributes,kind=data.skin.array,layer=data.incident.array
  const xy=data.uv.array,raw=data.position.array
  const parts=[]
  let nv=0,ni=0,count=0
  scan(g,(lo,end,first,stop)=>{
    const species=kind[4*lo],size=end-lo
    const candidate=layer[4*lo+3]===0 && (species===leaf.banana||species===leaf.glossy)
    const part={lo,end,first,stop,nv,ni}
    if(candidate){
      let columns=1
      while(columns<size&&xy[2*(lo+columns)+1]===xy[2*lo+1])columns++
      const n=columns-1,m=size/columns-1
      if(n<2 || m<2 || n%2!==0 || !Number.isInteger(m))throw Error('Invalid leaf grid in '+name)
      const near=raw[lo*3+2]>-18&&raw[lo*3]<18
      const nu=near?8:4,nt=near?18:10
      Object.assign(part,{n,m,nu,nt,species})
      nv+=(nu+1)*(nt+1);ni+=nu*nt*6
      count++
    }else{nv+=size;ni+=stop-first}
    parts.push(part)
  })
  if(!count)return 0
  const out=new BufferGeometry()
  const indices=new Uint32Array(ni)
  const attrs=Object.keys(data)
  for(const key of attrs){
    const a=data[key]
    out.setAttribute(key,new BufferAttribute(new a.array.constructor(nv*a.itemSize),a.itemSize,a.normalized))
  }
  const dest=out.attributes
  const entries=['skin','incident','flex','position','normal'].map(k=>[data[k].array,dest[k].array,data[k].itemSize])
  for(const run of parts){
    const {lo,end,first,stop,ni,nv,n,m,nu,nt,species}=run
    if(!n){
      for(const key of attrs){
        const a=data[key],s=a.itemSize
        dest[key].array.set(a.array.subarray(lo*s,end*s),nv*s)
      }
      for(let j=first;j<stop;j++)indices[ni+j-first]=g.index.array[j]-lo+nv
      continue
    }
    const banana=species===leaf.banana
    const seed=kind[lo*4+1]/255,age=kind[lo*4+2]/255
    const pivot=.21+.63*((seed*57.743)%1)
    const axis=seed*219.431
    const shift=sin(axis)*.089
    const mid=3*(lo+(n+1)*floor(m/2))
    const width=hypot(raw[mid]-raw[mid+n*3],raw[mid+1]-raw[mid+1+n*3],raw[mid+2]-raw[mid+2+n*3])
    const lift=Math.min(.0043,width*.047)
    let id=ni
    for(let y=0;y<=nt;y++){
      const t=y/nt,v=t*m,j=Math.min(m-1,floor(v)),b=v-j
      const shape=sin(PI*pow(t,(banana?1.117:1.024)+shift))
      const span=.009+pow(Math.max(0,shape),banana?.54:.688)*(.803+.117*t)
      for(let x=0;x<=nu;x++){
        const u=x/nu,side=u*2-1,edge=abs(side),ix=nv+y*(nu+1)+x
        const wrinkle=sin(31*t+axis+2.74*side)+.53*sin(20*t+axis*2.7-1.74*side)
        const bite=(side*shift<0?1:.11)*clamp((age-.48)*2.48)*exp(-((t-pivot)**2)*694)
        const q=side*span*(1+edge**3*(.042*wrinkle-.37*bite))
        const s=n*.5*(1+q),i=Math.max(0,Math.min(n-1,floor(s))),a=clamp(s-i)
        const left=lo+j*(n+1)+i,bottom=left+n+1
        for(const [src,dst,stride] of entries){
          for(let c=0;c<stride;c++){
            const p=left*stride+c,h=bottom*stride+c
            const value=(src[p]*(1-a)+src[p+stride]*a)*(1-b)+(src[h]*(1-a)+src[h+stride]*a)*b
            dst[ix*stride+c]=stride===3?value:round(value)
          }
        }
        const texture=dest.uv.array
        texture[ix*2]=round(65535*u);texture[ix*2+1]=round(65535*t)
        dest.incident.array[4*ix+3]=1
        const fold=lift*span*(.42*wrinkle*edge**2+.32*exp(-49*side*side)+.14*cos(15*PI*t-2*edge))
        for(let k=0;k<3;k++)dest.position.array[3*ix+k]+=fold*dest.normal.array[3*ix+k]/32767
        if(x<nu&&y<nt){
          const below=ix+nu+1
          indices[id++]=ix;indices[id++]=ix+1;indices[id++]=below
          indices[id++]=below;indices[id++]=ix+1;indices[id++]=below+1
        }
      }
    }
  }
  out.setIndex(new BufferAttribute(indices,1))
  const normals=dest.normal
  // Weight each corner by its angle. Three's area-weighted normals let the
  // wide shoulder triangles overwhelm the collapsed base and tip rows and
  // leave occasional facets pointing against their own blade.
  const weighted=new Float64Array(nv*3)
  const position=dest.position.array
  const corner=(o,s,t)=>{
    const px=position[3*s]-position[3*o],py=position[3*s+1]-position[3*o+1],pz=position[3*s+2]-position[3*o+2]
    const qx=position[3*t]-position[3*o],qy=position[3*t+1]-position[3*o+1],qz=position[3*t+2]-position[3*o+2]
    const cx=py*qz-pz*qy,cy=pz*qx-px*qz,cz=px*qy-py*qx
    const angle=Math.atan2(hypot(cx,cy,cz),px*qx+py*qy+pz*qz)
    weighted[3*o]+=corner.x*angle;weighted[3*o+1]+=corner.y*angle;weighted[3*o+2]+=corner.z*angle
  }
  for(const {n,nu,nt,ni} of parts){
    if(!n)continue
    const end=ni+nu*nt*6
    for(let i=ni;i<end;i+=3){
      const a=indices[i],b=indices[i+1],c=indices[i+2]
      const ux=position[3*b]-position[3*a],uy=position[3*b+1]-position[3*a+1],uz=position[3*b+2]-position[3*a+2]
      const vx=position[3*c]-position[3*a],vy=position[3*c+1]-position[3*a+1],vz=position[3*c+2]-position[3*a+2]
      const nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx,l=hypot(nx,ny,nz)
      if(!(l>1e-20))continue
      corner.x=nx/l;corner.y=ny/l;corner.z=nz/l
      corner(a,b,c);corner(b,c,a);corner(c,a,b)
    }
  }
  for(const {nv,n,nu,nt} of parts){
    if(!n)continue
    const end=nv+(nu+1)*(nt+1)
    for(let k=nv;k<end;k++){
      const x=weighted[3*k],y=weighted[3*k+1],z=weighted[3*k+2],l=hypot(x,y,z)
      if(!(l>1e-12))continue
      normals.array[3*k]=round(32767*x/l)
      normals.array[3*k+1]=round(32767*y/l)
      normals.array[3*k+2]=round(32767*z/l)
    }
  }
  out.setAttribute('normal',normals)
  out.computeBoundingSphere()
  out.boundingSphere.radius+=1.42
  g.copy(out)
  return count
}

export function laminae(scene){
  let count=0
  const hosts=['Windward cliff palms','Court planters','Tropical courtyard',
    'Terrace stair garden','North forest understory','East forest understory',
    'Gym · courtyard canes and heliconias']
  for(const name of hosts){
    const batch=scene.getObjectByName(name)
    if(batch)count+=form(batch.geometry,name)
  }
  return count
}

// Store each leaf's metric UV span in two fields not used by garden
// batches. This allows the same drop size on both a 6 cm sprig and a
// 1.2 m paddle, without estimating leaf size from camera derivatives.
export function leafDimensions(g){
  const a=g.attributes
  if(!a.skin||!a.incident||!a.uv||!g.index)return null
  const widths=new Uint16Array(a.position.count),lengths=new Float32Array(a.position.count)
  const xyz=a.position.array,st=a.uv.array
  const scale=a.uv.normalized?65535:1,byLayer=new Map()
  scan(g,(lo,end)=>{
    const k=a.skin.array[lo*4],layer=a.incident.array[lo*4+3]
    if(end-lo<3||k===0 || (k>7&&k<12) || k===16 || layer===3)return
    let x0,y0,z0,length=0,width=0,v0=st[2*lo+1],last=-1
    let sx=0,sy=0,sz=0
    for(let i=lo;i<end;){
      const v=st[2*i+1]
      if(v<last)return
      let j=i+1
      while(j<end&&st[2*j+1]===v)j++
      const a=3*i,b=3*(j-1)
      width=Math.max(width,hypot(xyz[b]-xyz[a],xyz[b+1]-xyz[a+1],xyz[b+2]-xyz[a+2]))
      const l=3*((i+j-1)>>1),r=3*((i+j)>>1)
      const x=(xyz[l]+xyz[r])*.5,y=(xyz[l+1]+xyz[r+1])*.5,z=(xyz[l+2]+xyz[r+2])*.5
      if(i>lo)length+=hypot(x-x0,y-y0,z-z0)
      else{sx=x;sy=y;sz=z}
      x0=x;y0=y;z0=z;last=v;i=j
    }
    if(width<.001||length<.001||last===v0)return
    const span=(last-v0)/scale
    const list=byLayer.get(layer)||[]
    list.push({lo,end,kind:k,seed:a.skin.array[lo*4+1],
      v0,last,arc:length,width,sx,sy,sz,ex:x0,ey:y0,ez:z0})
    byLayer.set(layer,list)
    lengths.fill(clamp(length/span,.002,5),lo,end)
    widths.fill(clamp(round(width*1000),1,5000),lo,end)
  })
  // A torn blade is built as several grids that continue the same kind, seed
  // and UV along the midrib. Measure the whole blade once so its width class and
  // drop/vein scale do not jump at every tear seam.
  for(const list of byLayer.values())for(let i=0;i<list.length;){
    const first=list[i]
    let j=i+1,arc=first.arc,width=first.width,vEnd=first.last
    let ex=first.ex,ey=first.ey,ez=first.ez
    while(j<list.length){
      const r=list[j]
      if(r.kind!==first.kind||r.seed!==first.seed||
        r.v0!==vEnd||
        hypot(r.sx-ex,r.sy-ey,r.sz-ez)>.01)break
      arc+=r.arc;if(r.width>width)width=r.width
      vEnd=r.last;ex=r.ex;ey=r.ey;ez=r.ez;j++
    }
    if(j>i+1){
      const whole=clamp(arc/((vEnd-first.v0)/scale),.002,5)
      for(let q=i;q<j;q++){
        lengths.fill(whole,list[q].lo,list[q].end)
        widths.fill(clamp(round(width*1000),1,5000),list[q].lo,list[q].end)
      }
    }
    i=j
  }
  return {widths,lengths}
}
