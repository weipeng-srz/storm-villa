import {Vector3} from 'three'
import {Bed,leaf,clamp,oval,stalk,TAU} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {upper} from '../Scene/layout.js'

const {abs,cos,sin,PI,hypot}=Math
const spiral=2.399963
const offset=([x,y,z,bend],a,r,h,l=0)=>[x+cos(a)*r-sin(a)*l,y+h,z+sin(a)*r+cos(a)*l,bend]
const hash=(i,salt)=>{
  const v=sin((i+1)*12.9898+salt*78.233)*43758.5453
  return v-Math.floor(v)
}
// Ferns follow the same site rule as the orchids: light-facing, well-watered
// clumps keep fresher fronds, while shaded or dry clumps carry more curled
// margins and brown tips. The proportions are per clump; placement is seeded
// per frond so two neighbours never share the same crown.
function growthMix(site){
  const {light,moisture}=site
  return {
    curl:clamp(.18+.52*(1-moisture)+.1*light),
    brown:clamp(.12+.6*(1-moisture)+.1*light),
  }
}

// Local cross section of a turning frond. Keep the parent's bend on the
// entire section, including the insertion points of the individual pinnae.
function section(path,a,t,roll){
  const p=path(t),next=path(Math.min(1,t+.001)),prev=path(Math.max(0,t-.001))
  const along=new Vector3().fromArray(next).sub(new Vector3().fromArray(prev)).normalize()
  const side=new Vector3(-sin(a),0,cos(a))
  side.addScaledVector(along,-side.dot(along)).normalize().applyAxisAngle(along,roll)
  const up=new Vector3().crossVectors(side,along)
  return (x,y,z=0)=>[
    p[0]+side.x*x+up.x*y+along.x*z,
    p[1]+side.y*x+up.y*y+along.y*z,
    p[2]+side.z*x+up.z*y+along.z*z,p[3]]
}

class Fern extends Plant{
  leafNo=0
  salt=.5
  constructor(b,x,y,z,h,mounted=false){
    super(b,x,y,z,h)
    this.mounted=mounted
    this.setSite(mounted)
  }
  setSite(mounted){
    const [x,y,z]=this.p
    const moisture=clamp((mounted?.84:.66)+.2*clamp((3.1-y)/2.0)+.07*clamp((z+4)/12)
      -.1*clamp((y-2.2)/2),.32,.96)
    let light=.32+.22*clamp((y-1)/3.2)
    for(const lamp of this.b.lamps??[]){
      const d=hypot(lamp.x-x,lamp.z-z)
      if(d>3.2)continue
      light+=.3*(1-d/3.2)**1.5
    }
    this.site={moisture,light:clamp(light,.2,.95)}
    this.growth=growthMix(this.site)
    this.salt=this.tint
    this.leafNo=0
  }
  // Per-frond stress is independent of the age ramp: the oldest frond of a
  // clump always carries part of it, while shorter/younger fronds vary.
  frondState(i,n){
    const g=this.growth??{curl:.35,brown:.3}
    const q=n>1?clamp(i/(n-1)):0
    const rank=hash(i+this.leafNo*11.3,this.salt*29+2.1)
    const rank2=hash(i+this.leafNo*5.7,this.salt*19+6.3)
    const old=1-.58*q
    this.leafNo++
    let curl=clamp(g.curl*(.5+1.0*rank)*old)
    let tipDry=clamp(g.brown*(.42+1.08*rank2)*old)
    if(i===0){
      curl=Math.max(curl,g.curl*1.02)
      tipDry=Math.max(tipDry,g.brown*1.02)
    }
    return {curl,tipDry}
  }
  // A crozier unrolls from a thick ascending stipe into a tapered coil.
  // Its folded pinnae are spaced along the outer part of the spiral.
  crozier(a,h){
    const seed=this.r(.46,.86),R=h*this.r(.048,.079),rise=h-1.27*R
    const foot=offset(this.p,a,-.031*h,.026*h)
    const stem=arch(foot,a,rise*.148,rise,0,h*.039)
    const head=stem(1),arc=this.r(1.19,1.58)*TAU
    const coil=t=>{
      const theta=t*arc,r=R*Math.exp(-.153*theta)
      return offset(head,a,R-r*cos(theta),r*sin(theta),.12*t*R)
    }
    stalk(this.b,stem,leaf.stem,seed,.09,t=>R*(.24-.067*t),7,6,.5)
    stalk(this.b,coil,leaf.stem,seed,.06,t=>R*(.174-.119*t),7,36,.79)
    for(let i=0;i<16;i++){
      const t=i/29,s=R*(.37-.47*t),sign=i%2?1:-1
      this.b.patch(4,4,(u,v)=>{
        const q=coil(t+.029*v),r=s*(.17+.66*v+.25*sin(PI*v)+.24*sin(PI*u))
        const phase=arc*(t+.029*v)
        const p=offset(q,a,-r*cos(phase),r*sin(phase),sign*s*v*(.11+.87*u))
        this.b.point(...p.slice(0,3),u,v,leaf.lance,seed,.074,.81,p[3],0,1)
      })
    }
  }

