import { materials as k } from './salonObjects.js'

// Roll a rounded welt along the four cloth edges. Every section is sampled
// on the same grid as the faces themselves, so the piping follows the
// rendered seam all the way around and only bulges at the corners, where the
// two adjacent edge directions are averaged. The old spline through nine
// points per edge cut across the folded corners by up to 8 mm.
function welt(m,cols,rows,{fn},mat,r=.004,rowsT=4){
  const N=2*cols+2*rows,loop=[]
  for(let i=0;i<cols;i++)loop.push([i/cols,0])
  for(let j=0;j<rows;j++)loop.push([1,j/rows])
  for(let i=0;i<cols;i++)loop.push([1-i/cols,1])
  for(let j=0;j<rows;j++)loop.push([0,1-j/rows])
  const edge=loop.map(([s,t])=>{
    const q=fn(s,t,0)
    const si=s===0?1/cols:s===1?1-1/cols:s,ti=t===0?1/rows:t===1?1-1/rows:t
    const inside=fn(si,ti,0),front=fn(si,ti,1),back=fn(si,ti,-1)
    // Outward in the pillow plane, orthogonal to the through-thickness
    // direction; the round section wraps from the back face around the edge
    // to the front face so the cloth seam stays inside the pipe.
    let dx=q[0]-inside[0],dy=q[1]-inside[1],dz=q[2]-inside[2]
    let nx=front[0]-back[0],ny=front[1]-back[1],nz=front[2]-back[2]
    const nl=Math.hypot(nx,ny,nz)||1
    nx/=nl;ny/=nl;nz/=nl
    const dot=(dx*nx+dy*ny+dz*nz)
    dx-=nx*dot;dy-=ny*dot;dz-=nz*dot
    const dl=Math.hypot(dx,dy,dz)||1
    return {q,d:[dx/dl,dy/dl,dz/dl],n:[nx,ny,nz]}
  })
  m.sheet(N,rowsT,(s,t)=>{
    const {q,d,n}=edge[Math.floor(s*N)%N]
    const theta=Math.PI*(t-.5),out=Math.cos(theta)*r,lift=Math.sin(theta)*r
    return [q[0]+d[0]*out+n[0]*lift,q[1]+d[1]*out+n[1]*lift,q[2]+d[2]*out+n[2]*lift]
  },mat,(s,t)=>[s,t])
}

// Curved fabric panels meet at a pinched welt. Seams curl and slightly
// compress the fill near the corners instead of stretching the box UVs.
export function pillow(m,x,y,z,width,height,cloth,yaw=0,lean=-.24,roll=0,thickness=.116){
  const offset=m.random()*5
  const point=(s,t,side)=>{
    const a=2*s-1,b=2*t-1
    const fill=Math.pow(Math.max(0,(1-a*a)*(1-b*b)),.369)
    const folds=.016*Math.cos(17*a+3*b+offset)*Math.pow(b,6)
      +.012*Math.sin(27*b-4*a+offset)*Math.pow(a,4)
    return [.5*width*a*(.931+.069*b*b)+.009*a*b,
      .5*height*b*(.913+.087*a*a)+.009*Math.sin(6*a+offset)*b*b,
      side*fill*(thickness+folds)+.019*a*b+.009*Math.cos(a*3.8)*b*b]
  }
  m.group(x,y,z,[lean,yaw,roll],()=>{
    for(const side of [-1,1]){
      m.sheet(16,14,(s,t)=>point(s,t,side),cloth,(s,t)=>[s*width,t*height])
    }
    welt(m,16,14,{fn:point},cloth)
  })
}

export function readingChair(m,x,z,yaw,material=k.flax){
  m.group(x,0,z,yaw,()=>{
    for(const sign of [-1,1]){
      const a=.341*sign
      m.pipe([a,.036,-.358],[a,.82,-.316],.026,k.teak,.021,10)
      m.pipe([a,.036,.308],[a,.599,.202],.026,k.walnut,.023,10)
      m.box(a,.58,-.008,.074,.057,.704,k.teak,.024,[.035,0,0],2)
      m.box(a,.312,-.004,.057,.081,.759,k.walnut,.021,[-.076,0,0])
    }
    m.box(0,.308,0,.702,.067,.711,k.walnut,.028,[-.06,0,0])
    m.box(0,.389,.024,.668,.157,.702,material,.076,[-.061,0,0],3)
    m.box(0,.668,-.316,.683,.703,.089,k.teak,.036,[-.255,0,0],2)
    m.box(0,.692,-.256,.628,.649,.131,material,.061,[-.26,0,0],3)
    pillow(m,.054,.569,-.093,.467,.298,k.rust,-.072,-.274,.041,.083)
  })
}

