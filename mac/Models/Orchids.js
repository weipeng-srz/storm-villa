import {Bed,leaf,TAU,clamp,stalk,oval} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {upper} from '../Scene/layout.js'

const {sin,cos,PI,abs,exp,atan2,hypot}=Math
const arc=t=>sin(PI*t)
const mix=(a,b,t)=>a+(b-a)*t
const hash=(i,salt)=>{
  const v=sin((i+1)*12.9898+salt*78.233)*43758.5453
  return v-Math.floor(v)
}
const shift=([x,y,z,bend],a,d,h,s=0,flex=0)=>
  [x+cos(a)*d-sin(a)*s,y+h,z+sin(a)*d+cos(a)*s,bend+flex]

// Growth states are dealt along each plant from its site, not from one
// global age ramp. Light-facing, well-watered roots carry more open
// flowers; shaded or dry sites keep more buds, spent flowers, rolled
// leaves and brown tips. The proportions are per-site, the exact placement
// is seeded per plant so neighbouring orchids never share an inflorescence.
function growthMix(site){
  const {light,moisture}=site
  return {
    spent:clamp(.07+.23*(1-moisture)+.09*(1-light)),
    bud:clamp(.12+.27*(1-light)+.09*moisture),
    curl:clamp(.2+.5*(1-moisture)+.1*light),
    brown:clamp(.13+.6*(1-moisture)+.09*light),
  }
}

// A flower faces out from the spike. X runs across the two wings, Y up
// the dorsal sepal, Z through the mouth of the lip. Units are flower radii.
function corolla(p,a,pitch,roll,r){
  const c=cos(roll),s=sin(roll),up=cos(pitch),tilt=sin(pitch)
  return (x,y,z,flex=0)=>{
    const h=x*s+y*c
    return shift(p,a,r*(z*up-h*tilt),r*(h*up+z*tilt),r*(y*s-x*c),r*flex)
  }
}

class Orchid extends Plant{
  leafNo=0
  salt=.5
  // Map the clump position and nearby warm lamps to a light direction,
  // exposed light level and root-zone moisture. The same site always gives
  // the same growth mix, so the planter reads consistently from both sides.
  setSite(site){
    this.site=site
    this.growth=growthMix(site)
    this.salt=this.rng()
    this.leafNo=0
    this.stats={bud:0,open:0,spent:0,curl:0,brown:0,leaves:0,calyx:0}
  }
  // Deal curled leaves and brown tips along one plant. Older leaves keep
  // more of the curl and dryness, but each leaf has its own stable rank so
  // a plant carries both states at once instead of being uniformly crisp
  // or uniformly scorched.
  leafState(i,n){
    const g=this.growth??{curl:.3,brown:.24}
    const q=n>1?clamp(i/(n-1)):0
    const rank=hash(i+this.leafNo*13.7,this.salt*31+3.7)
    const rank2=hash(i+this.leafNo*7.1,this.salt*17+9.1)
    const old=1-.55*q
    this.leafNo++
    let curl=clamp(g.curl*(.55+1.0*rank)*old)
    let tipDry=clamp(g.brown*(.45+1.05*rank2)*old)
    // The oldest leaf on each plant carries the state at least in part, so
    // every plant shows curling and a brown tip somewhere along its leaves.
    if(i===0){
      curl=Math.max(curl,g.curl*1.05)
      tipDry=Math.max(tipDry,g.brown*1.05)
    }
    this.stats.leaves++
    if(curl>.26)this.stats.curl++
    if(tipDry>.2)this.stats.brown++
    return {
      curl,
      tipDry,
    }
  }
  // Flower state of node `i` on a spike, from the spent foot to the bud
  // tip. `facing` is 1 when the node looks toward the light/lamps and 0
  // when it is turned away; lit nodes open wider, shaded ones stay in bud
  // or fade earlier.
  flowerAge(i,n,q,old,facing){
    const g=this.growth??{spent:.12,bud:.2}
    const light=this.site?.light??.5
    const fac=(facing-.5)*2
    let spentEdge=1-g.spent*(.82+.36*fac)
    let budEdge=g.bud*(1.12-.24*fac)
    if(old){spentEdge=Math.min(.98,spentEdge+.24);budEdge*=.55}
    const qq=clamp(q+(fac-.5)*.11*light)
    // The oldest flower at the foot of a spike is the spent one; this gives
    // every raceme a fading bloom instead of only full flowers and buds.
    if(i===0&&g.spent>.05)spentEdge=Math.min(spentEdge,qq-.001)
    let state='open',age
    if(qq>spentEdge){
      state='spent'
      age=.84+.12*hash(i,this.salt*13+1.3)
    }else if(qq<budEdge){
      state='bud'
      age=.03+.105*hash(i,this.salt*11+7.1)
    }else{
      const u=clamp((qq-budEdge)/Math.max(.001,spentEdge-budEdge))
      age=.29+.48*u+.05*(hash(i,this.salt*7+4.7)-.5)
    }
    return {state,age:clamp(age+this.r(-.018,.018),.02,.99)}
  }