  crown(){
    const h=this.h
    oval(this.b,this.p,h*.089,h*.093,h*.075,this.offset,leaf.bark,this.tint,.7,11,6)
    for(let i=0;i<12;i++){
      const a=this.offset+spiral*i
      const stub=arch(this.p,a,h*this.r(.07,.14),h*this.r(.064,.128),h*.014,0)
      stalk(this.b,stub,leaf.nut,this.seed(),.91,t=>h*(.017-.015*t),4,3,.34)
    }
    this.crozier(this.offset+1.6,h*this.r(.76,1.01))
    if(this.rng()<.61)this.crozier(this.offset-1.6,h*this.r(.33,.66))
  }

  // Asplenium. Successively younger leaves stand more upright and roll
  // in towards the midrib. Older, rain-heavy margins undulate independently.
  nest(){
    this.crown()
    const b=this.b,n=Math.floor(this.r(14,19))
    for(let i=0;i<n;i++){
      const f=i/(n-1),age=clamp(.952-.89*f+this.r(-.043,.044))
      const state=this.frondState(i,n)
      const a=this.offset+i*spiral+this.r(-.24,.24),seed=this.seed()
      const h=this.h*this.r(.84,1.07),roll=clamp(1-age*4.87+state.curl*.42)
      const length=h*(.89-.71*f),rise=h*(.124+.82*f-.17*roll)
      const bow=h*this.r(.181,.242)*(1-.71*f)
      const path=arch(this.p,a,length,rise,bow,h*.077,this.r(-.17,.17)*length)
      const twist=this.r(-.64,.64),w=h*this.r(.099,.147)
      const rib=t=>h*(.0007+.009*(1-t)**1.37)
      stalk(b,path,leaf.stem,seed,age,rib,5,22,.62)
      const thick=h>.58&&i%3!==0
      let frame
      b.lamina(8,22,thick?.00083:0,(u,t,depth,layer)=>{
        if(u===0||u===1)frame=section(path,a,t,twist*t+.104*sin(7*t+seed*13))
        const v=2*u-1,s=abs(v),edge=s*s*s
        const span=w*(.052+sin(PI*t**1.33)**.57)*(1-.31*roll)
        const wave=sin(t*(31+11*seed)+v*1.74+seed*27)+.38*sin(64*t+v*2.1)
        const fold=roll*(.52+.48*t)
        const across=span*v*(1-.81*fold*s+.049*wave*edge)
        const lift=span*(s*(.39-.54*t)+.146*wave*edge+fold*s*s)+depth
        const p=frame(across,lift,span*edge*.064*wave)
        const aged=clamp(age+state.tipDry*(.55*t**4+.08*t*t*s))
        b.point(...p.slice(0,3),u,t,leaf.banana,seed,aged,.34+.46*t**.46+.12*s,
          p[3],.024*h*t*t*s,layer||1)
      })
    }
  }