// A gently raked curved hardwood shell wraps around the upholstered seat.
export function tubChair(m,x,z,yaw,material=k.oat,r=.443,ground=.027){
  m.group(x,ground,z,yaw,()=>{
    const arc=(s,t,side)=>{
      const a=(s-.5)*3.89
      const radius=r*(.916+.106*t)+side*.031
      const top=.522+.366*Math.pow(Math.cos((s-.5)*Math.PI),.82)
      return [radius*Math.sin(a),.209+(top-.209)*t,-radius*Math.cos(a)]
    }
    m.turn(0,0,0,[[0,0],[.248,0],[.253,.029],[.209,.112],[.216,.157],[.344,.209],[0,.212]],k.walnut,32)
    m.turn(0,.193,0,[[.29,0],[r-.008,.027],[r,.085],[r-.011,.119],[0,.118]],k.teak,34)
    m.turn(0,.279,.032,[[0,0],[r-.094,0],[r-.046,.024],[r-.034,.095],[r-.064,.156],[r-.139,.176],[0,.178]],material,36)
    m.sheet(32,6,(s,t)=>arc(s,t,1),k.walnut)
    m.sheet(32,6,(s,t)=>arc(s,t,-1),material)
    for(const edge of [0,1]){
      m.sheet(32,1,(s,t)=>arc(s,edge,t*2-1),k.teak)
      m.sheet(1,6,(s,t)=>arc(edge,t,s*2-1),k.teak)
    }
    const rail=[]
    for(let i=0;i<=18;i++)rail.push(arc(i/18,1,0))
    m.path(rail,.033,k.teak,false,32,8)
    for(let i=0;i<15;i++){
      const s=(i+1)/16
      m.pipe(arc(s,.046,1.046),arc(s,.956,1.046),.009,k.teak,.009,7)
    }
    pillow(m,0,.632,-.184,.61,.438,material,.013,-.26,0,.108)
  })
}

// A distance measured along a blanket bends around the tangent of a padded
// edge before hanging vertically. Used by both the sofa throw and the duvet.
function rollOver(run,edge,r){
  const theta=Math.min(Math.PI*.5,Math.max(0,(run-edge)/r))
  return [Math.min(run,edge)+r*Math.sin(theta),r*(1-Math.cos(theta))+Math.max(0,run-edge-r*Math.PI*.5)]
}
function shawl(m,x,y,z,colour){
  const drape=(s,t,lift=0)=>{
    const [v,down]=rollOver(t*.993,.509,.113)
    const wave=s*25.23+.8*Math.sin(9.47*s+t)+t*2.457
    const fold=.018*Math.sin(wave)+.011*Math.cos(wave*1.91)+.005*Math.cos(s*5+t*4)
    const hang=Math.min(1,down/.127)
    return [x+(s-.5)*.537+.029*Math.sin(5*t+3*s),y+.041-down+(fold+lift)*(1-hang),z+v+(fold+lift)*hang]
  }
  m.sheet(32,36,(s,t)=>drape(s,t),colour,(s,t)=>[s*.54,t])
  for(const a of [.901,.922])m.sheet(32,1,(s,t)=>drape(s,a+t*.009,.0024),k.flax)
  for(let i=0;i<28;i++){
    const p=drape((i+.5)/28,1)
    m.pipe(p,[p[0]+.016*Math.sin(i),.037,p[2]+.026],.0025,k.flax,.0013,4)
  }
}

