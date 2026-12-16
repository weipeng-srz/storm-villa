import * as T from 'three'

// The garden shares one material. A region is a batch with local bounds
// so each reflected camera can discard the beds behind it independently.
export const leaf=Object.freeze({
  frond:0,banana:1,fern:2,glossy:3,lance:4,split:5,pinna:6,grass:7,
  palm:8,bark:9,stem:10,nut:11,plumeria:12,spathe:13,spadix:14,bract:15,
  soil:16,blade:17
})
export const TAU=Math.PI*2
export const clamp=(v,lo=0,hi=1)=>Math.max(lo,Math.min(v,hi))
export const randSource=seed=>()=>{
  seed=(Math.imul(seed,1664525)+1013904223)>>>0
  return seed/4294967296
}
// Stable per-plant entropy keeps a new flower from regenerating every tree.
export function plantKey(x,y,z,seed=712654){
  let k=seed
  for(const q of [x,y,z]){
    k=Math.imul(k^Math.round(q*8192),0x45d9f3b)
    k^=k>>>15
  }
  return k>>>0
}
const normalized=v=>Math.round(clamp(v)*255)
const ushort=v=>Math.round(clamp(v)*65535)
// Taper a shoot into the sheltered space below an eave without producing
// a hard, vertical trim line at the edge of the planter.
const train=(v,limit,r)=>v<limit-r?v:limit-r*(1-Math.tanh((v-limit+r)/r))
export class Bed {
  constructor(parent,material,lamps) {
    this.parent=parent
    this.material=material
    this.lamps=lamps
    this.meshes=[]
    this.allocate()
  }
  allocate(){
    this.xyz=[];this.uv=[];this.skin=[];this.flex=[];this.incident=[];this.indices=[]
    // Optional exact blade dimensions supplied by a generator whose UVs
    // cannot be scanned row-by-row (Monstera/Aroid). Only those beds pay
    // for the per-vertex map.
    this.span=null
  }
  measure(start,width,length){
    if(!(width>0&&length>0))return
    if(!this.span)this.span=new Map()
    for(let i=start;i<this.xyz.length/3;i++)this.span.set(i,[width,length])
  }
  root(x,y,z,r){
    // 188 phase units span +/-94 m of pressure travel, matching family 5 and
    // leaving the far-forest beds (53.1 m at full export) unsaturated.
    this.phase=ushort(.5+(x*.74-z*.395)/188)
    this.wall=x>10&&x<16&&z> -10&&z<18.8
    this.verge=x>12.9&&z>=0&&z<9.09
    this.stairBed=x>10.68&&x<15.61&&z>9.09&&z<18.56&&y<3.66
    this.terrace=x> -2.8&&x<13.4&&z>13.4&&z<18.61
    this.roof=x>1&&x<5.8&&z< -10.2&&z> -11.35
    this.outer=x<0&&z> -21
    this.court=x>11.8&&z<0&&z> -5.
    const reach=(r+2.65)*(r+2.65)
    this.near=this.lamps.filter(pt=>(pt.x-x)**2+(pt.z-z)**2<=reach)
  }
  point(x,y,z,u,v,kind,seed,age,ao,bend=0,flutter=0,layer=0){
    let clear=2.
    // A trough's soil reaches its stone border. Only its flexible shoots
    // need a clearance envelope against glass, fascia or the entry path.
    if(this.wall&&kind!==leaf.soil){
      const edge=y>3.05?14.84:15.31
      x=train(x,edge,.69)
      clear=(edge-x)*.71
    }
    if(this.verge&&kind!==leaf.soil){
      z=-train(-z,-.034,.55)
      clear=Math.min(clear,(z-.024)*.78)
      if(kind!==leaf.palm){
        const edge=12.86+.223*clamp((y-.711)*1.63)
        x=-train(-x,-edge,.48)
        clear=Math.min(clear,(x-edge+.08)*.73)
      }
    }
    if(this.stairBed&&kind!==leaf.soil){
      z=-train(-z,-9.036,.61)
      clear=Math.min(clear,(z-8.984)*.76)
    }
    if(this.court&&x>12.84&&kind!==leaf.soil){
      z=train(z,-2.942,.41)
      clear=Math.min(clear,(-z-2.92)*.78)
    }
    if(this.terrace){
      z=train(z,18.39,.47)
      clear=Math.min(clear,(18.44-z)*.78)
    }
    if(this.roof){
      z=-train(-z,11.26,.34)
      clear=Math.min(clear,(z+11.29)*.78)
    }
    if(this.outer){
      // Blend the outer clearance in z instead of gating every vertex at a
      // hard plane. A front/back shell pair whose two skins straddled the
      // plane had only one skin clipped, opening the pair by up to 20 mm
      // (Windward split tip). The z shoulder matches train's .34 m radius.
      const wedge=Math.max(-10.33-z,z-17.15)
      if(wedge>-.17){
        const gate=clamp(wedge/.34+.5)
        x+=(train(x,-.11,.45)-x)*gate
        clear=Math.min(clear,2+(-x*.68-2)*gate)
      }
    }
    // Keep the angular first moment of local irradiance. A turning leaf
    // sees a moving specular reflection and a different transmitted lobe
    // even where the total illuminance barely changes.
    let glow=0,dx=0,dy=0,dz=0
    for(const pt of this.near){
      const d2=(pt.x-x)**2+(pt.y-y)**2+(pt.z-z)**2
      if(d2>=5.76)continue
      const energy=Math.max(0,.59/(.43+d2)-.095)
      const q=energy/Math.sqrt(d2+.002)
      dx+=q*(pt.x-x);dy+=q*(pt.y-y);dz+=q*(pt.z-z)
      glow+=energy
    }
    // Broad warm light spilling out of the inhabited rooms. Fade gently
    // at the ends of the actual glazed faces rather than lighting a plane.
    if(z> -11.3&&z<18.65&&x>11.65&&x<15.665){
      const spill=.243*clamp((x-11.65)*.33)**1.6*clamp((y+.44)*.62)*clamp((8.06-y)*.72)
      dx+=spill;dy+=spill*clamp((2.37-y)*.29,-.62,.62);glow+=spill
    }
    if(z> -11.35&&z< -7.22&&x>1.88&&x<15.16){
      const spill=.171*clamp((-7.22-z)*.31)**1.65*clamp((y-.26)*.79)*clamp((8.28-y)*.82)
      dz-=spill;dy+=spill*.23;glow+=spill
    }
    if(z>14.56&&z<18.61&&x>-.44&&x<13.43){
      const spill=.226*clamp((z-14.56)*.327)**1.63*clamp((y-2.97)*.86)*clamp((7.7-y)*.91)
      dz+=spill;dy+=spill*.25;glow+=spill
    }
    const direction=.5/Math.sqrt(.000001+dx*dx+dy*dy+dz*dz)
    this.incident.push(normalized(.5+dx*direction),normalized(.5+dy*direction),
      normalized(.5+dz*direction),layer)
    // Carry the same clearance envelope through the full gust cycle.
    const clip=clamp(clear/Math.max(.01,bend+flutter))
    this.xyz.push(x,y,z)
    this.uv.push(ushort(u),ushort(v))
    this.skin.push(kind,normalized(seed),normalized(age),normalized(ao))
    this.flex.push(this.phase,ushort(bend*clip*.8),ushort(flutter*clip*4.),ushort(glow*.6))
  }
  // `mirrored` swaps the diagonal for a back shell whose grid is built
  // with emit(1-u,...). Mirroring u reverses the physical u direction, so
  // the same local diagonal becomes the opposite diagonal in world space.
  // Matching the front diagonal keeps the two thin shells parallel; both
  // mirrored triangles share that A-D diagonal and keep the downward winding.
  patch(n,m,emit,mirrored=false){
    const first=this.xyz.length/3
    for(let j=0;j<=m;j++)for(let i=0;i<=n;i++){
      emit(i/n,j/m)
      if(i===n||j===m)continue
      const a=first+j*(n+1)+i,b=a+n+1
      if(mirrored)this.indices.push(a,a+1,b+1,a,b+1,b)
      else this.indices.push(a,a+1,b,b,a+1,b+1)
    }
  }
  // Tangentially independent front, back and rim normals preserve the
  // rounded wet lip without smearing the blade normal across its thickness.
  lamina(n,m,thickness,emit){
    if(!thickness){
      this.patch(n,m,(u,v)=>emit(u,v,0,0))
      return
    }
    this.patch(n,m,(u,v)=>emit(u,v,thickness*.5,1))
    this.patch(n,m,(u,v)=>emit(1-u,v,-thickness*.5,2),true)
    for(const side of [0,1]){
      this.patch(1,m,(t,v)=>emit(side,v,(t-.5)*thickness,3))
      this.patch(n,1,(u,t)=>emit(u,side,(t-.5)*thickness,3))
    }
  }
  finish(name){
    if(!this.indices.length)return
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.Float32BufferAttribute(this.xyz,3))
    g.setAttribute('uv',new T.Uint16BufferAttribute(this.uv,2,true))
    g.setAttribute('skin',new T.Uint8BufferAttribute(this.skin,4,true))
    g.setAttribute('flex',new T.Uint16BufferAttribute(this.flex,4,true))
    g.setAttribute('incident',new T.Uint8BufferAttribute(this.incident,4,true))
    if(this.span){
      const n=this.xyz.length/3,width=new Float32Array(n),length=new Float32Array(n)
      for(const [i,[w,l]] of this.span){width[i]=w;length[i]=l}
      g.setAttribute('leafwidth',new T.BufferAttribute(width,1))
      g.setAttribute('leaflength',new T.BufferAttribute(length,1))
    }
    g.setIndex(this.indices)
    g.computeVertexNormals()
    const norm=Int16Array.from(g.attributes.normal.array,v=>Math.round(v*32767))
    g.setAttribute('normal',new T.BufferAttribute(norm,3,true))
    g.computeBoundingSphere()
    g.boundingSphere.radius+=1.4
    const m=new T.Mesh(g,this.material)
    m.name=name
    this.parent.add(m)
    this.meshes.push(m)
    this.allocate()
    return m
  }
}