  // Nephrolepis. Each alternate pair joins a vertex ring of the rachis.
  // The asymmetric auricle at the base and folded tip give the individual
  // pinnae relief on both sides without a cutout texture.
  sword(){
    this.crown()
    const b=this.b,n=Math.floor(this.r(8,13))
    for(let i=0;i<n;i++){
      const f=i/(n-1),a=this.offset+i*spiral+this.r(-.27,.27)
      const h=this.h*this.r(.82,1.096),age=clamp(.92-.77*f+this.r(-.054,.058))
      const state=this.frondState(i,n)
      const seed=this.seed(),twist=this.r(-.68,.68)
      const path=arch(this.p,a,h*(.96-.62*f),h*(.142+.767*f),
        h*this.r(.16,.29)*(1-.53*f),h*.092,h*this.r(-.127,.127))
      const pairs=Math.floor(this.r(14,20)),rings=pairs*2+6
      stalk(b,path,leaf.stem,seed,age,t=>h*(.0018+.0067*(1-t)),4,rings,.54)
      for(let j=0;j<=2*pairs;j++){
        const terminal=j===2*pairs,sign=terminal?0:j%2?1:-1
        if(!terminal&&age>.73&&this.rng()<.088)continue
        const t=(j+4)/rings
        const frame=section(path,a,t,twist*t+.22*sin(t*6.8+seed*TAU))
        const size=.153+.847*sin(PI*t**.783)**.68
        const L=terminal?h*.10:h*size*this.r(.11,.154)
        const w=h/pairs*this.r(.285,.44)*size**.38
        const lift=this.r(-.16,.19)-age*.141-state.curl*.045,sweep=.12+.54*t*t+this.r(-.06,.094)
        const tint=clamp(seed+this.r(-.073,.073))
        b.patch(4,6,(u,v)=>{
          const q=2*u-1,auricle=Math.exp(-((v-.21)**2)*57)*Math.max(0,q)
          const wing=w*q*(.071+sin(PI*v**.78)**.55+.46*auricle)
          const ridge=w*(.19-.49*abs(q))*sin(PI*v)
          const x=terminal?wing:sign*(L*v-wing*sweep)
          const z=terminal?L*v:wing+L*v*sweep
          const p=frame(x,ridge+L*v*(lift+.35*(1-v)),z)
          const aged=clamp(age+state.tipDry*(.52*v**4+.08*v*v*abs(q)))
          b.point(...p.slice(0,3),u,v,leaf.lance,tint,aged,.37+.35*t**.45+.20*v,
            p[3]+L*.043*v*v,L*.076*v*v,1)
        })
      }
    }
  }

  // At a bifurcation each daughter inherits exactly half of the last
  // cross section, including its wind weights. Only free tips flutter.
  fork(start,a,L,slope,w,depth,seed,age,turn){
    const mid=(start.length-1)/2,p=start[mid]
    const fall=this.r(.34,.65)
    // A quadratic centreline preserves the incoming tangent on both
    // sides of the cleft, then opens out under the weight of the tips.
    const path=t=>{
      const half=.5*t*t
      const q=offset(p,a,L*(t+(cos(turn)-1)*half),L*(slope*t-fall*half),L*sin(turn)*half)
      q[3]+=L*.076*t*t
      return q
    }
    const last=[],twist=this.r(-.49,.49)
    const base=section(path,a,0,0)
    const delta=start.map((q,i)=>{
      const v=i/mid-1,b=base(v*w,w*(.099-.32*v*v+.079*Math.exp(-14*abs(v))))
      return q.map((x,k)=>x-b[k])
    })
    let frame
    this.b.patch(mid*2,9,(u,t)=>{
      if(u===0)frame=section(path,a+t*turn,t,twist*t)
      const v=u*2-1
      const width=w*(depth?1+.123*sin(PI*t):.02+.98*(1-t*t)**.59)
      const q=frame(v*width,width*(.099-.32*v*v+.067*v*sin(12*t)+.079*Math.exp(-14*abs(v))))
      for(let k=0;k<3;k++)q[k]+=delta[u*mid*2][k]*(1-t)**3
      if(t===1)last.push(q)
      this.b.point(...q.slice(0,3),u,t,leaf.lance,seed,age,.56+.12*(2-depth)+.15*t,
        q[3],depth?0:.037*L*t*t,1)
    })
    if(depth)for(const side of [-1,1]){
      const edge=side<0?last.slice(0,mid+1):last.slice(mid)
      this.fork(edge,a+turn,L*this.r(.65,.92),slope-fall,w*.526,depth-1,seed,age,
        side*this.r(.42,.82))
    }
  }

