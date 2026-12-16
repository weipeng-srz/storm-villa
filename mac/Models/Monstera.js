import { Bed, leaf, clamp, stalk, oval } from '../Scene/floraMesh.js'
import { Plant, arch } from '../Scene/floraPlants.js'
import { wildMaterial } from '../Scene/floraLight.js'

const {sin,cos,PI,abs,exp,round}=Math
const spiral=2.399963

// Each void removes complete cells from the lamina. Move only the bordering
// vertices to round a fenestra or pinch the throat of an open split. The two
// sides of the midrib have independent, staggered series of secondary ribs.
// Age and flank choose how wide, deep and slanted each tear or hole grows,
// so neighbouring leaves of one shoot never share a cut-out template.
function margins(plant,columns,rows,divisions,age,seed){
  const gaps=[]
  const maturity=clamp((age-.1)/.82)
  for(const side of [-1,1]){
    const count=divisions+Number(divisions>2&&plant.rng()<.45)
    // Each flank starts at its own row and drifts with leaf age.
    const phase=plant.r(-.16,.16)+(side>0?.11:-.11)+(maturity-.5)*.13+(seed-.5)*.16
    const leanBias=(seed>.5?1:-1)*(plant.rng()<.24?-1:1)
    for(let i=0;i<count;i++){
      const row=round(rows*(.083+.75*(i+.5+phase+plant.r(-.16,.16))/count))
      const eye=plant.rng()<(i===count-1?.26:.77)
      const outer=eye?round(plant.r(6,11)):0
      if(eye){
        const start=round(plant.r(3,6)),end=Math.max(start+2,outer)
        const depth=end-start>6&&plant.rng()<.56?2:1
        // Fenestrae lean toward the margin or the midrib; the flank and
        // the leaf age set the slant, with an occasional flipped leaf.
        const tilt=side*plant.r(.14,.46)*(.6+.55*maturity)*(plant.rng()<.3?-1:1)
        gaps.push({side,row,start,end,depth,tilt,rounding:plant.r(.34,.62)})
      }
      if(count>2||plant.rng()<.57){
        const start=eye?outer+round(plant.r(2,5)):round(plant.r(4,11))
        // Older leaves tear deeper. Each tear opens at its own rate and
        // leans toward base or tip, so the two flanks never mirror alike.
        const splinter=plant.rng()<.34
        gaps.push({side,row,start,end:columns,depth:1,
          split:plant.r(.78,2.14)*(.72+.42*maturity),
          exponent:plant.r(1.1,2.4),
          lean:(splinter?-leanBias:leanBias)*plant.r(.34,.96)*(.62+.52*maturity),
          pinch:plant.r(.24,.66)})
      }
    }
    if(!count&&age>.69){
      const row=round(rows*plant.r(.29,.82))
      gaps.push({side,row,start:columns-3,end:columns,depth:1,
        split:plant.r(.34,.6),exponent:plant.r(1.15,1.9),
        lean:plant.r(-.56,.56),pinch:plant.r(.3,.6)})
    }
  }
  return gaps
}

