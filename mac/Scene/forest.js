import * as T from 'three'
import { Bed, leaf, randSource, plantKey, clamp, TAU, stalk } from './floraMesh.js'
import { Plant, arch } from './floraPlants.js'
import { wildMaterial } from './floraLight.js'

// The terrain starts outside the rear and east walls. Using one continuous
// height field on both strips leaves the corner and the ravines watertight.
const rear=-20.9,east=24.22
const {sin,cos,hypot,exp,PI}=Math
const smooth=x=>clamp(x)**2*(3-2*clamp(x))
const bump=d=>exp(-d*d)
const inland=(x,z)=>hypot(Math.max(0,x-east),Math.max(0,rear-z))
export function hills(x,z){
  const d=inland(x,z)
  const r=d+2.67*sin(.112*x+.086*z)+2.1*cos(.087*x-.117*z)
  const fold=3.13*bump((r-13)/5.2)+6.38*bump((r-31)/8.6)
    +10.37*bump((r-57)/10.7)+15.49*bump((r-91)/14.5)
  const massif=1+.246*sin(.068*x-.041*z)+.17*cos(.064*x+.059*z)
  const creek=.84*sin(x*.382+z*.221)+.62*cos(.199*x-.31*z)+.316*sin(.925*x+.456*z)
  const slope=(.193*d+fold*massif+creek)*smooth(d*.14)
  // The wooded valley tapers down toward the sea-facing headland. Keep
  // the existing coastal mountains visible between the crowns and the roof.
  const west=-3.36+.072*Math.max(0,rear-z)+1.33*cos(.165*z)
  const shoulder=smooth((x-west)/49.8)
  const end=smooth((54-z)/24)
  const runoff=13.*(1-smooth((x-west+4.)/7.5)*smooth((54-z)/8.))
  return -.45+Math.min(d,3.)*.097+slope*(.195+.805*shoulder)*end-runoff
}

