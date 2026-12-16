import {Bed,leaf,stalk,clamp} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {upper,bank} from '../Scene/layout.js'
import {bluff,cliff,shoulder,habitat,speciesFor} from './CanopyCliff.js'
import {corridor,plantLOD,lodLadder,keepLeaf,areaScale,hash01,leafWidth} from './CanopyLOD.js'

const {abs,cos,sin,PI,hypot,min,tanh}=Math
const spiral=2.399963
const stepHeight=z=>Math.ceil((z-upper.start)*upper.n/(upper.end-upper.start))*upper.rise/upper.n
const arc=t=>sin(PI*t)
const train=(x,edge,r)=>x<edge-r?x:edge-r*(1-tanh((x-edge+r)/r))

// Train shoots gradually inwards at the ends of the beds. The flex
// envelope includes the onshore gust as well as the independent tip sway.
class Border extends Bed{
  leaves=0
  lodSprays=0
  lodClusters=0
  lodWeight=0
  finish(name){
    const mesh=super.finish(name)
    mesh.userData.leafCount=this.leaves
    mesh.userData.lod={sprays:this.lodSprays,clusters:this.lodClusters,
      density:this.lodSprays?this.lodWeight/this.lodSprays:1}
    this.leaves=0
    this.lodSprays=0;this.lodClusters=0;this.lodWeight=0
    return mesh
  }
  point(x,y,z,u,v,kind,seed,age,ao,bend,flutter=0,layer){
    let room=2
    if(this.zone==='shore'){
      const edge=-.137-bank*bluff(z)
      x=train(x,edge,.42)
      room=edge-x+.039
    }else if(this.zone==='west'&&this.outer){
      x=train(x,.316,.23)
      room=.339-x
    }else if(this.zone==='east'){
      z=train(z,-2.977,.194)
      room=-2.956-z
    }else if(this.zone==='steps'){
      z=-train(-z,-9.021,.154)
      z=train(z,13.469,.126)
      room=min(z-9.004,13.49-z)
    }
    const clip=clamp(room/(.001+1.6*bend+1.46*flutter))
    super.point(x,y,z,u,v,kind,seed,age,ao,bend*clip,flutter*clip,layer)
  }
}

class Scrub extends Plant {
  // Continuous LOD state from CanopyLOD. Full detail keeps every folded
  // blade; the transition row thins blades continuously; the coarse tier
  // fuses each spray into a geometric leaf cluster with the same root phase
  // and flex envelope. No tier uses camera-facing cards.
  lod={dist:0,px:99,tier:1,density:1}
  leafKind=leaf.glossy
  sprigKind=leaf.lance
  ageBias=0
  wetSag=1

  // Small opposite leaves share one vertex at the joint and one at the
  // free tip. The intermediate rings form a folded, twisted, drooping
  // lamina. There are no transparent cards, including in distant batches.
  sprigLeaf(p,a,len,pitch,seed,age,shade,detail){
    const b=this.b,c=cos(a),s=sin(a),reach=len*cos(pitch),rise=len*sin(pitch)
    const w=len*this.r(.172,.286),bow=len*this.r(.139,.21),turn=this.r(-.127,.156)*len
    const roll=this.r(-.58,.58),fold=this.r(.166,.427),sway=len*this.r(.073,.149)
    const d=this.lod.density
    const n=detail?8:(len>.104?7:5)-(d<.68?1:0)-(d<.45?1:0)
    const first=b.xyz.length/3
    b.leaves++
    b.point(p[0],p[1],p[2],.5,0,this.sprigKind,seed,age,shade,p[3],0,1)
    for(let j=1;j<Math.max(4,n);j++){
      const f=j/Math.max(4,n),u=turn*f*f,r=w*arc(f**(.924+.236*seed))**.692
      const bend=p[3]+sway*f*f
      const x=p[0]+c*reach*f-s*u,z=p[2]+s*reach*f+c*u
      const y=p[1]+rise*f+4*bow*f*(1-f)
      const node=first+3*j-2
      for(let k=-1;k<=1;k++){
        const lip=k*r*(1+.048*k+.058*sin(17*f+35*age+1.7*k))
        const h=y+lip*(roll*f+k*(fold-.63*f))
        b.point(x-lip*s,h,z+lip*c,.5+.5*k,f,this.sprigKind,seed,age,shade+.164*f+.045*abs(k),
          bend,len*.038*f*f,1)
      }
      if(j===1)b.indices.push(node,first,node+1,node+1,first,node+2)
      else for(let k=node-3;k<node-1;k++)b.indices.push(k,k+1,k+3,k+3,k+1,k+4)
    }
    const m=Math.max(4,n),t=first+3*m-2
    b.point(p[0]+c*reach-s*turn,p[1]+rise,p[2]+s*reach+c*turn,
      .5,1,this.sprigKind,seed,age,shade+.23,p[3]+sway,.049*len,1)
    b.indices.push(t-3,t-2,t,t-2,t-1,t)
  }