  staghorn(a){
    const h=this.h,b=this.b
    // Old papery shields under fresh, scalloped green ones cup the host.
    for(let j=0;j<3;j++){
      const r=h*(.309-.049*j),seed=this.r(.09,.43)
      const state=this.frondState(j,3),aged=clamp(1-j*.287+state.tipDry*.35)
      b.patch(36,8,(u,t)=>{
        const angle=TAU*u+.48*j
        const lobes=.086*sin(9*angle+.6*j)+.046*cos(5*angle)
        const radius=r*(.026+t*(.974+lobes*t*t))
        const y=cos(angle)*radius,z=sin(angle)*radius*.81
        const forward=h*(.12+j*.021)-1.92*z*z-.44*y*y+lobes*radius*.56
        const q=offset(this.p,a,forward,y-h*.045*j,z)
        b.point(...q.slice(0,3),u,t,leaf.lance,seed,aged,.43+.43*t,q[3],.009*t*t,1)
      })
    }
    const base=offset(this.p,a,-.041*h,0)
    const axis=arch(base,a,.191*h,0,0,0)
    stalk(b,axis,leaf.bark,this.tint,.61,t=>h*(.075+.037*sin(t*PI)),12,5,.42)
    const bud=axis(1)
    oval(b,bud,h*.053,h*.077,h*.081,a,leaf.bark,this.tint,.6,10,7)
    for(let i=0;i<7;i++){
      const age=.87-.117*i,theta=a+this.r(-1.09,1.09)
      const state=this.frondState(i,7)
      const aged=clamp(age+state.tipDry*.35)
      const depth=i<5?2:1,w=h*this.r(.059,.093),n=4*2**depth
      const start=Array.from({length:n+1},(_,j)=>offset(bud,theta,0,0,w*(j/n-.5)))
      this.fork(start,theta,h*this.r(.259,.368),1.42-age*1.49,w,depth,
        this.r(.04,.34),aged,this.r(-.26,.26))
    }
  }
}

// Take a real bark vertex and its packed motion from the host, so changes
// to trunk lean, radius or tessellation don't leave epiphytes in mid-air.
function mount(b,host,z,y,h,angle){
  const {skin,normal,position,flex}=host.geometry.attributes
  let best=Infinity,index
  for(let i=0;i<position.count;i++){
    if(skin.array[4*i]!==leaf.palm||abs(position.getZ(i)-z)>.58)continue
    const facing=normal.getX(i)*cos(angle)+normal.getZ(i)*sin(angle)
    const score=(position.getY(i)-y)**2+.06*(1-facing)
    if(score<best){index=i;best=score}
  }
  if(index===undefined)return
  const p=new Vector3().fromBufferAttribute(position,index)
  const fern=new Fern(b,p.x,p.y,p.z,h,true)
  b.phase=flex.array[4*index]
  fern.p[3]=flex.getY(index)*1.25
  fern.staghorn(angle)
}

export function ferns(scene,U){
  const b=new Bed(scene,wildMaterial(U),U.lamps?.value??[])
  const nest=(...p)=>new Fern(b,...p).nest()
  const sword=(...p)=>new Fern(b,...p).sword()

  // Court stone, then the narrow return along the sea. Keep gaps at the
  // two low bollards and stay below the main sightline across the court.
  nest(.44,1.168,-3.75,.63)
  sword(2.08,1.168,-4.61,.53)
  nest(2.93,1.168,-3.52,.46)
  sword(-.159,1.291,-5.59,.58)
  nest(-.125,1.291,-6.82,.65)
  sword(-.164,1.291,-8.63,.592)
  nest(-.118,1.291,-10.13,.517)
  b.finish('Seaward bird’s nest and sword ferns')

  sword(7.59,.998,-3.661,.68)
  nest(10.15,.998,-3.73,.75)
  sword(13.36,.998,-4.58,.774)
  b.finish('Court fern border')

  nest(13.434,.51,2.106,.819)
  sword(13.45,.51,5.138,.883)
  nest(13.506,.51,8.369,.72)
  sword(12.126,.116,9.49,.85)
  b.finish('Fern understory by the pool')

  const host=scene.getObjectByName('Tropical courtyard')
  if(host){
    mount(b,host,1.49,2.19,.89,PI-.33)
    mount(b,host,4.15,2.81,.739,PI+.44)
    mount(b,host,7.62,2.81,.921,PI+.13)
    b.finish('Palm-borne staghorn ferns')
  }

  for(const [step,plant,h] of [[8,sword,.775],[17,nest,.824]]){
    const z=upper.start+(step+.5)*(upper.end-upper.start)/upper.n
    plant(.38,(step+1)*upper.rise/upper.n+.153,z,h)
  }
  sword(.124,3.98,14.975,.538)
  nest(.12,3.98,17.67,.467)
  b.finish('Terrace stair ferns')
  return b.meshes
}