// Crown shells are built around the ends of actual branching stems.
// Individual clumps have different ellipsoids, lobes, hanging skirts and
// directional lean. Their foliage normals follow the crown, not the facets.
class Grove{
  constructor(parent){
    this.parent=parent
    this.meshes=[]
    this.clear()
  }
  clear(){
    this.xyz=[];this.n=[];this.habit=[];this.motion=[];this.indices=[]
    this.count=0
  }
  emit(x,y,z,nx,ny,nz,kind,hue,ao,sway=0,flutter=0){
    this.xyz.push(x,y,z)
    const scale=32767/(hypot(nx,ny,nz)||1.)
    this.n.push(Math.round(nx*scale),Math.round(ny*scale),Math.round(nz*scale))
    this.habit.push(kind,Math.round(clamp(hue)*255),Math.round(clamp(ao)*255),Math.round(clamp(flutter)*255))
    this.motion.push(Math.round(clamp(sway/1.62)*65535),this.phase||0)
  }
  grid(n,m,emit){
    const first=this.xyz.length/3
    for(let j=0;j<=m;j++)for(let i=0;i<=n;i++){
      emit(i/n,j/m)
      if(j===m||i===n)continue
      const a=first+j*(n+1)+i,b=a+n+1
      this.indices.push(a,a+1,b,b,a+1,b+1)
    }
  }
  terrain(x,z,u,v){
    this.grid(Math.ceil((u-x)/1.6),Math.ceil((v-z)/1.6),(s,t)=>{
      const X=x+(u-x)*s,Z=z+(v-z)*t
      const dx=hills(X-.4,Z)-hills(X+.4,Z),dz=hills(X,Z-.4)-hills(X,Z+.4)
      this.emit(X,hills(X,Z),Z,dx,.8,dz,0,.61,.47)
    })
  }
  stem(a,b,r,k,near){
    this.grid(near?5:3,near?2:1,(u,t)=>{
      const x=cos(TAU*u),z=sin(TAU*u),radius=r*(1.14-.76*t)
      const offset=sin(PI*t)*.116
      this.emit(a[0]+(b[0]-a[0])*t+radius*x+offset,a[1]+(b[1]-a[1])*t,
        a[2]+(b[2]-a[2])*t+radius*z,x,.094,z,128,k,.354+.33*t,a[3]+(b[3]-a[3])*t)
    })
  }
  crown(p,r,h,k,seed,near,far){
    const thick=.71+.42*seed
    const drift=(seed-.5)*.44
    const n=near?10:far?6:8,m=3
    this.grid(n,m,(u,t)=>{
      const a=u*TAU+seed*13.+t*1.64
      const v=(t-.5)*PI*.91
      const form=cos(v),y=sin(v)
      const x=cos(a),z=sin(a)
      const lobe=sin(3*a+seed*49.+t*2.35)*.237+sin(5*a+1.116*t)*.216+cos(7*a+seed*5)*.094
      const radius=form*r*(1.039+lobe+.26*t)
      const px=p[0]+radius*x+r*drift*y
      const py=p[1]+h*(.68*y+form*(.371*sin(a*4+seed*9)+.51*lobe))
      const pz=p[2]+radius*z*thick
      const age=.49+.41*t+.174*lobe
      this.emit(px,py,pz,x*form,y-lobe*.371,z*form/thick,255,k,age,p[3]+t*.037*h,.41+.57*t)
    })
  }
  tree(x,z){
    const d=inland(x,z),near=d<15,far=d>56
    const rng=randSource(plantKey(x,0,z,9738))
    const y=hills(x,z),seed=rng(),a=rng()*TAU
    const gap=(near?.73:far?1.13:.98)*(.757+.243*smooth(x/29.))
    const h=(3.72+rng()*4.63)*gap,r=(.937+rng()*.992)*gap
    const lean=.044+.122*rng(),bend=h*(.019+.029*rng())
    const stem=[x,y-.66,z,0],top=[x+cos(a)*h*lean,y+.82*h,z+sin(a)*h*lean,bend]
    this.phase=Math.round(clamp((x*.74-z*.395)/384+.5)*65535)
    const k=rng()
    this.stem(stem,top,.023*h,k,near)
    this.crown(top,r,h*(.14+.17*seed),k,seed,near,far)
    const count=near?3+Math.floor(1.611*rng()):far?1+Math.floor(1.63*rng()):2+Math.floor(1.7*rng())
    for(let i=0;i<count;i++){
      const f=(i+.5)/count
      const dir=a+i*2.399963+rng()*.31
      const radius=r*(.74+.56*rng()),distance=r*(.632+.614*rng())
      const child=[top[0]+cos(dir)*distance,top[1]-h*(.041+.261*f),top[2]+sin(dir)*distance,bend*.94]
      if(!far){
        const t=.68-.31*f
        const base=stem.map((v,j)=>v+(top[j]-v)*t)
        this.stem(base,child,.012*h,k,false)
      }
      this.crown(child,radius,h*(.119+.127*rng()),clamp(k+rng()*.24-.12),rng(),false,far)
    }
    this.count++
  }
  finish(name){
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.Float32BufferAttribute(this.xyz,3))
    g.setAttribute('normal',new T.Int16BufferAttribute(this.n,3,true))
    g.setAttribute('habit',new T.Uint8BufferAttribute(this.habit,4,true))
    g.setAttribute('motion',new T.Uint16BufferAttribute(this.motion,2,true))
    g.setIndex(this.indices)
    const mesh=new T.Mesh(g,wildMaterial())
    mesh.name=name
    mesh.userData.treeCount=this.count
    this.parent.add(mesh)
    this.meshes.push(mesh)
    this.clear()
  }
}

// Broad-leaved trees on the first slope have individually modelled forks,
// petiole attachment points and leaves all the way up to the skyline.
function galleryTree(bed,x,z){
  const y=hills(x,z)-.38
  const rng=randSource(plantKey(x,y,z))
  const h=4.23+4.32*rng(),r=.017*h
  const plant=new Plant(bed,x,y,z,h)
  const trunk=arch(plant.p,plant.offset,h*.131,h*.704,h*.014,h*.019,.52)
  stalk(bed,trunk,leaf.bark,plant.tint,.57,t=>r*(1.42-.81*t),7,8,.51)
  const k=rng()<.43?leaf.glossy:leaf.lance
  for(let j=0;j<4;j++){
    const a=plant.offset+j*2.399963
    const attach=trunk(j===3?1:plant.r(.49,.911))
    const reach=h*plant.r(.116,.222)
    const branch=arch(attach,a,reach,h*plant.r(.139,.224),-.14,.039,.173)
    stalk(bed,branch,leaf.bark,plant.seed(),.61,t=>r*(.512-.334*t),5,4,.61)
    for(let q=0;q<4;q++){
      const dir=a+q*2.399963
      const f=q===3?1:plant.r(.37,.813)
      const twig=arch(branch(f),dir,h*plant.r(.072,.145),h*plant.r(.073,.139),-.04,.039)
      stalk(bed,twig,leaf.stem,plant.seed(),.588,t=>r*(.16-.116*t),4,2,.63)
      for(let l=0;l<11;l++){
        const base=twig(.69+.031*l)
        const len=h*plant.r(.058,.146)
        const age=clamp(.87-.073*l+plant.r(-.084,.084))
        plant.blade(base,dir+l*2.399963,len,len*plant.r(-.42,.91),len*.182,
          len*plant.r(.243,.487),k,age,0)
      }
    }
  }
}