  // A pair of terminal branchlets forks from each node. Their leaf bases
  // coincide with real rings of the branch and inherit its wind weight.
  // Fine LOD thins the branchlets continuously: the retained blades grow a
  // little so the spray keeps its silhouette area.
  branchlet(p,a,size,age,shade,detail){
    const d=this.lod.density,s=areaScale(d)
    const length=size*this.r(1.84,2.67),lift=size*(1.08-1.96*age+this.r(-.29,.32))
    const twig=arch(p,a,length,lift,size*this.r(.19,.39),.036*length,size*this.r(-.42,.46))
    const hue=this.seed(),base=this.b.zone==='shore'?7:5
    const pairs=Math.max(2,Math.round(base*Math.sqrt(d)))
    stalk(this.b,twig,leaf.stem,hue,age,t=>size*(.029-.022*t),3,pairs,shade*.84)
    const salt=a*3.17+p[0]*1.9+p[2]*.73+this.tint*11.3
    for(let j=1;j<=pairs;j++){
      const f=j/pairs,q=twig(f),spread=1.61-f*f*1.12,skew=this.r(-.243,.24)
      const young=clamp(age+.18-.41*f)
      for(const side of [-1,1]){
        const angle=a+side*spread+skew
        const len=size*this.r(.916,1.47)*(.59+.427*arc(.89*f))*s
        const pitch=this.r(-.317,.29)+.381*f-.396*young
        // Stable rank per leaf so raising the density only adds blades.
        if(!keepLeaf(j*2+(side>0?1:0),salt,d))continue
        this.sprigLeaf(q,angle,len,pitch,clamp(hue+this.r(-.109,.104)),
          young,shade+.117*f,detail)
      }
    }
  }

  // A coarse spray is a geometric leaf cluster: a short woody axis and a
  // handful of large folded blades inside the full spray's envelope. It
  // keeps the spray's root phase, flex and gaps; it is not a camera card.
  cluster(base,yaw,length,rise,width,count,light,detail){
    const {b}=this,seed=this.seed()
    const twig=arch(base,yaw,length*.52,rise*.52,-.036*rise,.05*hypot(length,rise),
      this.r(-.13,.13)*length)
    stalk(b,twig,leaf.stem,seed,.6,t=>.0026+.0016*(1-t),3,4,light*.86)
    const px=this.lod.px||5
    const blend=clamp((px-3.2)/3.4)
    const n=Math.max(4,Math.round((3.3+2.8*blend)*(.74+.26*count/5)))
    for(let j=0;j<n;j++){
      const f=n===1?0:j/(n-1),side=j%2?1:-1
      const a=yaw+side*(.34+.86*f)+this.r(-.2,.2)
      const shape=.68+.32*sin(PI*(.2+.62*f))
      const L=length*(.72+.34*this.rng())*shape
      const H=rise+length*(.1+.44*f)*this.r(.55,1)
      const w=width*this.r(.64,.96)
      const age=clamp(.66-.38*f+this.r(-.07,.07)+this.ageBias*.3)
      this.leaflet(twig(.6+.4*f),a,L*.88,H*.88,w,age,light+.12*f,false)
    }
  }