  // The paired rounded wings sit in front of a dorsal and two lower
  // sepals. The cane orchids have a narrower, swept-back outer whorl.
  tepal(frame,r,angle,wing,age,open,wilt){
    const {b,cane}=this
    const seed=clamp(this.blush+this.r(-.047,.047))
    const length=this.r(.95,1.04)*(wing?1:angle===0?1:.93)
    const girth=this.r(.94,1.06)*(wing?(cane?.384:.594):(cane?.209:.364))
    const turn=this.r(-.148,.148)+(wing?Math.sign(angle)*.108:0)
    const cup=this.r(.11,.19)+(wing?.113:0)
    const phase=this.r(0,TAU),twist=this.r(-.11,.11)
    // Pack the last two rings around the rolled edge. The veins fan
    // out of the throat and drift with each tepal's individual twist.
    b.lamina(wing?8:6,10,wing?.00037:0,(u,q,depth,layer)=>{
      const t=q+.224*q*arc(q)
      const v=u*2-1,margin=abs(v),wave=arc(t)
      const shape=arc(t**(wing?1.32:1.04))**((wing?.434:.618)+.053*sin(phase))
      const width=girth*(.029+shape)*(1+.12*v*Math.sign(angle)*wave)
      const wrinkle=sin(17*t+phase+v*2.3)+.41*sin(29*t-v*2)
      const side=v*width*(.48+.52*open)*(1-.25*wilt+.027*wrinkle*margin**3)
      const span=length*t*(.2+.8*open-.29*wilt)+(.29-.24*open)*wave
      const f=angle+turn*t+.062*sin(phase)*wave
      const x=sin(f)*span+cos(f)*side
      const y=cos(f)*span-sin(f)*side-.58*wilt*t*t
      const fold=width*(cup*margin**1.62+twist*v+.038*wrinkle*v**4)
      const veins=.006*wave*cos(13*v+.71*sin(6*t+phase))+.021*wave*exp(-32*v*v)
      const veinU=.5+v*(.194+.218*shape+.043*sin(phase+2.4*v+3*t))+
        .038*wave*sin(phase+v*3.1+4*t)
      const z=(wing?.159:-.026)*wave+.62*(1-open)*t+.21*t-.197*t*t*t+
        fold+veins+wilt*(.14*sin(6*t+phase)*margin+.18*t)+depth/r
      const [px,py,pz,bend]=frame(x,y,z,.046*t*t)
      b.point(px,py,pz,veinU,t,leaf.plumeria,seed,age,.56+.383*t**.46+.051*margin,
        bend,r*(.018+.03*margin)*t*t,layer||1)
    })
  }