// Small, uneven sedge clumps catch the light between the larger roots.
// Their narrow blades taper and bend along a shared path independently
// of camera direction.
function groundCover(bed,x,z,rng){
  const y=hills(x,z)-.082
  const height=.26+rng()*.497
  bed.root(x,y,z,height)
  for(let i=0;i<8;i++){
    const a=i*2.399963+1.37*rng(),r=height*(.43+.44*rng())
    const dx=cos(a),dz=sin(a),h=height*(.55+.41*rng())
    const seed=rng(),age=.29+.61*rng()
    bed.patch(1,2,(u,t)=>{
      const w=(u-.5)*(.032+.061*height)*(1.026-t)
      bed.point(x+t*r*dx-w*dz,y+h*t*(1.62-1.07*t),z+t*r*dz+w*dx,u,t,leaf.grass,
        seed,age,.31+.499*t,.059*t*t,.018*t*t)
    })
  }
}

export function forest(parent,U){
  const grove=new Grove(parent)
  const fringe=new Bed(parent,wildMaterial(),U.lamps?.value??[])
  for(const [x,z,u,v,name] of [[-6.,-124.,112.,rear,'North'],[east,rear,112.,54.,'East']]){
    if(name==='North'){
      grove.terrain(x,z,east,v)
      grove.terrain(east,z,u,v)
    }else grove.terrain(x,z,u,v)
    const rng=randSource(plantKey(x,0,z,44328))
    for(let row=z;row<v;row+=2.64){
      for(let col=x;col<u;col+=2.64){
        const X=col+.29+2.027*rng(),Z=row+.29+2.027*rng()
        const d=inland(X,Z)
        if(d<4.53||X<.63+.077*d||Z>46.61||X>u||Z>v)continue
        const close=d<13.7&&X<38.6&&Z<26.
        if(close){
          if(rng()<.39)galleryTree(fringe,X,Z)
          else if((plantKey(X,0,Z,7919)>>>9)%100<55)grove.tree(X,Z)
          continue
        }
        if(rng()>(d>56?.481:d>28?.761:.968))continue
        grove.tree(X,Z)
      }
    }
    grove.finish(name+' ridge forest')
    // Full leaf geometry in front of the first trunks and in the lower
    // understorey seen from inside. Never use camera-facing impostors.
    for(let i=0;i<138;i++){
      const along=(i+.13+rng()*.74)/138,cross=1.72+10.71*rng()**1.61
      const X=name==='East'?east+cross:1.27+22.34*along
      const Z=name==='East'?rear+42.94*along:rear-cross
      const h=.937+1.696*rng()+.039*cross
      const specimen=new Plant(fringe,X,hills(X,Z)-.157,Z,h)
      specimen.tuft([leaf.fern,leaf.glossy,leaf.banana,leaf.split,leaf.lance][Math.floor(5*rng())],
        8+Math.floor(5*rng()),.65,0)
    }
    for(let i=0;i<426;i++){
      const along=rng(),cross=1.12+10.46*rng()
      const X=name==='East'?east+cross:1.01+22.81*along
      const Z=name==='East'?rear+42.21*along:rear-cross
      groundCover(fringe,X,Z,rng)
    }
    // Slender crowns rise through the broadleaf canopy in small clumps.
    // Keep the extra silhouettes off the open sea and the western pass.
    for(let i=0;i<10;i++){
      const offset=i===0?0:1.91*(i%3)+rng()*1.23
      const a=1.839*Math.floor(i/3)
      const X=(name==='East'?46.3:35.1)+sin(a)*6.83+offset
      const Z=(name==='East'?2.1:-43.61)+cos(a)*13.1+offset*.38
      const h=7.7+4.33*rng(),dx=.38+1.09*rng(),dz=rng()*.93-.47
      const palm=new Plant(fringe,X,hills(X,Z)-.37,Z,h)
      const path=arch(palm.p,Math.atan2(dz,dx),hypot(dx,dz),h,.12,.018*h,.429)
      stalk(fringe,path,leaf.palm,palm.tint,.67,t=>.153-.057*t,6,10)
      for(let j=0;j<12;j++){
        const f=j/11,reach=(1.73+1.316*rng())*(1-.35*f)
        palm.blade(path(.981+.019*f),2.4*j+palm.offset,reach,reach*(1.41*f-.67),
          reach*.289,reach*.401,leaf.frond,.88-.739*f,0)
      }
    }
    fringe.finish(name+' forest understory')
  }
  return [...grove.meshes,...fringe.meshes]
}