  // A shoot bears opposite pairs of glossy leaves. The lowest pairs are
  // shaded by those above, and rain rolls their cupped tips downward.
  spray(base,yaw,length,rise,width,count,light,detail){
    const {b}=this
    b.lodSprays++
    b.lodWeight+=this.lod.tier===0?0:this.lod.density
    if(this.lod.tier===0){
      b.lodClusters++
      this.cluster(base,yaw,length,rise,width,count,light,detail)
      return
    }
    const d=this.lod.density,s=areaScale(d)
    const seed=this.seed(),turn=this.r(-.19,.19)*length
    const twig=arch(base,yaw,length,rise,-.077*rise,.044*hypot(length,rise),turn)
    // Dwarf sea grape keeps short internodes even on older tall boughs.
    // Its leaves stop enlarging while the woody axis keeps thickening.
    if(b.zone==='shore')width=.079+.034*tanh((width-.072)/.062)
    const r=width*.096
    stalk(b,twig,leaf.stem,seed,.577,t=>r*(1.13-.86*t),4,count+1,light*.83)
    const cross=this.r(-.43,.43)
    const salt=base[0]*2.7+base[2]*1.3+seed*17.1
    for(let j=0;j<count;j++){
      const f=(j+2)/(count+1),q=twig(f)
      for(const sign of [-1,1]){
        const a=yaw+sign*(1.43-.34*f)+cross+this.r(-.29,.29)
        const age=clamp(.992-.84*f+this.r(-.075,.086)+this.ageBias*.35)
        const size=width*this.r(1.71,2.47)*(.77+.37*arc(f))
        const pitch=this.r(-.23,.24)+.66*f*f-.34*age
        const rank=j*2+(sign>0?1:0)
        if(keepLeaf(rank,salt,d))
          this.leaflet(q,a,size*cos(pitch)*s,size*sin(pitch)*s,width*this.r(.316,.54)*s,
            age,light+.173*f,detail)
        if(keepLeaf(rank+64,salt,d))
          this.branchlet(q,a-sign*.421,width,age,light+.131*f,detail)
      }
    }
  }

  leaflet(p,a,d,h,w,age,shade,detail){
    this.b.leaves++
    const seed=this.seed(),twist=this.r(-.48,.48)
    const length=hypot(d,h),path=arch(p,a,d,h,.171*length,.085*length,this.r(-.17,.17)*d)
    const c=cos(a),s=sin(a)
    this.b.patch(detail?4:2,detail?10:9,(u,t)=>{
      const v=u*2-1,edge=abs(v),ripple=sin(16*t+seed*41+1.3*v)
      const width=w*(.043+arc(t**1.32)**.56)
      const radius=width*v*(1+.066*edge*ripple)
      // A raised midrib, matching Plant.blade's solid broadleaf (floraPlants
      // rib term). Without it the crown leaf has a perfectly flat v=0 crease,
      // so its strongest venation cue is only the shader's normal map. The
      // ridge is narrow (exp(-47*edge)), adds no vertices and shares the
      // existing centre column (u=.5).
      const rib=width*.027*Math.exp(-edge*47)*(1.31-t)
      const fold=width*((.39-.58*t)*edge+.089*ripple*edge*edge+v*twist*t)+rib
      const [x,y,z,bend]=path(t)
      const ao=shade+.217*t+.063*edge+.126*(1-age)
      // The flutter channel also carries rain sag in the shared shader.
      // Broad leaves collect a little more weight toward their free tips.
      const wet=length*(.029+.012*(this.wetSag-1))*t*t*(.51+.49*edge)
      this.b.point(x-radius*s,y+fold,z+radius*c,u,t,this.leafKind,seed,age,ao,
        bend,Math.min(.24,wet),1)
    })
  }