  // A scooped, three-lobed labellum. The basal lobes cup the column
  // while the median lobe spreads out, splits and curls under the tip.
  lip(frame,r,age,open){
    const {b,cane}=this,seed=this.seed()
    const seat=(v,t,depth=0)=>{
      const wings=exp(-((t-.275)**2)*31),fan=exp(-((t-.814)**2)*51)
      const width=(.046+.255*wings+.229*fan)*(cane?1.14:1)
      const x=width*v*(.56+.44*open)
      const split=.072*t**5*exp(-20*v*v)
      const y=-.036-.513*t+.054*arc(t)+split+.292*wings*v*v+
        .058*fan*sin(7.4*v+.17)*v
      const z=.087+.496*sin(1.99*t)+.154*wings*v*v-.088*fan*v*v
      const angle=Math.atan2(.987*cos(1.99*t),.513-.17*cos(PI*t))
      return frame(x,y+sin(angle)*depth/r,z+cos(angle)*depth/r,.018*t*t)
    }
    // Offset the lip shell along its true surface normal. The old thickness
    // ran only along the mouth axis (local z); where the labellum cups and
    // curls away from that axis the back shell crossed in front of the
    // front one. The mid-surface and all attributes stay the same.
    const normal=(v,t)=>{
      const e=.02
      const a=seat(Math.max(-1,v-e),t),c=seat(Math.min(1,v+e),t)
      const d=seat(v,Math.max(0,t-e)),f=seat(v,Math.min(1,t+e))
      const ux=c[0]-a[0],uy=c[1]-a[1],uz=c[2]-a[2]
      const tx=f[0]-d[0],ty=f[1]-d[1],tz=f[2]-d[2]
      let nx=uy*tz-uz*ty,ny=uz*tx-ux*tz,nz=ux*ty-uy*tx
      const l=Math.hypot(nx,ny,nz)
      return l>1e-12?[nx/l,ny/l,nz/l]:[0,1,0]
    }
    b.lamina(12,12,.00042,(u,t,depth,layer)=>{
      const v=2*u-1
      let [x,y,z,bend]=seat(v,t)
      if(depth){
        const n=normal(v,t)
        x+=depth*n[0];y+=depth*n[1];z+=depth*n[2]
      }
      b.point(x,y,z,u,t,leaf.spathe,seed,age,.648+.32*t,bend,r*.014*t*t,layer)
    })
    // Two raised keels, the forked callus and paired curling appendages.
    for(const s of [-1,1]){
      const keel=t=>seat(s*(.104+.3*t),.136+t*.502,.00055)
      stalk(b,keel,leaf.spadix,seed,age,t=>r*(.014+.013*arc(t)),5,8)
      if(!cane){
        const tip=seat(s*.58,.96),origin=frame(0,0,0)
        const whisker=t=>{
          const a=t*3.52
          const q=frame(s*(.158*sin(a)+.035*t),-.164*(1-cos(a))*.47,.102*t)
          return q.map((v,k)=>tip[k]+v-origin[k])
        }
        stalk(b,whisker,leaf.plumeria,seed,age,t=>r*(.018-.014*t),5,10)
      }
    }
    // Orchids carry their pollen in a single fused column above the lip.
    const column=t=>frame(0,.017+.091*arc(t),.358*t)
    stalk(b,column,leaf.plumeria,.11,age,t=>r*(.076+.027*arc(t)),9,7,.756)
    oval(b,column(1),.089*r,.076*r,.09*r,0,leaf.plumeria,.18,age,8,5)
    for(const s of [-1,1]){
      const thread=t=>frame(s*(.018+t*.032),.036-.093*t,.314+.118*t)
      // Pollinia are tiny; keep them in the darker green stem material so
      // their 1-2 mm ovals don't alias into bright specks at a distance.
      stalk(b,thread,leaf.stem,seed,age,t=>r*(.016-.006*t),4,4,.79)
      oval(b,thread(1),r*.026,r*.035,r*.024,0,leaf.stem,seed,age,6,4)
    }
  }

  bud(frame,age){
    const seed=this.seed()
    // Three overlapping valves enclose the unopened flower. A pale seam
    // shows through the olive cover as the last bud begins to separate.
    for(let i=0;i<3;i++){
      const a=i*TAU/3
      this.b.patch(6,9,(u,t)=>{
        const v=u*2-1,f=a+v*1.086+.23*t
        const rad=.036+.347*arc(t**1.14)**.56*(1+.06*cos(v*PI))
        const [x,y,z,bend]=frame(rad*cos(f),rad*sin(f),t+.031*v*v*arc(t),.019*t*t)
        this.b.point(x,y,z,u,t,age>.132&&i!==1?leaf.plumeria:leaf.nut,seed,age,
          .53+.37*t+.061*abs(v),bend,.00031*t*t,1)
      })
    }
  }

