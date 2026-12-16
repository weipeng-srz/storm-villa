// The planted headland and the cut for the pool share a single surveyed
// slope. Work in metres west of the weir, including underneath the stairs.
import {BufferGeometry,Float32BufferAttribute,Uint8BufferAttribute,Mesh} from 'three'
import {Bed,clamp,leaf,plantKey,randSource,stalk,TAU} from '../Scene/floraMesh.js'
import {bank,poolLength} from '../Scene/layout.js'
import {bluff} from './CanopyCliff.js'

const {sin,cos,floor,max,min,hypot}=Math
const ease=x=>clamp(x)**2*(3-2*clamp(x))
const mix=(a,b,t)=>a+(b-a)*t
const edge=z=>-.17-bank*bluff(z)
const grain=(x,z)=>.023*sin(7.4*x+10.2*z)+.019*cos(19*x-6.2*z)+.012*sin(31*x+28*z)

// Planting pockets left in the rock cut. The short level changes match
// the existing root collars on the court, spillway and high terrace.
function ledge(x,z){
  const r=-x,d=edge(z)-x
  const lip=.046*sin(4.25*z)+.029*cos(11.3*z)
  let y=-1.56+.862*ease((-z-2.81)/.92)-1.97*ease(z/1.84)
  y-=1.96*ease((d-1.32-.78*ease(z/4.7)+lip)/.61)
  const court=ease((-z-4.91)/.76)*ease((z+11.81)/.63)
  y+=1.89*court*(1-ease((r-.658+lip)/.47))
  const upper=-.97+2.43*ease((z-9.2)/2.97)*(1-ease((r-1.89+lip)/1.26))
  return mix(y,upper-5*ease((r-4.11+.161*(z-9)+lip)/1.23),ease((z-9.03)/.46))+grain(x,z)
}

function cutBank(g){
  const p=g.attributes.position
  let stride=1
  while(stride<p.count&&p.getZ(stride)===p.getZ(0))stride++
  const rows=p.count/stride-1,z0=p.getZ(0),z1=p.getZ(p.count-1)
  const step=p.getX(0)-p.getX(1)
  for(let i=0;i<p.count;i++){
    const x=p.getX(i),z=p.getZ(i),y=p.getY(i)
    const d=(i%stride)*step
    // Keep the underwater shelf, ends of the promontory and the last
    // four metres of exposed shoreline exactly where they were.
    const mask=ease((z+14)/1.7)*ease((19.37-z)/1.06)*ease((10-d)/2.1)*ease((y+15)/2)
    if(!mask)continue
    const fault=sin(4.24*d+1.171*z+.67*sin(2.21*z))
    // The first two ranks contain shallow rhizomes. Limit erosion on
    // these benches to the depth already occupied by their roots.
    const relief=.058*fault+.034*Math.tanh(4*fault)+grain(x,z)
    const bed=y+relief*(relief<0?.41+.59*ease((d-2.7)/.9):1)
    const shelf=ledge(x,z)
    p.setY(i,mix(y,bed+max(0,shelf-bed)*(1-ease((d-2.92)/.56)),mask))
  }
  g.computeVertexNormals()
  g.computeBoundingSphere()
  g.boundingSphere.radius+=.62

  // Sample the triangles that are actually drawn. Interpolating the
  // analytic shoulder misses the diagonal on steep, concave slopes.
  return (x,z)=>{
    const v=clamp((z-z0)/(z1-z0)*rows,0,rows)
    const j=min(rows-1,floor(v)),t=v-j,k=j*stride
    const u=clamp((mix(p.getX(k),p.getX(k+stride),t)-x)/step,0,stride-1)
    const i=min(stride-2,floor(u)),s=u-i,a=k+i,b=a+stride
    return s+t<=1?p.getY(a)*(1-s-t)+s*p.getY(a+1)+t*p.getY(b):
      p.getY(b+1)*(s+t-1)+(1-t)*p.getY(a+1)+(1-s)*p.getY(b)
  }
}

// Wet earth connects the back of the original rock mesh to the retaining
// wall. The lower margin runs beneath the rock to hide the join at grazing
// angles. A separate return wraps the ninety-degree corner of the weir.
function soil(b,height){
  b.root(0,0,0,0)
  function strip(start,end,cols,wall){
    b.patch(cols,Math.ceil((end-start)*10),(u,v)=>{
      const z=mix(start,end,v)
      const x=mix(wall(z),edge(z)-.13,u)
      const rim=height(x,z)
      const mud=max(rim+.046,ledge(x,z))
      const crown=mix(mud,rim-.117,ease((edge(z)-x+.02)/.15))
      const y=crown+.59*grain(x,z)*sin(Math.PI*u)
      b.point(x,y,z,u,v,leaf.soil,.46,.75,.39+.25*u)
    })
  }
  strip(-5.04,0,3,()=>-.021)
  strip(0,poolLength,3,z=>-.052-bank*z)
  strip(poolLength,18.59,17,()=>.038)
}