function contour(gaps,x,y,n,m){
  const side=Math.sign(x),r=abs(x)
  let u=r,v=y,lip=0
  for(const {side:flank,row,start,end,depth,split,exponent,lean,pinch,tilt,rounding} of gaps){
    if(side!==flank)continue
    if(split){
      if(r<start||r>end)continue
      const t=(r-start)/(end-start)
      // The tear centre drifts across its length so long rips run
      // diagonally toward the tip or back toward the petiole.
      const centre=row+lean*t*1.35
      const dy=y-centre,d=abs(dy)
      const mouth=split*t**exponent-.71
      // Ease a wide mouth through the next rows so its corners cannot
      // overtake the next rib as the margin peels away.
      if(d>1){
        if(d<4)v+=Math.sign(dy)*Math.max(0,mouth)*(4-d)/3
        continue
      }
      if(d<.38)u-=pinch
      else{
        v+=dy*mouth
        if(r===end)u-=.34
      }
      lip=.2+.8*t*t
    }else{
      if(r<start-1||r>end+1)continue
      const dy=y-row,d=abs(dy)
      if(d>depth)continue
      // Slant the opening by shifting its centre along the rows. The
      // rounding factor sets round fenestrae against narrow slits.
      const dx=(2*(r-tilt*dy)-start-end)/(end-start)
      if(abs(dx)>1.05)continue
      u+=dx*(end-start)*.5*(Math.sqrt(Math.max(.001,1-rounding*(dy/depth)**2))-1)
      v+=dy*(Math.sqrt(Math.max(.001,1-rounding*dx*dx))-1)
      lip=.38
    }
  }
  // Rows close to the centre concentrate samples on the raised midrib.
  return [side*(u<2?.019*u:(u-2)*.962/(n-2)+.038),v/m,lip]
}

// A cell can share the front and back of a leaf with its neighbours. At
// every exposed edge, even the inside of a hole, duplicate the vertices
// for an independent wet rim normal. No vertices remain inside a cut.
function sheet(b,n,m,gaps,thickness,sample){
  const w=2*n,mask=new Uint8Array(w*m)
  for(const {side,row,start,end,depth} of gaps){
    for(let j=row-depth;j<row+depth;j++)for(let i=start;i<end;i++)
      mask[j*w+n+(side>0?i:-1-i)]=1
  }
  const open=(i,j)=>i<0||i>=w||j<0||j>=m||mask[j*w+i]
  const ids=new Int32Array((w+1)*(m+1)).fill(-1)
  function node(i,j){
    const key=j*(w+1)+i
    if(ids[key]!==-1)return ids[key]
    ids[key]=b.xyz.length/3
    const point=sample(...contour(gaps,i-n,j,n,m))
    point(thickness*.5,1)
    point(-thickness*.5,2)
    if(open(i,j)||open(i-1,j)||open(i,j-1)||open(i-1,j-1)){
      point(thickness*.5,3)
      point(-thickness*.5,3)
    }
    return ids[key]
  }
  const close=(a,c)=>b.indices.push(a+2,a+3,c+2,c+2,a+3,c+3)
  for(let j=0;j<m;j++)for(let i=0;i<w;i++){
    if(open(i,j))continue
    const a=node(i,j),c=node(i+1,j),d=node(i,j+1),e=node(i+1,j+1)
    b.indices.push(a,c,d,d,c,e,a+1,d+1,c+1,d+1,e+1,c+1)
    if(open(i,j-1))close(a,c)
    if(open(i+1,j))close(c,e)
    if(open(i,j+1))close(e,d)
    if(open(i-1,j))close(d,a)
  }
}

