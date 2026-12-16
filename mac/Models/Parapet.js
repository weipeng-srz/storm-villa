import {Bed,clamp,leaf,oval,randSource,stalk,TAU} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'

const {abs,cos,sin,PI,min,tanh,exp}=Math
const spiral=2.399963
const arc=t=>sin(t*PI)
const limit=(v,edge,r)=>v<edge-r?v:edge-r*(1-tanh((v-edge+r)/r))
const train=(v,l,r,w)=>limit(-limit(-v,-l,w),r,w)

// The stone lip ends at z=-10.43, with only 8 cm of air for the pendant
// shoots. Limit both sway components, including the adverse flutter phase.
class Trough extends Bed{
  root(...p){
    super.root(...p)
    this.roof=false
  }
  point(x,y,z,u,v,kind,seed,age,ao,bend=0,flutter=0,layer=0){
    if(kind!==leaf.soil){
      const back=this.hanging&&z> -10.455&&y<4.753?-10.423:-11.217
      x=train(x,1.203,5.747,.127)
      z=train(z,back,-10.353,this.hanging?.022:.113)
      const across=min(x-1.203,5.747-x)
      const depth=min(z-back,-10.353-z)
      const clip=clamp(min(across/(.001+1.49*bend+.71*flutter),
        depth/(.001+.72*bend+1.29*flutter)))
      bend*=clip
      flutter*=clip
    }
    super.point(x,y,z,u,v,kind,seed,age,ao,bend,flutter,layer)
  }
}

// The same mound surface supports the seedlings and the chips of bark.
// Sink its irregular outer edge into the stone instead of leaving a seam.
function soil(x,z){
  const margin=min(x-1.224,5.718-x,z+11.195,-10.444-z)
  const mound=.059+.018*sin(8*x+5*z)+.011*cos(21*z-11*x)
  const litter=.005*sin(63*x+47*z)+.004*cos(87*x-29*z)
  return 4.735+clamp(margin/.063)*(mound+litter)
}

function mulch(b){
  const rng=randSource(94192)
  b.root(3.45,4.74,-10.81,2.5)
  b.patch(156,28,(u,v)=>{
    const x=1.222+4.499*u+.003*sin(29*v)
    const z=-10.439-.759*v+.004*cos(45*u)
    b.point(x,soil(x,z),z,u,v,leaf.soil,.52,.67,.31+.28*rng())
  })
  for(let i=0;i<226;i++){
    const x=1.265+rng()*4.388,z=-10.481-rng()*.648,r=.007+.014*rng()
    const p=[x,soil(x,z)-.004,z,0]
    oval(b,p,r*1.43,r*.64,r*.84,TAU*rng(),i%4?leaf.soil:leaf.bark,rng(),.84,5,3)
  }
}

class Companion extends Plant{
  leaflet(p,yaw,L,pitch,age,light,slender=false){
    const width=L*(slender?this.r(.113,.176):this.r(.205,.307))
    const c=cos(yaw),s=sin(yaw),seed=this.seed(),roll=this.r(-.491,.49)
    const path=arch(p,yaw,L*cos(pitch),L*sin(pitch),L*this.r(.044,.153),
      L*.041,L*this.r(-.086,.086))
    this.b.patch(slender?2:4,slender?4:6,(u,t)=>{
      const v=u*2-1,q=abs(v)
      const w=width*(.037+arc(t**(slender?.79:1.228))**.561)
      const x=w*v*(1+.083*sin(19*t+v+seed*13))
      const fold=w*((.36-.63*t)*q+.09*q*sin(t*17+seed*41)+v*roll*t)
      const [px,py,pz,bend]=path(t)
      this.b.point(px-s*x,py+fold,pz+c*x,u,t,slender?leaf.lance:leaf.glossy,
        seed,age,light+.194*t+.057*q,bend,L*.052*t*t,1)
    })
  }

  // Unequal, windward sprays merge the lower outlines of the existing
  // small trees. Young tips rise above the older pairs on each shoot.
  spray(a){
    const {b,h,p}=this
    const stem=arch(p,a,.203*h,.61*h,-.054*h,.012*h)
    stalk(b,stem,leaf.bark,this.tint,.644,t=>h*(.017-.012*t),6,7,.283)
    for(let j=0;j<7;j++){
      const f=(j+1)/7,yaw=a+sin(j*spiral)*1.691+this.r(-.317,.317)
      const shoot=arch(stem(f),yaw,h*this.r(.216,.493),h*this.r(.174,.36),
        h*.038,.024*h,h*this.r(-.092,.092))
      stalk(b,shoot,leaf.stem,this.seed(),.46,t=>.0037-.0029*t,4,7,.328+.194*f)
      for(let i=2;i<=7;i++){
        const q=shoot(i/7),age=clamp(.948-.109*i+this.r(-.104,.092))
        for(const side of [-1,1]){
          const theta=yaw+side*this.r(.679,1.431)
          const L=this.r(.052,.106)*(.704+.371*arc(i/8))
          this.leaflet(q,theta,L,.681-.12*age-.117*(7-i)+this.r(-.452,.103),age,.276+.353*f)
        }
      }
    }
  }

