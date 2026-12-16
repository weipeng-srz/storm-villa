import { finish } from './interiorModel.js'

// Roll a rounded welt along the four cloth edges, sampled on the same grid
// as the faces. Following the rendered perimeter (with the corner bulge
// shared by both adjacent edges) closes the gaps the old nine-point spline
// left around the folds.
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

// Two panels meet at the piped perimeter. The fill pushes out in the
// middle; shallow ridges run inward from the compressed corners.
function throwPillow(m,x,y,z,rot,width,height,cloth){
  const phase=m.random()*5
  const edge=(s,t,face)=>{
    const a=s*2-1,b=t*2-1
    const corners=Math.max(0,(1-a*a)*(1-b*b))
    const bulge=Math.pow(corners,.41)
    const crease=.012*Math.sin(18*a+3*b+phase)*Math.pow(Math.abs(b),5)
                +.008*Math.cos(5*a-24*b+phase)*Math.pow(Math.abs(a),6)
    const u=width*.5*a*(.923+.077*b*b)+.014*a*b
    const v=height*.5*b*(.89+.11*a*a)+.011*Math.sin(6*a+phase)*b*b
    return [u,v,face*bulge*(.119+crease)+.014*b*b+.018*a*b]
  }
  m.group(x,y,z,[.22,rot,rot*.48],()=>{
    for(const face of [1,-1]){
      m.sheet(20,19,(s,t)=>edge(s,t,face),cloth,(s,t)=>[s*width,t*height])
    }
    welt(m,20,19,{fn:edge},cloth)
  })
}

function wool(m){
  const cloth=finish('cloth',[.5,.544,.504],2.42,.08)
  const selvedge=finish('cloth',[.78,.711,.603],2.48,.09)
  // Follow the chaise top, the soft front radius, then the hanging edge.
  const fold=(s,t,lift=0)=>{
    const phase=s*29.1+t*1.3+1.17*Math.sin(s*7.82+t*.67)
    const pleat=.018*Math.sin(phase)+.01*Math.cos(9*s+t*2)+.005*Math.sin(2.4*phase)
    const drape=t*1.248
    const theta=Math.max(0,Math.min(Math.PI/2,(drape-.77)/.114))
    const down=Math.max(0,drape-.77-Math.PI*.057)
    const rise=.032+pleat+lift
    const x=2.152+(s-.5)*.704+.06*Math.sin(5.45*t+1.7*s)
    const y=.367+(.114+rise)*Math.cos(theta)-down
    const z=22.577-Math.min(.77,drape)-(.114+rise)*Math.sin(theta)-down*down*.198
    return [x,y,z]
  }
  m.sheet(55,56,(s,t)=>fold(s,t),cloth,(s,t)=>[s*.707,t*1.352])
  for(const offset of [.927,.942]){
    m.sheet(54,1,(s,t)=>fold(s,offset+t*.007,.002),selvedge)
  }
  for(let j=0;j<48;j++){
    const p=fold((j+.5)/48,1)
    const q=[p[0]+.012*m.random(),.027,p[2]-.06-.047*m.random()]
    m.pipe(p,q,.0025,selvedge,.0015,4)
  }
}
export function textiles(m,k){
  for(const [x,y,z,rot,w,h,tint] of [
    [1.981,.737,23.122,.193,.584,.552,k.moss],
    [2.382,.666,22.996,-.13,.626,.414,k.sand],
    [3.943,.709,23.097,.09,.513,.491,k.russet],
    [4.557,.741,23.056,-.227,.582,.593,k.flax]
  ]){
    throwPillow(m,x,y,z,rot,w,h,tint)
  }
  wool(m)
}