// A succession of fractured beds, each running diagonally through the
// scarp. The cleft granite is the same wet split face as the plinth.
function exposures(scene,material,height){
  const points=[],indices=[]
  const section=[[-.72,-.74],[-.53,.21],[-.42,.42],[.18,.84],[.34,1],[.46,.67],[.43,.29],[.65,-.88]]
  // setback, alongshore centre, half length, outcrop width and relief
  const outcrops=[
    [.72,-9.71,1.31,.53,.23],[1.47,-7.69,1.48,.63,.33],
    [2.91,-5.71,1.12,.88,.42],[1.38,-3.92,.69,.69,.21],
    [.57,-1.53,.91,.58,.19],[1.49,-.46,1.03,.64,.26],
    [3.75,.71,1.23,.87,.43],[.72,2.38,.84,.59,.21],
    [2.33,4.16,1.42,.88,.39],[2.66,7.76,.99,.75,.26],
    [1.18,12.43,.98,.69,.27],[2.47,15.02,1.21,.77,.29]
  ]
  for(const [d,z0,L,w,h] of outcrops){
    const rng=randSource(plantKey(d,w,z0)),phase=TAU*rng()
    const twist=.129+.134*rng(),rows=Math.ceil(13*L),n=section.length
    for(let j=0;j<=rows;j++){
      const t=j/rows,u=2*t-1
      const z=z0+L*u
      const taper=ease((1-Math.abs(u))/.38)
      const center=edge(z)-d+twist*u+.062*sin(7*u+phase)
      const fissure=.17*sin(6*u+phase)+.11*cos(13*u)+.137*rng()
      const span=w*(.49+.51*taper)
      for(let k=0;k<n;k++){
        const [a,r]=section[k],i=points.length/3
        const x=center-span*(a+.047*sin(k*.53+u*9+phase))
        const dz=z+.047*span*sin(5*u+phase+.77*k)
        const y=height(x,dz)+h*((r+fissure+.121*rng())*taper-1+taper)
        points.push(x,y,dz)
        if(k+1<n&&j<rows)indices.push(i,i+1,i+n,i+n,i+1,i+n+1)
      }
    }
  }
  const g=new BufferGeometry()
  g.setAttribute('position',new Float32BufferAttribute(points,3))
  g.setAttribute('style',new Uint8BufferAttribute(new Uint8Array(points.length/3).fill(12),1))
  g.setIndex(indices)
  g.computeVertexNormals()
  const rock=new Mesh(g,material)
  rock.name='Headland · fractured granite'
  scene.add(rock)
}

function collar(b,p,r,seed,height,count){
  const [x,y,z,bend]=p,rng=randSource(plantKey(x,y,z,313))
  for(let i=0;i<count;i++){
    const a=TAU*(i+.53*rng())/count
    const reach=r*(2.7+2.48*rng()),turn=r*(rng()-.5)*1.62
    const root=t=>{
      const side=turn*t*sin(3.9*t)
      const X=x+reach*t*cos(a)-side*sin(a),Z=z+reach*t*sin(a)+side*cos(a)
      const grade=height(X,Z)
      const cover=r*(.172+.119*sin(6*t+a)-1.1*t**4)
      return [X,mix(y,grade+cover,ease(2.36*t)),Z,bend*(1-ease(2.36*t))]
    }
    stalk(b,root,leaf.bark,seed,.84,t=>r*(.39-.352*t),5,8,.34)
  }
}

// Read the deformed palm rings directly. Four trunks start above the
// original terrain. Extend their buried ends without shifting any crown.
function palmRoots(b,g,height){
  const {position:p,uv,skin,flex}=g.attributes
  const ring=(start,n)=>{
    let x=0,y=0,z=0
    for(let i=start;i<start+n;i++){
      x+=p.getX(i);y+=p.getY(i);z+=p.getZ(i)
    }
    return [x/n,y/n,z/n,1.25*flex.getY(start)]
  }
  for(let i=0;i<p.count;i++){
    if(skin.array[4*i]!==leaf.palm||uv.getY(i)||uv.getX(i))continue
    let j=i+1
    while(j<p.count&&uv.getY(j)===0)j++
    const stride=j-i,seed=skin.getY(i)
    let base=ring(i,stride-1)
    if(base[0]>=0||base[2]<-21||base[2]>22)continue
    b.root(base[0],base[1],base[2],0)
    b.phase=flex.array[4*i]
    let k=i
    while(base[1]<height(base[0],base[2])+.052&&k+stride<p.count&&uv.getY(k)<1){
      k+=stride
      base=ring(k,stride-1)
    }
    const [x,y,z]=base
    const r=hypot(x-p.getX(k),y-p.getY(k),z-p.getZ(k))
    const drop=y-height(x,z)
    if(k===i&&drop>.15){
      const sweep=min(.341,.117*drop)
      const toe=height(x-sweep,z+.51*sweep*sin(4))
      const length=y-toe+1.5*r
      const path=t=>[x-sweep*t*t,y-length*t,z+.51*sweep*t*sin(4*t),0]
      // Match the whole tilted ring, including its bark seam. At the
      // toe each generator must penetrate its own point on the scarp.
      b.patch(stride-1,Math.ceil(7+length*3),(u,t)=>{
        const index=i+Math.round(u*(stride-1)),[cx,cy,cz]=path(t)
        const size=.71+.29*Math.exp(-12*t)+.35*t**6
        const X=cx+size*(p.getX(index)-x),Z=cz+size*(p.getZ(index)-z)
        const Y=cy+(p.getY(index)-y)*(1-t)
        const bury=min(0,height(X,Z)-r-Y)*ease((t-.74)/.26)
        b.point(X,Y+bury,Z,u,t,leaf.palm,seed,.78,.54-.15*t)
      })
      base=path(clamp((y-toe-.51*r)/length))
    }
    collar(b,base,r,seed,height,8)
  }
}

export function coast(scene,material){
  const slope=scene.getObjectByName('Windward escarpment · exposed rock')
  if(!slope)return
  const height=cutBank(slope.geometry)
  const b=new Bed(scene,material,[])
  soil(b,height)
  for(const name of ['Windward cliff palms','Palms behind the villa']){
    const host=scene.getObjectByName(name)
    if(host)palmRoots(b,host.geometry,height)
  }
  b.finish('Headland · retained soil and palm roots')
  exposures(scene,material,height)
}
