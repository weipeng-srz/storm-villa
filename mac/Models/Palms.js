import {Vector3,BufferAttribute} from 'three'
import {Bed,leaf,clamp,TAU,plantKey,randSource,stalk} from '../Scene/floraMesh.js'

const {PI,cos,sin,abs,floor,atan2}=Math
const spiral=2.399963
const mix=(a,b,t)=>a+(b-a)*t
const xyz=(a,i)=>new Vector3().fromBufferAttribute(a.position,i)
const seedFor=p=>randSource(plantKey(p.x,p.y,p.z,73814))

// The shared wind field rides on the root phase in flex.x. A palm reads a
// gust from the ground up: the crown stem starts with the trunk's inherited
// phase, the rachis lags the stem, and each pinna's free tip lags its joint.
// Adding a phase delay (seconds) to the root phase is what makes the peak
// travel through trunk -> petiole -> tip and lets the tip rebound after the
// trunk has already eased back, instead of the whole crown moving as one
// rigid fan. 188 phase units = 1/1.13 s of wave travel in the shader.
const lagOf=seconds=>seconds*1.13/188*65535
class PalmBed extends Bed{
  lag=0
  root(...args){
    super.root(...args)
    this.lag=0
  }
  point(x,y,z,u,v,kind,seed,age,ao,bend=0,flutter=0,layer=0){
    super.point(x,y,z,u,v,kind,seed,age,ao,bend,flutter,layer)
    if(this.lag){
      const i=this.flex.length-4
      this.flex[i]=Math.max(0,Math.min(65535,Math.round(this.flex[i]+lagOf(this.lag))))
    }
  }
}

// The last ring is the actual end of the bent stem, after the nursery's
// clearance constraints. Exclude the duplicated vertex along its UV seam.
function ring(a,end){
  let first=end-1
  while(first>0&&a.uv.getX(first)>0)first--
  const p=new Vector3()
  for(let j=first;j<end-1;j++)p.add(xyz(a,j))
  p.divideScalar(end-1-first)
  return {p,r:p.distanceTo(xyz(a,first)),first,bend:a.flex.getY(first)*1.25}
}

// A single pinna starts inside the rachis. The changing width, twist and
// midrib all follow the same arc as the two margins of the blade.
function leaflet(b,joint,forward,across,normal,len,width,age,hue,ao,rng,steps){
  const droop=.19+.27*age+.38*rng()
  const twist=(rng()-.5)*1.64
  const bow=.025+.13*rng()
  const curl=(rng()-.5)*.25
  const spread=.073+.018*rng()
  // Heavy old pinnae hold water and lag the rachis more; young ones whip
  // earlier. The lag starts at the joint value so the base never detaches.
  const tipLag=.07+.11*clamp(age)+.05*clamp(len/1.8)
  const jointLag=joint.lag||0
  const p=new Vector3()
  const columns=steps>4?2:1
  function point(u,t){
    const side=2*u-1
    const w=width*.5*(1-t)**.51*(1+.51*t)*(.39+.61*clamp(t*6))
    const angle=twist*t,edge=side*w
    const hook=.001*(1-t)+(.12+bow)*abs(edge)
    p.copy(joint.p)
      .addScaledVector(forward,len*t*(1-.21*droop*t*t))
      .addScaledVector(across,len*curl*t*t+edge*cos(angle))
      .addScaledVector(normal,len*bow*sin(PI*t)+edge*sin(angle)-hook)
    p.y-=len*droop*t*t
    b.lag=jointLag+tipLag*t*t
    b.point(p.x,p.y,p.z,u,t,leaf.pinna,hue,age,ao+.15*t,
      joint.bend+len*spread*t*t,len*(.055+.016*age+.008*side)*t*t,4)
  }
  // End both margins at a single point. A tiny rectangular last row can
  // flatten to zero area at the precision of a distant world position.
  b.patch(columns,steps-1,(u,v)=>point(u,1-(1-v*(steps-1)/steps)**1.14))
  const apex=b.xyz.length/3
  point(.5,1)
  for(let j=apex-columns-1;j<apex-1;j++)b.indices.push(j,j+1,apex)
}