export function sofa(m,x,z,width=3.11,daybed=false){
  const count=daybed?2:3
  const body=daybed?k.flax:k.oat
  const inside=width-.382
  m.group(x,.027,z,0,()=>{
    m.box(0,.067,0,width-.164,.129,.795,k.dark,.029)
    m.box(0,.167,0,width-.061,.218,.943,body,.083,0,2)
    m.box(0,.514,-.378,width-.052,.711,.252,body,.112,[-.063,0,0],2)
    for(const side of [-1,1]){
      m.box(side*(width-.195)*.5,.386,0,.198,.531,.987,body,.094,0,3)
    }
    for(let i=0;i<count;i++){
      const w=inside/count,u=(i-(count-1)*.5)*w
      m.box(u,.353,.064,w-.005,.231,.839,body,.104,0,3)
      m.box(u,.666,-.23,w-.004,.557,.244,body,.109,[-.196,0,-.012*i],3)
    }
    const a=inside*.5
    pillow(m,-a+.249,.676,-.006,.528,.504,daybed?k.umber:k.flax,.128,-.251,-.091)
    pillow(m,a-.244,.685,-.011,.521,.519,k.moss,-.135,-.264,.118)
    if(!daybed){
      pillow(m,-a+.633,.634,.105,.509,.394,k.rust,.069,-.18,.035,.089)
      pillow(m,a-.722,.645,.051,.546,.389,k.flax,-.107,-.183,-.03,.093)
    }
    shawl(m,daybed?.334:-.815,.463,-.097,daybed?k.rust:k.umber)
  })
}

function duvet(m){
  const cloth=(s,t,lift=0)=>{
    const a=s*2-1
    const [x,side]=rollOver(1.556*Math.abs(a),1.121,.121)
    const [z,foot]=rollOver(t*2.034,1.581,.113)
    const folds=.008*Math.sin(17*a+3.1*t)+.006*Math.cos(t*27-2.9*a)
      +.008*Math.cos(33.2*a+4.93*t)*Math.pow(t,4)
    const wrinkle=.007*Math.sin(43*a-4*t)+.005*Math.cos(22*t+3*a)
    const raised=.031*Math.exp(-Math.pow((t-.106)*28,2))
    const curl=Math.min(1,side*4.7),drop=Math.min(1,foot*4.7)
    return [Math.sign(a)*(x+(wrinkle+lift)*curl),
      .684-Math.max(side,foot)+folds+raised+lift*(1-Math.max(curl,drop)),
      -.588+z+(wrinkle+lift)*drop]
  }
  m.sheet(79,61,(s,t)=>cloth(s,t),k.linen,(s,t)=>[s*3.1,t*2.03])
  // Rolled top edge, turned-back linen and a woven runner over the foot.
  m.sheet(72,9,(s,t)=>cloth(s,.038+.136*t,.028+.021*Math.sin(t*3.14)),k.oat,(s,t)=>[s*3.1,t*.301])
  m.sheet(72,20,(s,t)=>cloth(s,.534+.231*t,.019+.006*Math.sin(31*s+6*t)),k.moss,(s,t)=>[s*3.1,t*.51])
  for(const start of [.552,.738]){
    m.sheet(72,1,(s,t)=>cloth(s,start+t*.006,.032),k.flax)
  }
}

export function kingBed(m){
  m.group(9.61,.029,-18.71,0,()=>{
    m.box(0,.092,0,2.293,.181,2.128,k.walnut,.033)
    m.box(0,.248,0,2.541,.212,2.349,k.flax,.093,0,2)
    m.box(0,.412,0,2.417,.211,2.273,k.oat,.091,0,2)
    m.box(0,.523,0,2.397,.197,2.26,k.linen,.084,0,3)
    duvet(m)
    for(const s of [-1,1]){
      pillow(m,.568*s,.832,-.918,1.076,.593,k.oat,.035*s,-.32,.046*s,.156)
      pillow(m,.508*s,.791,-.702,.968,.506,k.linen,-.035*s,-.428,.033*s,.145)
      pillow(m,.348*s,.852,-.477,.622,.413,s<0?k.flax:k.umber,-.087*s,-.319,-.059*s,.117)
    }
  })
  for(const x of [8.843,10.377]){
    m.box(x,.187,-17.173,.068,.361,.317,k.walnut,.017)
    m.box(x,.048,-17.173,.109,.037,.357,k.champagne,.008)
  }
  m.box(9.61,.354,-17.173,1.902,.081,.418,k.teak,.024)
  m.box(9.61,.441,-17.173,1.914,.151,.451,k.leather,.069,0,3)
}