  shrub(detail=true,spread=1){
    const {b,h}=this
    const axis=arch(this.p,this.offset,.091*h,.71*h,.029*h,.023*h)
    stalk(b,axis,leaf.bark,this.tint,.604,t=>h*(.027-.0161*t),6,8,.281)
    for(let i=0;i<8;i++){
      const f=i/7,a=this.offset+i*spiral+this.r(-.21,.21)
      const start=axis((i+1)/8)
      const d=h*spread*this.r(.32,.519)*(1-.65*f**2)
      const rise=h*this.r(.248,.371)*(1-.28*f)
      const base=arch(start,a,d*.49,rise*.348,-.021*h,.014*h,.032*h)
      stalk(b,base,leaf.bark,this.tint,.604,t=>h*(.011-.006*t),4,3,.316)
      this.spray(base(1),a,d*.67,rise*.69,h*this.r(.073,.108),5,.181+.241*f,detail)
      if(i%2===0)this.spray(base(2/3),a+1.13,d*.51,rise*.58,h*.071,4,.124+.228*f,detail)
    }
  }

  // Stolons at the front of the beds carry compact, recurved rosettes.
  rosette(){
    const {h,b}=this
    const coarse=this.lod.tier===0
    for(let i=0;i<16;i++){
      b.leaves++
      const f=i/15,a=this.offset+i*spiral,seed=this.seed()
      const length=h*this.r(.803,1.17)
      const path=arch(this.p,a,length*(.78-.57*f),length*(.119+.81*f),
        length*.26*(1-.79*f),length*.054,length*this.r(-.081,.092))
      const w=length*this.r(.048,.093)
      b.patch(coarse?3:4,coarse?6:8,(u,t)=>{
        const v=2*u-1,width=w*(.031+(1-t*t)**.72)*(.81+.33*arc(t))
        const rib=width*(abs(v)*(.517-.68*t)+v*.17*sin(6*t+seed*11))
        const [x,y,z,bend]=path(t)
        b.point(x-width*v*sin(a),y+rib,z+width*v*cos(a),u,t,this.sprigKind,seed,.886-f*.81,
          .24+.464*t+.133*f,bend,.023*length*t*t,1)
      })
    }
  }

  // Reinforced midrib and two curled margins of a Strelitzia. Near the
  // pool the blade has separate upper and lower skins and a sealed rim.
  // Large blades hold rain and sag toward their tips (the flutter channel
  // is the shared shader's water-load channel); distant blades use fewer
  // rings, never a facing card.
  paddle(p,a,reach,rise,bow,width,age,close){
    this.b.leaves++
    const {b}=this,seed=this.seed(),L=hypot(reach,rise)
    const path=arch(p,a,reach,rise,bow,(close?.046:.07)*L,this.r(-.077,.077)*reach)
    const twist=this.r(-.628,.628),c=cos(a),s=sin(a)
    const coarse=this.lod.tier===0
    const ribs=coarse?(close?16:7):(close?32:12)
    const rows=coarse?(close?7:4):(close?12:6)
    const wetSag=L*(.03+.014*(close?1:.55))*this.wetSag
    stalk(b,path,leaf.stem,seed,age,t=>width*(.053-.046*t),close?7:4,ribs,.61)
    b.lamina(rows,ribs,close?.00127:0,(u,t,depth,layer)=>{
      const v=u*2-1,r=abs(v)
      const swell=sin(26*t+31*seed+v*1.7)+.44*sin(52*t+v*.91)
      const wave=arc(t**1.147)**.579
      const w=width*(.031+wave)*(1-.33*clamp(1-age*6))
      const curl=.49-.66*t+.16*(1-age)
      const lateral=w*v*(1+r**3*.052*swell)
      const lift=w*(curl*r+.119*swell*r**3+twist*v*t+.042*(1-r)**6)+depth
      const slope=rise+4*bow*(1-2*t),axis=hypot(slope,reach)
      const along=w*r*(.137*arc(t)+.062*swell)-lift*slope/axis
      const [x,y,z,bend]=path(t)
      b.point(x+c*along-s*lateral,y+lift*reach/axis,z+s*along+c*lateral,
        u,t,leaf.banana,seed,age,.384+.341*t+.098*r+.136*(1-age),
        bend,Math.min(.24,wetSag*r*t*t),layer||1)
    })
  }