// Integrating a rotating tangent keeps the length independent of the
// pitch. Older fronds first lift away from the sheath, then hang below it.
function frond(b,base,yaw,len,age,hue,rng,detail,exposed,lean){
  const ray=new Vector3(cos(yaw),0,sin(yaw))
  const lateral=new Vector3(-ray.z,0,ray.x)
  const young=clamp((.71-age)*2.9)*exposed
  const skirt=clamp((age-.61)*3.25)*lean
  const upright=clamp((.55-age)*3.1)*lean
  const arch=clamp((age-.43)*6)*clamp((.815-age)*8)*lean
  const downwind=cos(yaw+.44)
  len*=1+.21*lean*clamp((age-.74)*7)*clamp(-downwind)
  const start=1.54-1.27*age+.24*(rng()-.5)+.17*young-.09*skirt+.18*arch
  const tip=-1.68+2.96*(1-age)**1.73+.39*(rng()-.5)+.59*young*age-.24*skirt+.19*arch
  const arc=start-tip
  const sweep=.25*(rng()-.5)-.105*sin(yaw+.44)
  const roll=(rng()-.5)*1.13
  const wetLoad=len*(.082+.04*rng())
  const span=len*(.134+.079*rng())*(.58+.42*clamp(age*3.1))*(1+.15*lean+.52*upright)
  const pairs=floor([13,25,55,86][detail]*(.85+.31*rng()))
  const rings=[10,16,25,36][detail]
  const reach=1-lean*(.12+.15*clamp(downwind)+.13*clamp(-downwind))-.23*upright
  // One gust phase runs up the rachis: the mature outer fronds are heavier
  // and arrive later than young spears, so their peaks are staggered.
  const rachisLag=(.09+.11*clamp(age)+.07*lean)*(.86+.28*clamp(age*1.3))
  const baseLag=base.lag||0
  const axis=t=>{
    b.lag=baseLag+rachisLag*t*(.72+.28*t)
    const tilt=.5*arc*t
    const chord=len*t*(abs(tilt)<.0001?1:sin(tilt)/tilt)
    const d=chord*cos(start-tilt)*reach,dy=chord*sin(start-tilt)
    const turn=len*sweep*t*t
    const drift=(.098+.218*downwind-.77*(1-t))*upright*len*t*t
    return [base.p.x+ray.x*d+lateral.x*turn+.902*drift,base.p.y+dy,
      base.p.z+ray.z*d+lateral.z*turn-.431*drift,base.bend+wetLoad*t*t]
  }
  stalk(b,axis,leaf.stem,hue,age,t=>.0014+len*(.011*(1-t)**.8+.012*(1-t)**11),
    detail>1?6:4,rings,.51)
  const blades=[3,4,5,7][detail]
  const bare=.086+.058*rng()+.095*lean*(.51+.49*age)
  // Pinna width must not grow when the LOD thins the pairs. Keep the width of
  // the coarsest detail-2 frond (floor(55*.85)=46 pairs) at every detail, so a
  // far crown has fewer, slimmer pinnae rather than broad paddles.
  const spacing=len*(1-bare)/Math.max(pairs,46)
  for(let j=0;j<pairs;j++){
    for(const sign of [-1,1]){
      if(rng()<.021*age+.23*clamp((age-.62)*3.4))continue
      // Use the piecewise linear centre of the rendered tube, including
      // its interpolated sway. An analytic sample can miss a narrow tip.
      const t=(j+.5+.133*sign+.71*(rng()-.5))/pairs
      const row=mix(bare,1,t)*rings,k=floor(row),f=row-k
      const a=axis(k/rings),c=axis((k+1)/rings)
      const tangent=new Vector3(c[0]-a[0],c[1]-a[1],c[2]-a[2]).normalize()
      const lift=lateral.clone().cross(tangent).normalize()
      const p=new Vector3().fromArray(a).lerp(new Vector3().fromArray(c),f)
      const joint={p,bend:mix(a[3],c[3],f),lag:baseLag+rachisLag*t*(.72+.28*t)}
      const ripple=sin(t*37+roll*16+sign*1.27)
      const turn=roll*sin(PI*t)+.29*(rng()-.5)+.146*ripple
      const radial=lateral.clone().multiplyScalar(cos(turn)).addScaledVector(lift,sin(turn))
      const angle=sign*(1.23-.73*t*t+.18*(rng()-.5)+.082*ripple-.24*young)
      const dir=tangent.clone().multiplyScalar(cos(angle)).addScaledVector(radial,sin(angle))
      const edge=radial.multiplyScalar(cos(angle)).addScaledVector(tangent,-sin(angle))
      const normal=edge.clone().cross(dir).normalize()
      const size=span*(.091+.94*sin(PI*t**.78)**.57)*(.76+.42*rng()+.063*ripple)
      const width=spacing*(.73+.39*rng())*(1-.54*t*t)*(1+.26*exposed+.29*lean+.47*upright)
      leaflet(b,joint,dir,edge,normal,size,width,clamp(age+.092*(rng()-.5)),
        clamp(hue+.17*(rng()-.5)),(.51+.24*t+.11*(1-age))*(1-.27*lean),rng,blades)
    }
  }
  b.lag=0
}