  fern(){
    const {b,h,p}=this
    for(let i=0;i<8;i++){
      const f=i/7,a=this.offset+spiral*i,age=.856-.687*f
      const path=arch(p,a,h*(.942-.658*f),h*(.131+.732*f),
        h*this.r(.183,.269),.061*h,h*this.r(-.115,.115))
      const n=24+2*Math.floor(this.r(0,5))
      stalk(b,path,leaf.stem,this.tint,age,t=>h*(.0082-.0069*t),4,n,.467)
      for(let j=4;j<=n;j++){
        const t=j/n,side=j===n?0:j%2?1:-1
        const length=h*(.064+.114*arc(t)**.678)*this.r(.774,1.08)
        const theta=a+side*(1.43-.701*t*t+this.r(-.117,.137))
        this.leaflet(path(t),theta,length,.314*f-.29*t+this.r(-.119,.142),
          age,.389+.267*t,true)
      }
    }
  }

  creep(a){
    const {h,p,b}=this
    const shoot=arch(p,a,h,h*this.r(.074,.293),h*.212,h*.011,h*this.r(-.251,.286))
    stalk(b,shoot,leaf.stem,this.tint,.6,t=>.0027-.00191*t,3,8,.32)
    for(let i=1;i<=8;i++){
      const q=shoot(i/8)
      for(const side of [-1,1]){
        this.leaflet(q,a+side*this.r(.593,1.49),this.r(.032,.067),
          this.r(.044,.847),.92-.093*i,.343+.171*i/8)
      }
    }
  }

  trail(sway){
    const {b,p,h}=this,seed=this.tint
    const runner=t=>{
      const s=clamp((t-.28)/.72)
      const x=p[0]+sway*(.36*t+.64*t*t)+.017*sin(t*10+seed*12)*t
      const y=p[1]+.051*arc(clamp(t/.51))-h*s
      const z=p[2]+(-10.393-p[2])*(1-exp(-12*t))+.008*sin(11*t)*t
      return [x,y,z,.014*s*s]
    }
    b.hanging=true
    stalk(b,runner,leaf.stem,seed,.539,t=>.0027-.0021*t,4,18,.566)
    for(let j=3;j<=18;j++){
      const t=j/18,q=runner(t)
      const a=(j%2===1?.153:PI-.153)+this.r(-.131,.132)
      this.leaflet(q,a,this.r(.042,.074)*(1-.39*t),this.r(-.729,-.061),
        .91-.676*t,.61)
    }
    b.hanging=false
  }
}

export function parapet(scene,U){
  const b=new Trough(scene,wildMaterial(U),U.lamps?.value??[])
  const specimen=(x,z,h)=>new Companion(b,x,soil(x,z)-.012,z,h)
  const rng=randSource(536433)
  mulch(b)
  for(let i=0;i<38;i++){
    const x=1.358+4.173*(i+rng()*.72)/38,z=-11.05+.49*rng()
    const plant=specimen(x,z,.119+.141*rng())
    for(let j=0;j<3;j++)plant.creep(plant.offset+j*spiral)
  }
  for(const [x,z,h,a] of [
    [1.56,-10.767,.447,2.16],[2.137,-11.006,.954,3.44],[2.396,-10.613,.496,2.57],
    [2.951,-10.912,.514,.17],[3.098,-11.107,1.21,.46],[3.241,-11.027,.843,2.73],
    [3.519,-10.682,.435,3.16],[3.637,-11.063,1.073,2.774],[3.97,-10.797,.631,.27],
    [4.135,-10.949,.861,3.367],[4.389,-11.064,.947,3.621],[4.746,-10.599,.372,2.48],
    [5.151,-10.922,.685,2.71],[5.36,-10.607,.489,1.116]
  ])specimen(x,z,h).spray(a)
  for(const [x,z,h] of [[1.428,-10.561,.283],[1.957,-10.714,.413],[2.728,-10.567,.334],
    [3.202,-10.643,.471],[3.811,-10.533,.238],[4.219,-10.738,.428],[5.071,-10.629,.391],
    [5.47,-10.861,.307]])specimen(x,z,h).fern()
  for(const [x,drop,sway] of [[1.552,.147,.051],[1.688,.235,-.079],[2.565,.121,.109],
    [3.009,.216,.067],[3.124,.157,-.069],[4.613,.133,.086],[5.176,.21,-.071],[5.32,.17,.108]]){
    specimen(x,-10.573,drop).trail(sway)
  }
  b.finish('Tea room · fern bank, wet mulch and creeping vines')
  return b.meshes
}