  flower(p,a,age,size,state='open'){
    const wilt=clamp((age-.78)*5.6),open=clamp((age-.137)*4.4)
    const spent=state==='spent'||age>=.84
    if(age<.165)this.stats.bud++
    else if(spent)this.stats.spent++
    else this.stats.open++
    const pitch=this.r(.094,.42)+.19*(1-open)-1.29*wilt
    const r=size*(.42+.58*clamp(age*3.51))
    const frame=corolla(p,a,pitch,this.r(-.29,.29),r)
    const seed=this.seed()
    // A small green calyx cup seats every tepal on the pedicel tip. It
    // closes the gap between the stalk and the sepals, including on buds.
    const base=frame(0,-.014,0)
    oval(this.b,[base[0],base[1],base[2],base[3]],r*.18,r*.135,r*.18,a,leaf.stem,seed,age,6,4)
    this.stats.calyx++
    if(age<.165){
      this.bud(frame,age)
      return
    }
    if(spent){
      // A spent flower keeps the calyx, the column and two shrivelled
      // tepals with the lip hanging below them. It reads as a fading bloom
      // at the foot of the spike, not a second full flower.
      this.tepal(frame,r,0,false,age,.32,.78)
      this.tepal(frame,r,-(this.cane?2.36:2.32),false,age,.32,.78)
      if(hash(Math.round(p[0]*97+p[2]*41),this.salt*5.3)>.38)
        this.tepal(frame,r,(this.cane?2.36:2.32),true,age,.28,.8)
      this.lip(frame,r,age,.42)
      return
    }
    for(const s of [0,-1,1])this.tepal(frame,r,s*(this.cane?2.36:2.32),false,age,open,wilt)
    for(const s of [-1,1])this.tepal(frame,r,s*(this.cane?1.18:1.287),true,age,open,wilt)
    this.lip(frame,r,age,open)
  }

  // Spear-like juvenile leaves open into two ranks. Older Phalaenopsis
  // blades are fleshy with a folded base, blunt notch and drooping ends.
  strap(p,a,age,length,state){
    const {b,cane,mounted}=this
    const curl=state?.curl??0,dry=state?.tipDry??0
    const seed=this.seed(),young=clamp(1-age*4.55),twist=this.r(-.41,.41)
    const reach=length*(.46+.52*age)*(1-.16*curl)
    const rise=length*(.796-1.02*age-(mounted?.296:0))*(1-.08*curl)
    const bow=length*this.r(.144,.217)*(1+.28*curl)
    const width=length*this.r(.139,.19)*(cane?.71:1)*(1-.12*curl)
    const path=arch(p,a,reach,rise,bow,.067*length,this.r(-.16,.16)*length)
    b.lamina(8,cane?11:17,cane?.001:.0019,(u,t,depth,layer)=>{
      const v=u*2-1,side=abs(v),wave=arc(t)
      const edge=sin(18*t+seed*22+v*1.61)
      const span=width*(.035+arc(t**(cane?1:1.27))**(cane?.716:.445))
      const flare=span*v*(1-.6*young*v*v+.03*edge*v**4)
      // Curled leaves roll their margins further in and hook the tip down.
      const roll=span*(side*(.48-.58*t+.6*curl*Math.min(1,t*1.4))+.092*edge*v**4
        +twist*v*t+.53*young*v*v)
      const rib=wave*.0019*exp(-47*v*v)
      const normal=roll+rib+depth-curl*span*.42*t*t*t
      const pitch=Math.atan2(rise+4*bow*(1-2*t),reach)
      const nick=cane?0:.031*length*t**10*exp(-22*v*v)
      // Brown tips ride on age in the shared shader: add this leaf's own
      // dryness only near the distal edge so the base stays green.
      const aged=clamp(age+dry*(.62*t**4+.08*t*t*side))
      const [x,y,z,bend]=shift(path(t),a,-normal*sin(pitch)-nick,normal*cos(pitch),flare)
      b.point(x,y,z,u,t,leaf.glossy,seed,aged,.39+.44*t**.43+.122*side,
        bend,length*(.007+.021*side)*t*t,layer)
    })
  }

