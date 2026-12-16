// Exposed coastal shrubs. The same tapered twigs sampled in the foreground
// cast wind-deformed shadows on the rock all the way down to the last rank.
import {Bed,clamp,leaf,plantKey,randSource,stalk} from '../Scene/floraMesh.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {arch} from '../Scene/floraPlants.js'
import {bank} from '../Scene/layout.js'
import {bench,bluff,shoulder,habitat,speciesFor} from './CanopyCliff.js'
import {RidgeTree} from './Ridge.js'
import {coast} from './Coast.js'

const {sin,cos,floor,tanh}=Math
class CliffBed extends Bed{
  point(x,y,z,u,v,k,seed,age,ao,bend=0,flutter=0,layer){
    const edge=-.192-bank*bluff(z)
    if(x>edge-.45)x=edge-.45*(1-tanh((x-edge+.45)/.45))
    const limit=clamp((edge-x+.026)/(.001+1.64*bend+1.52*flutter))
    super.point(x,y,z,u,v,k,seed,age,ao,bend*limit,flutter*limit,layer)
  }
}

class Windbreak extends RidgeTree{
  grow(kind,row){
    const {p,h,b}=this
    this.count=0
    this.kind=kind
    this.hue=[.323,.416,.297][kind]+this.r(-.118,.172)
    this.bladeScale=this.r(.716,1.039)*(1+.046*row)
    const a=this.offset,R=h*this.r(.182,.317),radius=h*this.r(.014,.025)
    const lean=this.r(.043,.173),twist=this.r(-.125,.059),flux=h*this.r(.023,.041)
    const trunk=t=>[p[0]+h*t*(lean*t+.068*cos(a+4.1*t)),
      p[1]+h*.946*t,p[2]+t*h*(twist+.049*sin(a+5*t)),flux*t*t]
    const n=floor(this.r(6.38,9.22))
    stalk(b,trunk,leaf.bark,this.tint,.712,t=>radius*(1.22-1.09*t),7,n+3,.254)
    for(let j=0;j<n;j++){
      const u=j/(n-1),dir=a+j*2.39996+this.r(-.431,.424)
      const start=trunk((j+4)/(n+3))
      const reach=R*this.r(.764,1.326)*(1-.849*u**2.21)
      const height=h*this.r(.069,.231)*(1-.63*u)
      // Long limbs leave the trunk level and sag under their own weight
      // towards the cliff face instead of reaching out as straight rods.
      const limb=arch(start,dir,reach,height,this.r(-.186,.02)*R,
        reach*.052,this.r(-.243,.309)*reach)
      const branches=4+(j%3===2?1:0)
      stalk(b,limb,leaf.bark,this.tint,.661,t=>radius*(.509-.462*t)*(1-.417*u),5,branches+2,.228+.179*u)
      for(let k=0;k<branches;k++){
        const v=(k+3)/(branches+2)
        const yaw=dir+(v===1?0:k%2?1:-1)*this.r(.688,1.585)
        const len=this.r(.139,.319)+reach*this.r(.138,.357)
        const tilt=this.r(-.79,.897)+.147*u+.154*(v-.5)
        const branch=arch(limb(v),yaw,len*cos(tilt),len*sin(tilt),
          -.074*len,.058*len,len*this.r(-.19,.14))
        const exposure=.153+.258*u+.104*v
        const spires=4+(j+k)%2
        stalk(b,branch,leaf.stem,this.hue,.727,t=>.0082-.0059*t,4,spires+1,exposure)
        for(let i=0;i<spires;i++){
          const w=(i+2)/(spires+1)
          const turn=yaw+(w===1?0:i%2?1:-1)*this.r(.684,1.585)
          this.spire(branch(w),turn,.472*tilt+.16*u+this.r(-.792,.758)-.075,
            exposure+.125*w+this.r(-.057,.107))
        }
      }
    }
    return this.count
  }
}

export function bluffGarden(scene,U){
  const b=new CliffBed(scene,wildMaterial(U),U.lamps?.value??[])
  coast(scene,b.material)
  for(let row=0;row<7;row++){
    let leaves=0,trees=0
    for(let i=0;i<25;i++){
      const rng=randSource(plantKey(i,row,38)),d=1.57+1.43*row+1.1*rng()
      const z=-18.17+1.48*i+1.28*rng(),[x,y]=shoulder(d,z)
      // The escarpment mesh is shoulder()+bench() (CanopyCliff.cliff), not the
      // un-sculpted shoulder. Keep the plant key at the shoulder height so the
      // existing individuals keep their branch/leaf seed, then move the whole
      // shrub onto the rendered bench before it grows.
      const lift=bench(d,z)
      const q=clamp(d/6)
      const h=(1.91+1.6*rng())*(.58+.42*q*q*(3-2*q))
      const roll=floor(3*rng())
      // The seaward rank grows under the overhanging broad windward
      // paddles. Keep the roots, branch pattern and leaf sizes while
      // lowering the crowns: the two tallest exposed shrubs under the
      // paddles keep their verified shelter, and the rest of the rank
      // tapers with height so no spray crosses the big blades.
      const exposed=row===0?1-.11*clamp((h-1.55)/.55):1
      const shelter=row===0&&i===8?.80:row===0&&i===9?.65:exposed
      const shrub=new Windbreak(b,x,y-.221,z,(h+.206)*shelter)
      shrub.p[1]+=lift
      // Leaf form follows the same salt/wind/moisture habitat that picks the
      // species on the shore rank (Canopy.js): glossy species keep the broad
      // blade's ink, lance species keep the narrow pendant sprays. `roll` is
      // still drawn once so positions and heights stay bit-identical.
      const sp=speciesFor(habitat(d,z))
      const kind=sp.leaf==='glossy'?1:(roll===1?0:roll)
      leaves+=shrub.grow(kind,row)
      trees++
      if(i%5===4){
        const mesh=b.finish('Windbreak · '+(row+1)+' / '+(1+floor(i/5)))
        mesh.userData.treeCount=trees
        mesh.userData.leafCount=leaves
        leaves=trees=0
      }
    }
  }
  return b.meshes
}