// Root XZ, change in mature crown position, bow, leaf length and lean.
// A sea palm arcs inland below its crown. The two sheltered palms behind
// the cliff turn towards the gap at the end of the inhabited wing.
const coast=[
  [-4.42,-8.19,.55,-1.43,-.62,1.04,.77,1],
  [-5.46,-3.6,.54,.09,-.23,.56,.575,.95],
  [-9.6,.63,3.08,1.98,-.86,.97,.64,.83],
  [-3.99,-14.82,2.32,-2,-1.73,.09,.90,.54],
  [-3.58,-18.62,1.66,-1.27,-4.47,.28,1.04,.68]
]

function trainPalm(a,first,top){
  let next=first+1
  while(a.uv.getY(next)===0)next++
  const root=ring(a,next).p
  const habit=coast.find(([x,z])=>Math.hypot(x-root.x,z-root.z)<.04)
  if(!habit)return [1,0]
  const [,,dx,dy,dz,bow,scale,lean]=habit
  // Leave the flared foot in place. Deform the trunk, sheaths, fruits and
  // old epiphytes together. Apply the inverse transpose to their normals.
  const phase=a.flex.array[4*first],start=root.y+.11,h=top.y-start
  const sheltered=root.z< -12
  const n=new Vector3()
  for(let i=first;i<a.position.count&&a.flex.array[4*i]===phase;i++){
    const p=xyz(a,i)
    if(p.y<=start)continue
    const t=(p.y-start)/h
    const q=sheltered?1-(1-t)**3:t*t*(3-2*t)
    const dq=sheltered?3*(1-t)**2/h:6*t*(1-t)/h
    const slope=dx*dq+4*bow*t*(2-3*t)/h
    p.x+=dx*q+4*bow*t*t*(1-t)
    p.y+=dy*t
    p.z+=dz*q
    a.position.setXYZ(i,p.x,p.y,p.z)
    n.fromBufferAttribute(a.normal,i)
    n.y=(n.y-n.x*slope-n.z*dz*dq)/(1+dy/h)
    n.normalize()
    a.normal.setXYZ(i,n.x,n.y,n.z)
  }
  return [scale,lean]
}