class Aroid extends Plant{
  leafAt(origin,yaw,length,pitch,age,habit){
    const split=habit==='monstera',arrow=habit==='alocasia'
    // Layered lance and glossy surfaces receive modeled-specimen shading.
    // The split atlas variant would discard fragments a second time.
    const kind=split?leaf.lance:arrow?leaf.banana:leaf.glossy
    const seed=clamp(this.seed()*.69+(arrow?.04:split?.12:.29))
    const divisions=split?round(clamp((age-.09)*3.9)*this.r(4.6,6.2)):0
    const n=divisions?19:12,m=divisions?72:36
    const gaps=margins(this,n,m,divisions,age,seed)
    const width=length*(split?.475:arrow?.37:.423)*this.r(.91,1.07)
    const thickness=.00030+.00036*length
    const arc=this.r(.76,1.25)+age*.31
    const tilt=pitch+.5*arc,turn=this.r(-.102,.102),twist=this.r(-.37,.37)
    const rolled=clamp(1-age*4.2),dry=clamp((age-.71)*4.1)
    const c=cos(yaw),s=sin(yaw)
    const left=this.r(.931,1.04),right=this.r(.94,1.085)
    const basal=arrow?.365:split?.208:.249
    const ripples=arrow?27:split?18:13
    const start=this.b.xyz.length/3
    let minLat=Infinity,maxLat=-Infinity
    sheet(this.b,n,m,gaps,thickness,(u,t,lip)=>{
      const r=abs(u),flank=Math.sign(u),wave=sin(PI*t)
      const breadth=.012+(1-t)**(arrow?.946:split?.747:.878)*(.69+2.31*t-1.275*t*t)
      const scallop=sin(ripples*t+seed*27+flank*.85)
      const w=width*breadth*(u<0?left:right)*(1+r**3*(.038*scallop-.025*lip))
      const lobe=sin(PI*r*(arrow?.785:.84))**(arrow?1.52:.86)
      const along=t-basal*lobe*(1-t)**3+.146*r**1.1*wave+(arrow?.071:.04)*t**9
      const angle=tilt-along*arc
      const forward=length*(sin(tilt)-sin(angle))/arc
      const height=length*(cos(angle)-cos(tilt))/arc
      const roll=.037+rolled*(2.31+.32*flank)+dry*.47
      const lateral=w*sin(roll*u)/roll+turn*length*t*t
      if(lateral<minLat)minLat=lateral
      if(lateral>maxLat)maxLat=lateral
      const channel=.026*exp(-r*53)*(1-t)
      const fold=(arrow?.164:-.094)*r-.217*r*r+twist*u*sin(3.91*t+seed)
      const corrugation=.043*r*sin((divisions||6)*PI*2*t+flank*.84+.75*r)
      const margin=r**4*(.051+.068*dry)*scallop-lip*(.014+.042*dry)
      const rise=w*(channel+fold+corrugation+margin+(1-cos(roll*r))/roll)
      const bend=origin[3]+length*(.079*t*t+.033*r*r*(1-t))
      const flutter=length*(.027*t*t+.017*r*r+.014*lip)
      const ao=.49+.262*clamp(t*3)+.143*r+.061*(1-age)-.072*lip
      return (offset,layer)=>{
        const x=forward-(rise+offset)*sin(angle)
        const y=height+(rise+offset)*cos(angle)
        this.b.point(origin[0]+c*x-s*lateral,origin[1]+y,origin[2]+s*x+c*lateral,
          .5+u*.5,t,kind,seed,age,ao,bend,flutter,layer)
      }
    })
    // The sheet's UVs are warped around holes and emitted as quads are
    // visited, so the generic row scan cannot recover this leaf's metric
    // UV span. The generator already knows both dimensions; carry them
    // through the geometry for bake (see Bed.measure / bake.mjs).
    this.b.measure(start,maxLat-minLat,length)
  }

  // New growth remains a wrapped scroll above a papery sheath. Wind
  // displacement is inherited from the tip of the petiole at the seam.
  scroll(p,yaw){
    const h=this.h,b=this.b
    const spike=arch(p,yaw,.094*h,.346*h,.019*h,.029*h,.023*h)
    stalk(b,spike,leaf.stem,this.tint,.08,t=>h*(.009-.005*t),8,8)
    const seed=this.seed()
    const q=spike(1)
    const start=this.b.xyz.length/3
    sheet(b,9,22,[],.00068,(fraction,t)=>{
      const u=.5+.5*fraction,theta=yaw-8.13*u+1.09*t
      const radius=h*(.009+.021*u)*(.126+sin(PI*t)**.656)
      const reach=h*t*(.143+.072*t+.015*u)
      return (offset,layer)=>b.point(q[0]+reach*cos(yaw)+(radius+offset)*cos(theta),q[1]+.29*h*t,
        q[2]+reach*sin(yaw)+(radius+offset)*sin(theta),u,t,leaf.glossy,seed,.045,.64+.27*t,
        q[3]+.051*h*t*t,.008*h*t*t,layer)
    })
    // The rolled juvenile leaf has no flat row grid; its unrolled extents
    // follow the same spiral and travel as the adult blade.
    this.b.measure(start,h*.16,h*.30)
    const sheath=arch(p,yaw+.16,.076*h,.178*h,.018*h,.007*h)
    stalk(b,sheath,leaf.nut,seed,.67,t=>h*(.015-.014*t),8,8,.47)
  }

