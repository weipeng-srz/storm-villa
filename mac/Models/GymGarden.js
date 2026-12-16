import {Vector3} from 'three'
import {Bed,leaf,randSource,stalk} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {Flowering} from '../Scene/floraBlooms.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {finish} from '../Scene/interiorModel.js'
import t,{outwardTurn,pi,tau} from './GymFinishes.js'

const light=[
  // x, y, z, old local intensity, explicit source radius. The two floor
  // uplights sit one short hood-height above their fixtures; the raised
  // ones keep a radius whose stop clears the nearest lit surface.
  [13.49,.31,19.711,.456,.12],[13.557,.521,21.289,.533,.23],
  [13.617,.417,23.139,.644,.16],[13.527,.493,24.797,.499,.21],
  [14.618,.28,21.721,.489,.16],[14.659,.25,24.432,.372,.15]
]
const spot=(m,x,y,z)=>{
  m.turn(x,y-.04,z,[[0,0],[.058,0],[.058,.017],[.043,.022],[.026,.024],[.019,.051]],t.powder,16)
  m.turn(x,y,z,[[.035,-.012],[.033,.007],[.03,.009],[0,.009]],t.diode,19)
}
// The west windows look into a narrow planted light well between the
// original lounge and the new room. It has no roof and catches rain.
export function courtyard(m,lights){
  m.box(14.021,-.55,22.384,3.035,1.006,7.226,t.slate)
  m.box(14.045,-.023,22.417,2.952,.045,7.177,t.trim)
  m.box(12.697,.925,22.38,.107,4.213,7.135,t.slate)
  // A bronze reveal, staggered fins and a stone-backed shadow gap at the
  // top, beyond which sky is still visible from the running deck.
  m.box(12.81,2.911,22.373,.157,.087,7.106,t.powder,.014)
  for(let j=0;j<47;j++){
    const z=18.954+j*.1482
    const h=2.822+.026*Math.sin(3.72*j)
    m.box(12.824,h*.5,z,.157,h,.051,j%4===0?t.trim:t.ash,.007,.314)
    if(j%9===2)m.box(12.884,1.202,z+.065,.015,2.228,.014,t.bronze,.003,.158)
  }
  for(let j=0;j<2;j++)m.box(12.899,2.847,20.55+j*3.557,.014,.021,3.386,t.diode,.004)
  // Linear wall wash strips: omni radius .12 (stop .174 clears the .158 lit).
  for(const z of [19.677,21.793,23.966])lights.push([13.02,2.73,z,.481*1.58,0,.12])
  m.box(13.674,.086,22.369,1.794,.16,6.733,t.slate,.026)
  m.box(13.679,.14,22.38,1.653,.111,6.64,t.smoked,.022)
  m.box(15.146,.052,22.371,.627,.093,7.06,t.slate,.014)
  const seed=randSource(13905)
  for(let k=0;k<96;k++){
    const x=14.584+seed()*.26,z=18.942+k*.0722
    m.ball(x,.052,z,.029+seed()*.054,.021+seed()*.056,.044+seed()*.036,
      k%4===0?t.stone:t.slate,seed()*tau,9)
  }
  for(const [x,y,z,w,radius] of light){
    // The diffuse source sits a short distance above a real uplight,
    // outside its opaque hood so the shadow ray can see it.
    spot(m,x,x>14.5?.067:.204,z)
    lights.push([x,y,z,w*1.58,0,radius])
  }
  // Low louvres on the room side hide the gravel pan's cut edge.
  for(let j=0;j<7;j++)m.box(15.492,.013+.025*j,22.389,.029,.018,7.137,t.powder,.004)
}

class LightWell extends Bed{
  point(x,y,z,u,v,kind,seed,age,ao,bend=0,flutter=0,layer=0){
    // Slender stems in the open well grow toward the sky. Ease each leaf
    // back before it can penetrate the two buildings, even at full wind.
    const ease=(q,lo,hi,range)=>{
      if(q<lo+range)return lo+range*(1-Math.tanh((lo+range-q)/range))
      if(q>hi-range)return hi-range*(1-Math.tanh((q-hi+range)/range))
      return q
    }
    x=ease(x,12.97,15.287,.364)
    z=ease(z,18.917,25.923,.517)
    const clearance=Math.min(15.44-x,x-12.92,z-18.825)
    const scale=Math.min(1,.594*clearance/Math.max(.0001,bend+flutter))
    super.point(x,y,z,u,v,kind,seed,age,ao,bend*scale,flutter*scale,layer)
  }
}
function tallCane(p,h,bias){
  // Segmented culm with two branches per node; leaf and stems share
  // the displacement of their parent rather than shearing apart.
  const rng=p.rng
  const axis=arch(p.p,bias,p.r(.04,.217),h,0,h*.041)
  const form=p.seed()
  stalk(p.b,axis,leaf.stem,form,.53,t=>.019-.013*t,9,13,.74)
  for(let i=2;i<13;i++){
    const f=i/13
    stalk(p.b,t=>axis(f-.003+t*.007),leaf.bark,form,.54,t=>.0199-f*.013+.002*Math.sin(pi*t),9,3,.86)
    if(i<4||rng()<.184)continue
    const root=axis(f)
    for(const sign of [-1,1]){
      const a=bias+i*2.399+sign*.719
      const reach=p.r(.117,.315)
      const twig=arch(root,a,reach,p.r(.087,.234),.036,.012)
      stalk(p.b,twig,leaf.stem,form,.51,t=>.0039-.0025*t,5,5,.66)
      for(let j=0;j<4;j++){
        const age=p.r(.021,.846),dir=a+(j%2?-1:1)*p.r(.37,.84)
        p.blade(twig(.421+.17*j),dir,p.r(.114,.247),p.r(-.081,.098),p.r(.011,.057),p.r(.029,.044),leaf.lance,age,1)
      }
    }
  }
}