function crown(b,a,first,end){
  // Seed and select detail from the original tip to preserve the number of
  // pinnae. Generate the new rachis from the displaced neck and its flex.
  const source=ring(a,end).p
  const [scale,lean]=trainPalm(a,first,source)
  const tip=ring(a,end),neck=ring(a,tip.first)
  const {p,r,bend}=tip
  const rng=seedFor(source),offset=TAU*rng()
  const hue=a.skin.getY(tip.first)
  const {x,y,z}=source
  const court=x>10&&x<16&&z>0
  const seaward=x<0&&z<0&&z> -12
  const ridge=x<0&&z< -12
  const exposed=seaward?(y>3?1:.61):x< -6?.39:0
  const detail=seaward?3:x>30?0:z< -21||x>23?1:2
  // Smaller palms in the sheltered strip behind the house. On the bluff
  // the oldest leaves hang low while the pliant spears stream inland.
  const size=court?1.97:ridge?(y>6?1.73:1.39):seaward?(y>3?3.51:2.57):2.38+.59*rng()
  const count=floor([12,16,21,24][detail]+rng()*3)
  b.root(p.x,p.y,p.z,size)
  b.phase=a.flex.array[4*tip.first]
  // The walkway remains clear beneath these crowns. Above head height a
  // long leaf can overhang the pool instead of folding against the verge.
  b.verge=false
  b.court=false
  if(ridge&&lean)b.outer=true
  // The rebuilt crown stem inherits the trunk's bend and phase at the neck
  // and only then adds the crown's own lag toward the frond attachments.
  const baseBend=Math.min(neck.bend,bend),crownLag=.05+.04*lean
  stalk(b,t=>{b.lag=crownLag*t*t;return [p.x,p.y+r*(1.43*t-.16),p.z,mix(baseBend,bend,t)]},
    leaf.stem,hue,.44,
    t=>r*(1.08-.98*t*t),10,5,.49)
  b.lag=0
  for(let i=0;i<count;i++){
    const f=i/(count-1),angle=offset+i*spiral+.36*(rng()-.5)
    const pressure=ridge?.57:.16+exposed*(.12+.63*clamp((f-.32)*3.9))
    const yaw=angle-pressure*sin(angle+.44)
    const age=clamp(.931-.891*f+.061*(rng()-.5))
    const shape=.98+.21*sin(f*PI)-(.38-.21*exposed)*f**5
    const lee=1-.22*exposed*clamp((age-.45)*3)*clamp(cos(yaw))
    const length=size*shape*lee*(.78+.37*rng())*(1+.13*cos(yaw+.44))
    const base={p:p.clone().lerp(neck.p,1-f),bend:mix(neck.bend,bend,f),lag:crownLag*(.35+.65*f)}
    const branch=randSource(plantKey(source.x,source.y,source.z,i+77))
    const shoulder=(age-.188)/.083
    const spear=1+lean*(.073*clamp((.21-age)*8)+.155*Math.exp(-shoulder*shoulder))
    frond(b,base,yaw,length*scale*spear,age,clamp(hue*.53+.47*rng())*(1-.23*lean),branch,detail,exposed,lean)
  }
}