  // Rain-darkened velamen, with a fresh green cap on each root. Some
  // hold fast against the bark, others hang freely below the rosette.
  roots(a){
    const {b,p,h,mounted}=this,n=mounted?12:7
    const wet=this.site?.moisture??.68
    for(let j=0;j<n;j++){
      const seed=this.r(.64,.98),angle=a+(mounted?this.r(-1.33,1.33):j*TAU/n)
      const length=this.r(.188,.389)*h*(.84+.32*wet)
      const width=this.r(.0021,.0039)*h*(.9+.26*wet)
      const sway=this.r(-.067,.061),reach=length*(mounted?this.r(.16,.51):.87)
      const path=t=>{
        const d=reach*(.6*t+.47*sin(2.31*t))+.016*sin(12*t)*t
        const side=sway*t+.019*sin(13*t+seed*7)*t
        const y=mounted?-length*t**1.51+.014*sin(11*t):.067*arc(t)-.041*t*t
        return shift(p,angle,d,y,side,mounted?.019*t*t:0)
      }
      stalk(b,t=>path(.91*t),leaf.bark,seed,.53,t=>width*(1.14-.36*t+.071*sin(t*34)),6,18,.65)
      stalk(b,t=>path(.91+.09*t),leaf.stem,.92,.064,t=>width*(.83-.72*t**3),6,5,.812)
    }
  }

  // Alternate pedicels on exact stem rings, from spent flowers and
  // unopened nodes at the foot to progressively smaller terminal buds.
  spike(base,a,flank,scale,old,crest=0){
    const {b,cane,mounted}=this,n=cane?8:7
    const seed=this.seed(),h=this.h*scale
    const lateral=h*(cane?.271:.427)*flank*this.r(.91,1.11)
    const outward=h*(cane?.19:mounted?.302:.211)*this.r(.91,1.06)
    const rise=h*(cane?.296:mounted?-.106:.432)+h*this.r(-.047,.068)
    const bow=(cane?.049:.15)*h*this.r(.86,1.21)
    const bend=h*this.r(.043,.061)
    const stem=t=>shift(base,a,outward*t,rise*t+bow*4*t*(1-t)+crest*t*(2.7-1.7*t),
      lateral*t**1.47+.009*sin(TAU*t),bend*t*t)
    const first=cane?4:6,rings=first+2*(n-1)
    stalk(b,stem,leaf.stem,seed,.46,t=>h*(.0038-.00232*t),7,rings,.61)
    const az=this.site?.az??-.85
    for(let i=-1;i<n;i++){
      const f=(first+2*i)/rings,p=stem(f),side=i%2===0?1:-1
      const yaw=a+side*this.r(.284,.589)+flank*.155
      const q=clamp((n-i-.62)/n)
      const facing=.5+.5*cos(yaw-az)
      const {state,age}=this.flowerAge(i,n,q,old,facing)
      const node=arch(p,yaw,.008*h,.02*h,.004,0)
      stalk(b,node,leaf.nut,seed,age,t=>h*(.0047-.0043*t),5,4)
      if(i<0)continue
      const size=h*(cane?this.r(.035,.043):this.r(.053,.062))*(.9+.18*facing)
      const strength=clamp(age*4.37)
      const reach=size*(.49+.58*strength+.41*age)
      const lift=size*((.49+.9*side)*strength-.96*clamp((age-.76)*5))
      const pedicel=t=>shift(p,yaw,reach*t,lift*t+.019*arc(t),
        side*size*.49*t*t,.0053*t*t)
      stalk(b,pedicel,leaf.stem,seed,age,t=>.00162*h*(1.08-.38*t+.35*arc(t)),5,6)
      this.flower(pedicel(1),yaw,age,size,state)
    }
  }

