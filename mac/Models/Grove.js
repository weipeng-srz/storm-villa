import {Bed,clamp,leaf,oval,stalk,TAU} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {hills} from '../Scene/forest.js'

const {abs,cos,sin,PI,hypot,min,tanh}=Math
const golden=2.399963
const fukugi={length:.082,width:.282,shoulder:1.18,tip:.55,pitch:.25,tint:.346}
const fig={length:.069,width:.241,shoulder:.82,tip:.71,pitch:-.17,tint:.42}
const mangosteen={length:.095,width:.203,shoulder:.92,tip:.656,pitch:-.35,tint:.238}
const pittosporum={length:.068,width:.233,shoulder:1.79,tip:.461,pitch:.273,tint:.68}

// The gallery eave projects farther than its glass. Use a continuous
// setback through the change of height, including the peak gust envelope.
class GalleryBed extends Bed{
  root(...args){
    super.root(...args)
    this.eave=this.wall
    this.wall=false
  }
  point(x,y,z,u,v,kind,seed,age,ao,bend=0,flutter=0,layer=0){
    if(this.eave){
      const t=clamp((y-2.17)/1.59)
      const edge=15.354-.535*t*t*(3-2*t)
      if(x>edge-.461)x=edge-.461+.461*tanh((x-edge+.461)/.461)
      const clip=clamp((edge-x)/(.001+1.5*bend+.69*flutter))
      bend*=clip
      flutter*=clip
    }
    super.point(x,y,z,u,v,kind,seed,age,ao,bend,flutter,layer)
  }
}

class Tree extends Plant{
  // A short petiole widens into the blade. The two halves meet along a
  // folded midrib. Only the free portion carries local wind and rain loads.
  bladeAt(p,a,pitch,age,ao,scale){
    const s=this.species
    const seed=clamp(this.hue+this.r(-.19,.19)+.39*clamp(1-5*age))
    const L=s.length*scale*this.r(.71,1.24)
    const w=L*s.width*this.r(.79,1.161),twist=this.r(-.67,.67)
    const bow=this.r(.073,.164),turn=this.r(-.14,.14)
    const ca=cos(a),sa=sin(a),cp=cos(pitch),sp=sin(pitch)
    const rings=this.distant?5:9
    this.b.patch(this.distant?2:4,rings,(u,f)=>{
      const t=f===0?0:.108+.892*(f*rings-1)/(rings-1)
      const q=2*u-1,v=clamp((t-.108)/.892)
      const r=w*(.028+sin(PI*v**s.shoulder)**s.tip)
      const x=q*r*(1+.103*sin(9*v+seed*33+q))
      const curl=.35-.53*v+.24*(1-age)
      const y=L*bow*4*t*(1-t)+r*(abs(q)**1.28*curl+twist*q*t+.096*sin(15*v+seed*43)*q)
      const side=x+L*turn*t*t,forward=L*cp*t-y*sp
      this.b.point(p[0]+ca*forward-sa*side,p[1]+L*sp*t+y*cp,p[2]+sa*forward+ca*side,
        u,t,leaf.glossy,seed,age,ao+.196*t+.08*abs(q),
        p[3]+L*.057*t*t,L*.061*v*v,1)
    })
  }

  // Opposite pairs on Garcinia, alternate sprays on the fig and tight
  // terminal whorls on Pittosporum. Nodes coincide with the stem rings.
  shoot(p,a,L,tilt,ao){
    const s=this.species,whorl=s===pittosporum,pairs=s===fukugi||s===mangosteen
    const n=Math.floor(pairs?this.r(4,7):this.r(8,13))
    const rotation=this.r(-.53,.53),phase=this.r(0,TAU)
    const shoot=arch(p,a,L*cos(tilt),L*sin(tilt),this.r(-.14,.076)*L,L*.066,this.r(-.25,.25)*L)
    stalk(this.b,shoot,leaf.stem,this.seed(),.39,t=>.00234-.00173*t,3,whorl?n*2:n,ao-.11)
    const ageBase=this.r(.414,.874)
    for(let i=1;i<=n;i++){
      const t=i/n,age=clamp(ageBase-.48*t+this.r(-.092,.116),.046,.978)
      const f=whorl?.5+.5*t:t
      const at=shoot(f)
      const yaw=whorl?phase+i*golden:a+rotation
      for(let side=0;side<(pairs?2:1);side++){
        const sign=pairs?(side?1:-1):i%2?1:-1
        const spread=whorl?0:sign*(1.39-.753*t*t)
        const pitch=s.pitch+.28*tilt+.36*t*t-.44*age+this.r(-.37,.31)
        const size=(.83+.22*sin(PI*t))*(1-.262*clamp(1-5*age))
        this.bladeAt(at,yaw+spread+this.r(-.276,.276),pitch,age,ao+.138*t,size)
      }
    }
    // The tiny paired figs grow at the leaf axil, on older wood.
    if(s===fig&&ageBase>.75&&this.rng()<.18){
      const q=shoot(2/n)
      for(const side of [-1,1]){
        const r=this.r(.0052,.0091)
        const fruit=[q[0]-side*r*sin(a),q[1]-r*.68,q[2]+side*r*cos(a),q[3]]
        oval(this.b,fruit,r,1.13*r,r,a,leaf.nut,this.tint,ageBase,5,3)
      }
    }
  }