  ginger(){
    const {b,h,p}=this
    for(let i=0;i<10;i++){
      const a=this.offset+i*spiral+this.r(-.168,.168),f=i/9
      const H=h*this.r(.84,1.07),age=.89-.82*f
      const stem=arch(p,a,.147*H,(.277+.152*f)*H,-.024*H,.024*H)
      stalk(b,stem,leaf.stem,this.tint,age,t=>H*(.019-.011*t),5,5,.36)
      this.paddle(stem(1),a,H*(.53-.384*f),H*(.052+.535*f),
        H*(.173-.109*f),H*this.r(.096,.147),age,false)
    }
  }

  // The lower stair pot sits outside the walking line. Its sheath rises
  // vertically before the free blades arch out above the lower landing.
  overhang(){
    const {b,p}=this
    const stalks=[
      // yaw, reach, terminal height, rise to the arch, half breadth
      [3.321,3.401,2.48,.269,.163],[3.538,3.079,2.57,.323,.172],
      [3.211,2.96,2.793,.217,.179],[3.514,2.699,2.902,.236,.19],
      [3.951,1.71,2.43,.481,.224],[3.159,1.58,2.94,.296,.244],
      [3.736,1.293,3.327,.197,.251],[3.375,1.019,3.561,.188,.231],
      [4.047,.892,3.192,.31,.229],[4.491,.612,3.266,.291,.168],
      [2.981,.877,3.488,.212,.177],[3.691,.42,3.51,.147,.126]
    ]
    stalks.forEach(([a,d,y,bow,w],i)=>{
      const age=.857-.07*i,reach=.174+.019*i
      const sheath=arch(p,a,reach+.11*sin(2.23*i),1.766+.032*i+.093*sin(2.64*i),
        -.121+.102*cos(2.33*i),.047,this.r(-.128,.118))
      let end=sheath(1),span=d
      stalk(b,sheath,leaf.stem,this.seed(),age,t=>.013+.028*(1-t)**2,8,16,.492)
      if(d>2.6){
        const joint=arch(end,a,d*(.32+.059*sin(2.085*i)),.199-.07*sin(3.91*i),
          .026+.083*cos(2.31*i),.023,.106*sin(i*.88))
        stalk(b,joint,leaf.stem,this.tint,age,t=>.024-.009*t,8,10,.591)
        end=joint(1)
        span=d*(.68-.059*sin(2.085*i))
      }
      this.paddle(end,a,span,y-end[1],bow,w,age,true)
    })
  }

  fringe(){
    const {b,p}=this
    const trunk=arch(p,3.18,.143,1.875,-.162,.027)
    stalk(b,trunk,leaf.bark,this.tint,.651,t=>.045-.023*t,8,11,.38)
    for(let j=0;j<5;j++){
      const a=[3.311,3.367,3.206,3.598,3.388][j]
      // Stagger the fork heights and exposed tips so the sea grape
      // never forms a level hedge over the lower pool stairs.
      const length=[2.513,2.11,1.477,1.875,1.242][j]
      const lift=[-.065,.008,.147,-.106,.038][j]
      const limb=arch(trunk(1),a,length,lift,.058,.039)
      stalk(b,limb,leaf.bark,this.tint,.641,t=>.021-.015*t,6,14,.417)
      for(let k=7;k<=14;k++){
        const base=limb(k/14)
        const phi=a+(k===14?0:k%2?-.287:.557)
        this.spray(base,phi,this.r(.313,.679),this.r(-.128,.077),this.r(.049,.082),5,.338,true)
      }
    }
  }
}