// Adjacent folds meet exactly from the petiole to their own split point.
// Beyond that point the fingers separate, twist and curl under their weight.
function fan(b,a,first,end){
  const {p,bend,first:joint}=ring(a,first)
  const stem=p.clone().sub(ring(a,joint).p)
  const yaw=atan2(stem.z,stem.x)
  const hue=a.skin.getY(first),age=a.skin.getZ(first),rng=seedFor(p)
  const radius=p.distanceTo(xyz(a,end-1))*(.87+.11*rng())
  const pitch=1.07*(1-age)-.048
  // Fan palms flick their free segments: less whole-frond bend, more
  // high-frequency flutter and a tip lag growing toward the split fingers.
  const fanLag=.15+.09*age
  const ray=new Vector3(cos(yaw)*cos(pitch),sin(pitch),sin(yaw)*cos(pitch))
  const side=new Vector3(-sin(yaw),0,cos(yaw))
  const normal=side.clone().cross(ray)
  const spread=1.07+.31*rng(),roll=.20*(rng()-.5)
  const rays=31+floor(8*rng())
  const split=Array.from({length:rays+1},()=>.29+.39*rng())
  const pos=new Vector3()
  b.root(p.x,p.y,p.z,radius)
  b.phase=a.flex.array[4*first]
  b.lag=0
  for(let i=0;i<rays;i++){
    const length=.81+.28*rng()
    const curl=.07+.16*rng()
    const drift=(rng()-.5)*.058
    const seed=clamp(hue+.121*(rng()-.5))
    b.patch(4,16,(u,v)=>{
      const t=.008+.992*v
      const splitAt=mix(split[i],split[i+1],u)
      const free=clamp((t-splitAt)/(1-splitAt))
      const fold=1-abs(2*u-1)
      const angle=spread*(2*(i+mix(u,.5,free**2.8))/rays-1)+drift*free**2
      const d=radius*t*mix(1,length,free*free)
      const ridge=.012*fold*(1-.74*free)
      pos.copy(p).addScaledVector(ray,d*cos(angle)*(1-.16*free*free))
        .addScaledVector(side,d*sin(angle)*(1-.093*free*free))
        .addScaledVector(normal,d*(ridge+roll*sin(angle)+.41*(1-t)))
      pos.y-=d*(.17*age*t*t+curl*free*free)
      b.lag=fanLag*(.3*t*t+.7*free*free)+.04*t
      b.point(pos.x,pos.y,pos.z,u,t,leaf.pinna,seed,age,.49+.31*t+.074*fold,
        bend+radius*(.056*t*t+.042*free*free),radius*(.062*t*t+.078*free*free),5)
    })
  }
  b.lag=0
}

// Keep the original bark rings, fruit, flowers and epiphytes.
// Remove the retired foliage from both raster and ray-tracing buffers.
function strip(g,removed){
  const remap=new Int32Array(removed.length)
  let count=0
  for(let i=0;i<removed.length;i++)remap[i]=removed[i]?-1:count++
  const index=[]
  for(const i of g.index.array)if(remap[i]>=0)index.push(remap[i])
  for(const [key,a] of Object.entries(g.attributes)){
    const n=a.itemSize,values=new a.array.constructor(count*n)
    for(let i=0;i<removed.length;i++)if(!removed[i]){
      for(let k=0;k<n;k++)values[remap[i]*n+k]=a.array[i*n+k]
    }
    g.setAttribute(key,new BufferAttribute(values,n,a.normalized))
  }
  g.setIndex(index)
  g.computeBoundingSphere()
  g.boundingSphere.radius+=1.4
}

export function palms(scene,U){
  const meshes=[]
  for(const name of ['Windward cliff palms','Palms behind the villa','Tropical courtyard',
    'Court planters','North forest understory','East forest understory']){
    const host=scene.getObjectByName(name)
    if(!host)continue
    const g=host.geometry,a=g.attributes
    const b=new PalmBed(host.parent,host.material,U.lamps?.value??[])
    const kind=i=>a.skin.array[4*i]
    const removed=new Uint8Array(a.position.count)
    for(let i=0;i<removed.length;){
      let j=i+1
      while(kind(j)===kind(i))j++
      if(kind(i)===leaf.palm){
        let end=j
        while(kind(end)===leaf.frond||kind(end)===leaf.stem||kind(end)===leaf.pinna)end++
        if(end>j){
          crown(b,a,i,j)
          removed.fill(1,j,end)
          j=end
        }
      }else if(kind(i)===leaf.pinna&&kind(i-1)===leaf.stem){
        fan(b,a,i,j)
        removed.fill(1,i,j)
      }
      i=j
    }
    if(b.indices.length){
      strip(g,removed)
      meshes.push(b.finish(name+' · feather and fan crowns'))
    }
  }
  return meshes
}