  moth(a,crest){
    const {b,p,h}=this
    const crown=arch(p,a,.035*h,.071*h,.01,.001)
    stalk(b,crown,leaf.stem,this.tint,.48,t=>h*(.023-.012*t),9,8,.39)
    // Adjacent plants carry different leaf counts and fan angles, so no
    // two rosettes or racemes share the same outline.
    const leaves=7+Math.floor(this.rng()*4)
    for(let j=0;j<leaves;j++){
      const f=j/(leaves-1),age=clamp(.936-.88*f+this.r(-.026,.026))
      const yaw=a+(j%2?1:-1)*this.r(.7,1.62)
      this.strap(crown(.06+.9*f),yaw,age,h*this.r(.266,.368)*(1-.514*f**3),
        this.leafState(j,leaves))
    }
    this.spike(crown(.33+.08*this.rng()),a+this.r(-.09,.09),1,1,true,crest)
    this.spike(crown(.59+.07*this.rng()),a+this.r(-.1,.1)-.182,-1,.861,false)
  }

  // Jointed Dendrobium pseudobulbs. The oldest cane is bare, the
  // youngest bears small leaves but has yet to send up a raceme.
  dendrobium(a){
    const {b,p,h}=this
    for(let j=0;j<4;j++){
      const old=j===0,young=j===3,seed=this.seed()
      const angle=a+[-1.99,-1.36,1.49,.36][j]+this.r(-.11,.11)
      const height=h*[.352,.562,.418,.273][j]*(.88+.24*this.rng())
      const cane=arch(p,angle,h*[.143,.199,.128,.091][j],height,.033,h*.026)
      const nodes=old?9:young?6:10
      const width=t=>h*(.0042+.0064*arc(t)**.62+.0015*cos(TAU*nodes*t))
      stalk(b,cane,old?leaf.bark:leaf.stem,seed,old?.93:.446,width,8,nodes*4,.57)
      for(let k=1;k<=nodes;k++){
        const t=k/nodes,q=cane(t)
        const sheath=arch(q,angle,.001,.013,.002,.00018)
        stalk(b,sheath,leaf.nut,seed,old?.916:.59,u=>width(t)*(1.03-.52*u),6,3,.66)
        if(old||(!young&&k<5))continue
        const age=clamp(.198+.81*(1-t)-(young?.139:0)+this.r(-.03,.03))
        this.strap(q,a+(k%2?1:-1)*this.r(.74,1.74),age,h*this.r(.137,.229),
          this.leafState(k-1,nodes))
      }
      if(!old&&!young)this.spike(cane(1),a+this.r(-.08,.08),j===1?-1:1,
        j===1?1:.86+.1*this.rng(),j===1)
    }
  }
}

// Loose flowers on the coping stay pinned at the wet contact points.
// The shrinking margins curl above the stone, with only a trace of flutter.
function fallen(b,x,y,z,a,r){
  // A fallen bloom reads as one fallen rosette: six overlapping petals
  // around a fallen lip, already browning. Keeping it one compact cluster
  // prevents a handful of sub-pixel pale specks at a distance.
  const R=r*1.22
  b.root(x,y,z,R)
  for(let j=0;j<6;j++){
    const yaw=a+j*TAU/6+.17*sin(j*2.1+a),seed=.74+.2*hash(j,a*3.7)
    b.patch(5,7,(u,t)=>{
      const v=2*u-1,w=R*(.02+.7*arc(t)**.47)
      const lift=.00082+R*(.132*(1-t)**2+.142*t**4+.204*v*v*arc(t))
      const [px,py,pz]=shift([x,y,z,0],yaw,R*t*(.74+.12*sin(j+a)),lift,w*v)
      b.point(px,py,pz,u,t,leaf.plumeria,seed,.962+.03*hash(j,a),
        .5+.24*t,0,.00042*t**4,1)
    })
  }
  oval(b,[x,y+R*.13,z,0],R*.26,R*.19,R*.29,a,leaf.spathe,.88,.96)
}