export function canopy(scene,U){
  const material=wildMaterial(U)
  const slope=cliff(scene,scene.getObjectByName('North ridge forest')?.material??material)
  const b=new Border(scene,material,U.lamps?.value??[])
  const plant=(...p)=>new Scrub(b,...p)
  // Projected-size LOD is resolved from the actual walking corridor and the
  // named viewpoints. The ladder runs along each planting row so the switch
  // between single blades and geometric clusters carries hysteresis.
  const view=corridor()

  // Prepare a plant with its habitat species, age bias and LOD tier. The
  // same (x,z) always receives the same species and LOD: both the path and
  // the second-floor window look at the same 3D shrubs.
  function prepare(x,y,z,h,sp,lod,extra={}){
    const p=plant(x,y,z,h)
    if(sp){
      p.leafKind=leaf[sp.leaf]||leaf.glossy
      p.sprigKind=sp.leaf==='glossy'?leaf.glossy:leaf.lance
      p.ageBias=(sp.age-.56)*.9
      p.tint=clamp(p.tint+(hash01(x,z,3.31)-.5)*.28+(sp.name==='sea grape'?-.07:0))
    }
    if(extra.ginger){
      p.wetSag=1.05
    }
    p.lod=lod
    return p
  }
  const lodAt=(ladder,x,y,z,width=leafWidth)=>plantLOD(view,x,y,z,{ladder,width})

  // Below the closest palms each crown resolves into individual sprays.
  // Drop the second rank well below the waterline along the infinity edge.
  // Species, crown width, age and spacing follow the salt/wind/slope/
  // moisture habitat, so the cliff canopy alternates low salt-pruned sea
  // grape with taller sheltered broadleaf instead of a level hedge.
  b.zone='shore'
  const shoreLadder=lodLadder({enter:6.6,exit:4.7,initial:0})
  for(let i=0;i<44;i++){
    const z=-14.26+.691*i+.169*sin(3.19*i),d=1.07+.243*sin(2.71*i)
    const [x,y]=shoulder(d,z)
    const h0=habitat(d,z)
    const sp=speciesFor(h0)
    const base=(1.47+.41*cos(1.657*i))*(z>.1&&z<10?.771:1)
    const h=base*(.9+.22*sp.crown)
    // Shift the crown downslope with spacing: steep or salty benches open
    // the ranks instead of keeping a ruled-row hedge.
    const off=(hash01(i,5.71)-.5)*.34*(sp.spacing-.6)
    const lod=lodAt(shoreLadder,x,y+h*.42,z,leafWidth)
    prepare(x,y-.095+off*.16,z+off,h,sp,lod).shrub(false,.78+.22*sp.crown)
    if(h0.moisture>.58&&keepLeaf(i,11.3,.55+sp.age*.35)){
      // A sheltered hollow carries the arching Strelitzia between the
      // low salt-pruned crowns.
      const gl=lodAt(shoreLadder,x,y,z,leafWidth)
      prepare(x+.09,y-.07,z+.11,h*.93,null,gl,{ginger:true}).ginger()
    }
    const [u,v]=shoulder(d+1.137,z+.42)
    const h1=habitat(d+1.137,z+.42)
    const sp1=speciesFor(h1)
    // A low salt-pruned shrub leaves room for the adjacent arching paddle.
    const h2=h*(i===11?.82:1.12+.22*sp1.crown)
    // Spacing controls gaps in the rank below the lip.
    if(keepLeaf(i,8.13,clamp(1.3-.52*(sp1.spacing-.55)/1.25,.5,1))){
      const z2=z+.42+(hash01(i,9.7)-.5)*.42*(sp1.spacing-.6)
      const lod2=lodAt(shoreLadder,u,v+h2*.42,z2,leafWidth)
      prepare(u,v-.116,z2,h2,sp1,lod2).shrub(false)
    }
    if(i%6===5)b.finish('Sea cliff · low sprays '+Math.floor(i/6+1))
  }
  b.finish('Salt-tolerant shrubs at the infinity edge')

  // Warm lights pick out alternating sprays above the west retaining wall.
  // Leave a break in front of each bollard and a low opening by the terrace.
  const courtLadder=lodLadder({enter:6.6,exit:4.7,initial:1})
  b.zone='west'
  for(const [z,h] of [[-10.71,.83],[-10.27,.66],[-9.09,.91],[-8.39,1.24],
    [-7.62,1.06],[-6.89,.77],[-5.641,.94],[-5.257,.541]]){
    const lod=lodAt(courtLadder,-.147,1.28+h*.4,z)
    prepare(-.147,1.283,z,h,null,lod).shrub(true,.72)
  }
  for(const [x,z,h] of [[.48,-3.18,.82],[.799,-4.07,1.046],[1.23,-3.34,.74],
    [1.65,-3.715,.931],[2.258,-3.05,.481],[2.421,-4.141,.68],[3.14,-3.42,.61],
    [3.634,-4.184,.497],[3.54,-3.052,.427]]){
    const lod=lodAt(courtLadder,x,1.16+h*.4,z)
    prepare(x,1.159,z,h,null,lod).shrub()
  }
  for(const [x,z,h] of [[.315,-4.116,1.169],[1.17,-3.127,1.062],[2.038,-3.63,.856],
    [3.316,-3.981,.716]]){
    const lod=lodAt(courtLadder,x,1.16+h*.4,z)
    prepare(x,1.158,z,h,null,lod,{ginger:true}).ginger()
  }
  for(let i=0;i<12;i++){
    const x=.162+i*.31,z=-2.951+.092*sin(i*2.48)
    const lod=lodAt(courtLadder,x,1.18,z)
    prepare(x,1.178,z,.283+.109*cos(i*2.87),null,lod).rosette()
  }
  b.finish('Court west · sea grape and ginger')

  b.zone='east'
  for(let i=0;i<16;i++){
    const h=.77+.26*sin(2.57*i)+.24*sin(.786*i)
    const x=7.572+i*.456,z=-3.768+.357*cos(3*i)
    const lod=lodAt(courtLadder,x,1.0+h*.4,z)
    prepare(x,1.008,z,h,null,lod).shrub()
    const lodR=lodAt(courtLadder,7.331+i*.49,1.0, -3.27+.091*cos(i*1.56))
    prepare(7.331+i*.49,1.008,-3.27+.091*cos(i*1.56),
      .421+.127*sin(i*2.324),null,lodR).rosette()
    if(i===7)b.finish('Court east · fine leaves by the first landing')
  }
  for(const [x,h] of [[7.63,.957],[8.739,1.25],[9.661,1.019],[10.98,1.172],
    [12.881,1.321],[14.019,1.214]]){
    const lod=lodAt(courtLadder,x,1.0+h*.4,-4.06)
    prepare(x,.99,-4.061,h,null,lod,{ginger:true}).ginger()
  }
  b.finish('Court east · low thickets by the stair lamps')

  b.zone='steps'
  for(let i=0;i<13;i++){
    const z=9.249+i*.314,top=stepHeight(z)+.153
    const lod=lodAt(courtLadder,.512,top,z)
    prepare(.512,top,z,.436+.171*cos(i*2.39),null,lod).rosette()
    const lodS=lodAt(courtLadder,10.149,top,z)
    prepare(10.149,top,z,.69+.18*sin(i*1.703),null,lodS).shrub()
    if(i%2===0){
      const lodR=lodAt(courtLadder,10.34,top,z)
      prepare(10.34,top,z,.621+.131*cos(i),null,lodR).rosette()
    }
  }
  b.finish('Terrace steps · windward sprays')
  for(const z of [9.45,10.48,11.48,12.47,13.30]){
    const y=stepHeight(z)+.304
    const lodA=lodAt(courtLadder,1.551,y+1,z)
    prepare(1.551,y,z,.481,null,lodA).shrub(true,.741)
    const lodB=lodAt(courtLadder,9.037,y+1,z)
    prepare(9.037,y,z,.565,null,lodB).shrub(true,.764)
  }
  b.finish('Terrace steps · island shrubs and rosettes')
  b.zone='overhang'
  plant(8.84,stepHeight(9.45)+.308,9.407,2.011).fringe()
  plant(9.018,stepHeight(9.45)+.312,9.442,2.92).overhang()
  b.finish('Pool overlook · white bird of paradise')
  return [slope,...b.meshes]
}