// The woody axes are tapered tubes parallel-transported along a curved path.
// Carry the displacement at both ends in the same space as the leaf bases.
export function stalk(b,path,kind,seed,age,radius,radial,segments,ao=.72){
  const d=new T.Vector3(),x=new T.Vector3(1,0,0),z=new T.Vector3()
  let center,rad
  b.patch(radial,segments,(u,t)=>{
    if(u===0){
      const a=path(Math.max(0,t-.01)),c=path(Math.min(1,t+.01))
      center=path(t);rad=radius(t)
      d.set(c[0]-a[0],c[1]-a[1],c[2]-a[2]).normalize()
      if(Math.abs(x.dot(d))>.96)x.set(0,0,1)
      z.crossVectors(x,d).normalize()
      x.crossVectors(d,z).normalize()
    }
    const angle=u*TAU
    const dr=rad*(1+.044*Math.sin(5*angle+6*t+23*seed)+.019*Math.sin(3*angle+17*t))
    const cs=Math.cos(angle)*dr,sn=Math.sin(angle)*dr
    b.point(center[0]+cs*x.x+sn*z.x,center[1]+cs*x.y+sn*z.y,
      center[2]+cs*x.z+sn*z.z,u,t,kind,seed,age,ao+.16*t,center[3])
  })
}

export function oval(b,p,width,height,depth,angle,kind,seed,age,n=7,m=5){
  const c=Math.cos(angle),s=Math.sin(angle)
  b.patch(n,m,(a,f)=>{
    const q=Math.PI*(f-.5)*.99,r=Math.cos(q)
    const x=width*r*Math.cos(a*TAU),z=depth*r*Math.sin(a*TAU)
    b.point(p[0]+x*c-z*s,p[1]+Math.sin(q)*height,p[2]+x*s+z*c,a,f,kind,
      seed,age,.53+.4*f,p[3])
  })
}