export function orchids(scene,U){
  const b=new Bed(scene,wildMaterial(U),U.lamps?.value??[])
  const lamps=U.lamps?.value??[]
  let groupStats={bud:0,open:0,spent:0,curl:0,brown:0,leaves:0,calyx:0},plants=[]
  const finish=name=>{
    const mesh=b.finish(name)
    if(mesh)mesh.userData.growth={...groupStats,plants}
    groupStats={bud:0,open:0,spent:0,curl:0,brown:0,leaves:0,calyx:0}
    plants=[]
    return mesh
  }
  // Site mapping: root-zone moisture and light come from the planter or
  // host, the height above the ground and the nearby warm lamps. The led
  // direction also follows the strongest nearby lamp, or the open sea/sky
  // quarter when no lamp is close.
  function siteFor(x,y,z,host){
    const mounted=!!host
    const moisture=clamp((mounted?.84:.66)+.2*clamp((3.1-y)/2.0)+.07*clamp((z+4)/12)
      -.1*clamp((y-2.2)/2),.32,.96)
    let light=.32+.22*clamp((y-1)/3.2)
    let dx=0,dz=0
    for(const lamp of lamps){
      const d=hypot(lamp.x-x,lamp.z-z)
      if(d>3.2)continue
      const w=(1-d/3.2)**1.5
      light+=.3*w
      dx+=w*(lamp.x-x)/Math.max(.05,d)
      dz+=w*(lamp.z-z)/Math.max(.05,d)
    }
    if(!dx&&!dz){dx=-.62;dz=-.78}
    return {moisture,light:clamp(light,.2,.95),az:atan2(dz,dx)}
  }
  function clump(x,y,z,a,h,cane,blush,{host,crest}={}){
    const plant=new Orchid(b,x,y,z,h)
    plant.blush=blush
    plant.cane=cane
    plant.mounted=!!host
    plant.setSite(siteFor(x,y,z,host))
    if(host){
      // The west-facing bark vertices on rings 15 and 10 of the two
      // courtyard palms. Inherit both their phase and their local bend.
      b.root(host[0],.42,host[1],h)
      plant.p[3]=host[2]
    }
    // A seeded yaw spin keeps neighbouring rosettes and racemes from
    // presenting the same silhouette to the viewer.
    const spin=a+(hash(x*3.1+z*.7,7.7)-.5)*.5
    plant.roots(a)
    if(cane)plant.dendrobium(spin)
    else plant.moth(spin,crest)
    for(const k of Object.keys(groupStats))groupStats[k]+=plant.stats[k]
    plants.push({x,z,y,h,cane,a,states:{...plant.stats},salt:plant.salt,
      moisture:plant.site.moisture,light:plant.site.light,az:plant.site.az})
  }
  clump(3.759,1.187,-3.566,.144,1,false,.147)
  fallen(b,3.984,1.18,-3.368,-.51,.039)
  clump(9.581,1.013,-4.747,-1.66,1.089,true,.942)
  fallen(b,9.312,1.01,-4.926,1.199,.033)
  finish('Orchids on the court planters')

  clump(13.479,1.918,4.117,3.18,1,false,.23,{host:[14.19,4.153,.00744]})
  clump(13.665,1.602,7.76,3.04,.978,false,.812,{host:[13.89,7.62,.00277]})
  finish('Poolside epiphytic moth orchids')

  // The stair boxes are 319 mm high and sit on individual treads.
  const top=z=>Math.ceil(upper.n*(z-upper.start)/(upper.end-upper.start))*upper.rise/upper.n+.319
  clump(1.813,top(11.48)-.003,11.529,-.131,.941,false,.839,{crest:.105})
  fallen(b,1.914,top(11.48),11.374,.987,.029)
  clump(8.789,top(13.30)-.003,13.361,3.235,.949,true,.384)
  clump(12.279,4.057,16.481,3.32,1.062,true,.911)
  fallen(b,12.116,4.06,16.592,1.373,.034)
  finish('Dendrobium and moth orchids along the stair')
  return b.meshes
}