  roots(spine){
    const h=this.h
    for(let i=0;i<6;i++){
      const a=this.offset+i*spiral,p=spine(.251+.127*i)
      const reach=h*this.r(.113,.226),drop=p[1]-this.p[1]+.012
      const root=t=>{
        const x=reach*(1-(1-t)**3+.072*sin(t*9.3))
        const z=.025*h*sin(6*t+i)*t
        return [p[0]+x*cos(a)-z*sin(a),p[1]-drop*t**1.32,
          p[2]+x*sin(a)+z*cos(a),p[3]*(1-t)**2]
      }
      stalk(this.b,root,leaf.bark,this.seed(),.79,t=>h*(.008-.005*t),7,16,.4)
    }
  }

  grow(habit,facing,count,front){
    const h=this.h,b=this.b,climber=habit==='monstera'
    const step=(spiral+.093*sin(this.offset))*(this.tint>.72?-1:1)
    const lift=climber?0:habit==='alocasia'?.091:.067
    const spine=arch(this.p,facing+PI+.42,h*.054,h*(climber?.362:.244),0,.009*h,.036*h)
    stalk(b,spine,leaf.stem,this.tint,.67,t=>h*(.031-.015*t),11,14,.41)
    if(climber)this.roots(spine)
    for(let i=0;i<count;i++){
      const f=i/(count-1),age=clamp(.91-.795*f+this.r(-.041,.032))
      const yaw=facing+(i-front)*step+this.r(-.137,.137)
      const base=spine(.19+.79*f)
      const reach=h*(.215-.124*f),rise=h*(.282+.221*f+lift)
      const stalkPath=arch(base,yaw,reach,rise,.035*h,.032*h,this.r(-.042,.042)*h)
      const length=h*(.338+.107*sin(PI*f))*this.r(.913,1.097)
      const pitch=i===front?-.79+.139*cos(this.offset):-.716+1.31*f**2.49+this.r(-.12,.091)
      const seed=this.seed()
      oval(b,base,.034*h,.02*h,.032*h,yaw,leaf.nut,seed,age,9,5)
      stalk(b,stalkPath,leaf.stem,seed,age,
        t=>h*(.013-.007*t+.007*exp(-t*12)+.003*exp((t-1)*27)),9,12,.55)
      const joint=stalkPath(1)
      oval(b,joint,.011*h,.014*h,.011*h,yaw,leaf.stem,seed,age,8,5)
      this.leafAt(joint,yaw+this.r(-.22,.22),length,pitch,age,habit)
    }
    this.scroll(spine(1),facing+1.71+.89*cos(this.offset))
  }
}

export function monstera(scene,U){
  const bed=new Bed(scene,wildMaterial(U),U.lamps?.value??[])
  const grow=(x,y,z,h,...args)=>new Aroid(bed,x,y,z,h).grow(...args)
  grow(2.68,1.174,-4.05,.716,'philodendron',-1.14,8,4)
  grow(7.99,1.002,-4.143,1.468,'monstera',-1.743,8,5)
  grow(11.86,1.002,-4.263,1.235,'alocasia',-1.283,7,4)
  bed.finish('Rain court · split leaves and elephant ears')
  grow(13.64,.513,3.03,1.726,'monstera',3.411,9,5)
  grow(13.55,.513,5.97,1.425,'alocasia',2.542,8,4)
  bed.finish('Poolside · wet aroids')
  grow(11.53,.121,9.9,1.671,'monstera',-1.039,8,5)
  bed.finish('Sunken garden · climbing monstera')
  return bed.meshes
}
