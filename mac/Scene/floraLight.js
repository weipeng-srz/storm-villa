// The native exporter classifies foliage by its skin or habit attributes.
// Supply a shared empty slot so THREE.Mesh skips its default material.
const foliage = Object.freeze({})
export function wildMaterial(){
  return foliage
}

// Sky range inside a bed, evaluated once at export time. The bed's foliage
// is voxelised at leaf scale; a vertex sees the sky that is not occupied in
// its upward column and in the four diagonal sky cones. The imbalance of
// those cones points toward the open side of the cluster, so the upper,
// outward-facing leaves stay brighter than the folded ones below them.
// The result scales the baked exposure byte (dye.w): it multiplies the real
// sun/sky and lamp response at render time, and because it is baked it does
// not drift or shimmer when the wind moves the leaves.
const SKY_CELL=.30
const SKY_MAX_CELLS=1500000
const clamp01=v=>v<0?0:v>1?1:v

export function canopySky(xyz,normals,skin,skip=16){
  const n=normals.length/3|0
  if(n<64||xyz.length!==n*3||skin.length!==n*4)return 0
  let x0=1e9,y0=1e9,z0=1e9,x1=-1e9,y1=-1e9,z1=-1e9,count=0
  for(let i=0;i<n;i++){
    if(skin[i*4]===skip)continue
    const x=xyz[i*3],y=xyz[i*3+1],z=xyz[i*3+2]
    if(!Number.isFinite(x+y+z))continue
    if(x<x0)x0=x;if(x>x1)x1=x
    if(y<y0)y0=y;if(y>y1)y1=y
    if(z<z0)z0=z;if(z>z1)z1=z
    count++
  }
  if(count<48)return 0
  const h=SKY_CELL
  const nx=Math.max(7,Math.ceil((x1-x0)/h)+7)
  const ny=Math.max(5,Math.ceil((y1-y0)/h)+5)
  const nz=Math.max(7,Math.ceil((z1-z0)/h)+7)
  if(nx*ny*nz>SKY_MAX_CELLS)return 0
  // Empty padding on every side keeps the cone lookups in range.
  const ox=x0-3*h,oy=y0-h,oz=z0-3*h
  const occ=new Uint8Array(nx*ny*nz)
  const index=(x,y,z)=>(z*ny+y)*nx+x
  const cx=new Int32Array(n),cy=new Int32Array(n),cz=new Int32Array(n)
  for(let i=0;i<n;i++){
    if(skin[i*4]===skip)continue
    if(!Number.isFinite(normals[i*3]+normals[i*3+1]+normals[i*3+2]))continue
    const a=Math.floor((xyz[i*3]-ox)/h)
    const b=Math.floor((xyz[i*3+1]-oy)/h)
    const c=Math.floor((xyz[i*3+2]-oz)/h)
    if(a<3||a>=nx-3||b<1||b>=ny-4||c<3||c>=nz-3)continue
    cx[i]=a;cy[i]=b;cz[i]=c
    occ[index(a,b,c)]=1
  }
  let changed=0
  for(let i=0;i<n;i++){
    const kind=skin[i*4]
    if(kind===skip)continue
    let a=cx[i],b=cy[i],c=cz[i]
    if(a<3)continue
    // Occupied cells in the column above this vertex.
    let up=0
    for(let j=1;j<=4;j++)up+=occ[index(a,b+j,c)]
    up*=.25
    // Four diagonal cones at roughly 45 degrees, three cells each.
    let px=0,nx2=0,pz=0,nz2=0
    for(let j=1;j<=3;j++){
      px+=occ[index(a+j,b+j,c)]
      nx2+=occ[index(a-j,b+j,c)]
      pz+=occ[index(a,b+j,c+j)]
      nz2+=occ[index(a,b+j,c-j)]
    }
    px/=3;nx2/=3;pz/=3;nz2/=3
    const open=clamp01(1-(.56*up+.11*(px+nx2+pz+nz2)))
    // Open side of the cluster: the cones with fewer blockers pull the
    // sky vector that way; the column above contributes the vertical part.
    let dx=nx2-px,dy=.32+.68*(1-up),dz=nz2-pz
    const dl=Math.hypot(dx,dy,dz)||1
    dx/=dl;dy/=dl;dz/=dl
    const facing=normals[i*3]*dx+normals[i*3+1]*dy+normals[i*3+2]*dz
    const bias=clamp01(.5+.5*facing)
    const sky=clamp01(.10+open*(.58+.42*bias))
    const ao=skin[i*4+3]/255
    const next=Math.round(clamp01(ao*(.54+.58*sky))*255)
    if(next!==skin[i*4+3]){skin[i*4+3]=next;changed++}
  }
  return changed
}