  // Every bough bears laterals and short green shoots. A single gust
  // phase passes through the hierarchy, with more flex at higher orders.
  bough(p,a,reach,rise,f){
    const s=this.species,r=this.radius,h=this.h
    const L=hypot(reach,rise)
    const wood=arch(p,a,reach,rise,this.r(-.09,.094)*L,L*.027,this.r(-.211,.179)*L)
    const width=min(.041,h*.012)*(1-.53*f)
    const ao=.241+.25*f
    stalk(this.b,wood,leaf.bark,this.tint,.65,t=>width*(1-.827*t),6,6,ao)
    for(let i=0;i<5;i++){
      const u=(i+2)/6,q=wood(u)
      const angle=a+(i===4?0:i%2?1:-1)*this.r(.61,1.41)
      const length=r*this.r(.234,.399)*(1-.34*f)
      const lift=h*this.r(.032,.101)+(s===fukugi?.11:0)
      const axis=arch(q,angle,length,lift,-.04*length,.043*length,this.r(-.18,.18)*length)
      const n=this.distant?5:this.h<1.9?3:4
      stalk(this.b,axis,leaf.bark,this.seed(),.49,t=>width*(.422-.323*t),4,n+1,ao+.085)
      for(let j=0;j<n;j++){
        const yaw=angle+(j===n-1?0:j%2?-1:1)*this.r(.784,1.481)
        const tilt=this.r(-.43,.838)+.32*f+(s===pittosporum?.37:s.pitch*.66)
        const d=this.r(.148,.253)*(this.distant?1.42:s===pittosporum?.711:1)
        this.shoot(axis((j+2)/(n+1)),yaw,d,tilt,ao+.098*u+.037*j)
      }
    }
  }

  grow(species,radius){
    const {p,h,b}=this
    this.species=species
    this.hue=species.tint+this.r(-.117,.138)
    this.radius=radius
    this.distant=h>6
    const bush=species===pittosporum,paired=species===mangosteen||species===fukugi
    const tiers=this.distant?9:bush?5:7
    const count=paired?tiers:tiers*2,base=Math.round(count*(bush?.29:.814))
    const tilt=this.r(.057,.256)*radius,a=this.offset
    const height=h*(bush?.64:.826)
    const axis=t=>[p[0]+tilt*t*t*cos(a)+radius*.052*sin(t*6.67)*t,
      p[1]+height*t,p[2]+tilt*t*sin(a)+radius*.083*sin(t*4.62)*t,.013*h*t*t]
    const width=h*(species===fig?.024:.018)
    stalk(b,axis,leaf.bark,this.tint,.748,
      t=>width*(.977-.812*t+.43*Math.exp(-17*t)),10,count+base,.27)
    for(let i=0;i<7;i++){
      const q=axis(1/(count+base)),r=a+i*golden
      const root=arch(q,r,width*this.r(2.2,4.61),p[1]-q[1]-.031,-width*.52,-q[3])
      stalk(b,root,leaf.bark,this.tint,.841,t=>width*(.53-.43*t),5,4,.216)
    }
    for(let i=0;i<count;i++){
      const t=(base+i+1)/(base+count),f=i/(count-1)
      const root=axis(t)
      const spread=bush?.99-.59*f*f:1-.838*f**2.42
      const orientation=a+i*(paired?PI*.52:golden)+this.r(-.253,.253)
      for(let side=0;side<(paired?2:1);side++){
        const yaw=orientation+side*PI+this.r(-.125,.125)
        const reach=radius*spread*this.r(.519,.77)
        const rise=h*(bush?this.r(.119,.247):this.r(.027,.127))
        this.bough(root,yaw,reach,rise,f)
      }
    }
  }
}

export function grove(scene,U){
  const b=new GalleryBed(scene,wildMaterial(U),U.lamps?.value??[])
  const tree=(x,y,z,h,r,s)=>new Tree(b,x,y,z,h).grow(s,r)

  // The low rain court is left open. A wind-pruned fig rises through
  // Pittosporum in the existing stone trough above the tea room.
  tree(1.72,4.709,-10.92,1.294,.581,pittosporum)
  tree(2.77,4.709,-10.84,.916,.429,pittosporum)
  tree(3.803,4.709,-10.889,1.786,.649,fig)
  tree(4.765,4.709,-10.91,1.538,.628,pittosporum)
  b.finish('Tea room parapet · fig and Japanese pittosporum')

  tree(14.286,.978,-3.991,2.413,.746,fukugi)
  b.finish('East court · fukugi')
  // Keep the climbing aroids, orchids and palm trunks in the foreground.
  tree(14.76,.494,.944,2.793,.696,fig)
  tree(14.609,.494,5.05,3.179,.775,mangosteen)
  tree(14.558,.494,8.403,2.616,.708,fukugi)
  b.finish('Garden windows · evergreen island trees')

  tree(11.322,.101,11.477,3.763,.976,fig)
  tree(12.354,.101,12.652,2.914,.743,fukugi)
  tree(14.577,.169,10.296,2.951,.733,mangosteen)
  b.finish('Sunken garden · figs and Garcinia')
  tree(13.562,.164,12.721,4.52,.892,fukugi)
  tree(13.971,.164,15.563,5.249,1.127,fig)
  tree(14.537,.164,17.49,3.518,.731,mangosteen)
  b.finish('Bath court · upper branches')

  // The ridge already has masses of understory. Only emergent crowns
  // show above the north and east façades, so spend the detail there.
  const ridge=(x,z,h,r,s)=>tree(x,hills(x,z)-.163,z,h,r,s)
  ridge(1.627,-22.92,8.672,1.663,fig)
  ridge(4.803,-23.32,10.47,1.82,mangosteen)
  ridge(8.86,-22.701,11.61,1.762,fukugi)
  b.finish('North ridge · exposed broadleaf crowns')
  ridge(26.371,-12.85,12.32,1.872,fig)
  b.finish('East ridge · emergent fig')
  return b.meshes
}