export function plantAtrium(scene,U){
  const points=light.map(([x,y,z])=>new Vector3(x,y+4.44,z))
  const garden=new LightWell(scene,wildMaterial(U),points)
  const specimen=(x,z,h)=>new Plant(garden,x,4.622,z,h)
  for(const [x,z,h,a] of [
    [13.47,19.41,2.957,.863],[13.326,19.861,2.526,1.438],
    [13.292,21.161,2.748,2.117],[13.643,21.482,3.385,.71],
    [13.338,22.916,2.684,-1.701],[13.39,23.222,3.264,.57],
    [13.582,23.603,2.941,2.19],[13.513,25.026,2.352,.321]
  ])tallCane(specimen(x,z,h),h,a)
  const rand=randSource(711284)
  const mix=[leaf.banana,leaf.glossy,leaf.lance,leaf.split,leaf.fern,leaf.banana]
  for(let k=0;k<13;k++){
    const x=13.696+rand()*.324,z=19.214+.493*k+rand()*.151
    const h=.739+rand()*.886
    specimen(x,z,h).tuft(mix[k%mix.length],8+Math.floor(3*rand()),.614,1)
  }
  for(let k=0;k<29;k++){
    const x=14.168+.25*rand(),z=19.107+.219*k+.157*rand()
    specimen(x,z,.339+.469*rand()).tuft(k%3?leaf.fern:leaf.grass,9+Math.floor(7*rand()),.743,1)
  }
  for(const [x,z,h,a] of [[13.741,20.21,1.529,-.65],[13.934,22.425,1.276,.52],[14.125,24.537,.863,1.12]]){
    new Flowering(garden,x,4.639,z,h).heliconia(a)
  }
  garden.finish('Gym · courtyard canes and heliconias')
}
export function cornerPlant(m){
  m.group(16.052,0,25.418,.21,()=>{
    m.turn(0,0,0,[[0,.005],[.174,.005],[.199,.024],[.23,.44],[.229,.464],[.216,.467],[.211,.395],[0,.395]],t.stone,36)
    outwardTurn(m,0,.444,0,[[0,0],[.211,0],[.211,-.007]],t.smoked,24)
    // Bark chips lie irregularly within the lip, with a narrow bare
    // patch where the canes rise from the soil.
    for(let k=0;k<54;k++){
      const a=tau*m.random(),d=.057+m.random()*.132
      m.ball(Math.cos(a)*d,.442,Math.sin(a)*d,.012+.012*m.random(),.008,.011,k%4?t.trim:t.smoked,a,7)
    }
    const vein=finish('leaf','91a562',1,.166)
    const petiole=finish('leaf','567c4b',1,.272)
    for(let k=0;k<16;k++){
      const age=1-k/17,a=k*2.39996+.43*m.random()
      const c=Math.cos(a),s=Math.sin(a),reach=.032+.154*age
      const rise=.174+.034*k+.123*m.random(),length=.28+.253*m.random()
      const x=reach*c,z=reach*s,y=.451+rise
      const green=.337+.158*m.random()+.161*(1-age)
      const colour=finish('leaf',[green*(.492+.233*age),green,green*(.488+.112*m.random())],1,.218+.22*age)
      const twist=(m.random()-.5)*.82+.11
      const width=.059+m.random()*.032
      const arm=.083+.066*age
      // More mature lower leaves arch out and fold down. Inner leaves
      // are paler, slender and almost upright, with a rolled edge.
      const blade=(u,v,d=0)=>{
        const edge=(u-.5)*2,q=Math.abs(edge),curve=Math.sin(pi*v)
        const rolled=k>=14?.337:.939
        const rib=.0017*curve*q*Math.sin((v-.09*q)*43)
        const lip=.0045*curve*edge**3*Math.sin(v*21+k*3.14)
        const r=reach+v*arm+curve*(.029+.032*age)-curve*q*q*.021+rib+lip+d
        const a=twist*v+.187*Math.sin(3*v+.67*k)
        const w=width*(.016+curve**.746)*edge*rolled
        const Y=length*v*(.97-.426*age)+curve*(.093+.079*age)
        const h=y+Y+.015*curve*q+w*Math.sin(a)
        const side=w*Math.cos(a)+v*.021*Math.sin(8*k)
        return [c*r-s*side,h,s*r+c*side]
      }
      m.path([[x*.082,.421,z*.082],[x*.62,.455+rise*.46,z*.62],[x,y,z]],.0057,petiole,false,12)
      m.sheet(12,24,blade,colour)
      m.path(Array.from({length:17},(_,j)=>blade(.5,j/17,.0008)),.00136,vein,false,19)
    }
  })
}
