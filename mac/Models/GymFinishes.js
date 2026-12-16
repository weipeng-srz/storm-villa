import {finish} from '../Scene/interiorModel.js'

// The alloy colours are neutral under cool daylight. The different gloss
// levels separate brushed stainless sleeves, painted tubes and the grips.
const t={
  slate:finish('rock','3c4247',.77,.17),
  plaster:finish('stone','c2baae',.49,.055),
  trim:finish('wood','6a4d39',.76,.27),
  oak:finish('wood','aa8561',.64,.32),
  ash:finish('wood','755643',.79,.24),
  smoked:finish('wood','463934',.95,.22),
  floor:finish('floor','655d55',1,.17),
  stone:finish('stone','968477',.51,.24),
  // Powder coating reflects at its enamel surface. Use conductive metal
  // only on bare rails and polished parts with actual metal highlights.
  black:finish('porcelain','232931',1,.087),
  powder:finish('porcelain','424c55',1,.046),
  raw:finish('metal','93999d',1,.41),
  inox:finish('metal','b9bdbe',1,.74),
  chrome:finish('metal','d5d4d2',1,.91),
  bronze:finish('metal','926a43',1,.68),
  tyre:finish('paper','141719',1,.17),
  rubber:finish('paper','32363a',1,.42),
  runner:finish('rug','40464c',3.1,.23),
  grip:finish('cloth','2c2c2c',2.73,.17),
  saddle:finish('cloth','252628',3.2,.48),
  leather:finish('cloth','714c38',2.58,.45),
  welt:finish('cloth','ac8458',1,.42),
  canvas:finish('cloth','8c7c69',2.46,.15),
  towel:finish('rug','e4ddcc',3.25,.12),
  towelStripe:finish('rug','746e65',2.76,.28),
  accent:finish('porcelain','a8422b',1,.41),
  sprint:finish('porcelain','d98530',1,.63),
  shadow:finish('metal','131416',1,.32),
  screen:finish('porcelain','0b131c',1,.88),
  sky:finish('lit','86ced4',1,.05,.52),
  display:finish('lit','d9e9e7',1,.04,.48),
  ember:finish('lit','ff9b43',1,.08,.55),
  diode:finish('lit','ffd696',1,.02,.95),
  mirror:{...finish('metal','d5dbe0',1,.98),id:19}
}
export default t
export const pi=Math.PI
export const tau=Math.PI*2
export function tube(m,a,b,r,mat=t.black,n=16){
  m.pipe(a,b,r,mat,r,n)
}
// A disc lying in the XY plane, axis Z.
export function drum(m,x,y,z,r,d,mat,n=32){
  tube(m,[x,y,z-d/2],[x,y,z+d/2],r,mat,n)
}
export function bolt(m,x,y,z,s=1,r=.009,mat=t.inox){
  drum(m,x,y,z+s*.0009,r,.0029,mat,14)
  drum(m,x,y,z+s*.0026,r*.56,.0008,t.shadow,6)
}
export function torus(m,x,y,z,r,d,mat,motion=0,steps=34,cross=7){
  m.group(x,y,z,motion,()=>{
    // Joinery.sheet winds along dP/ds x dP/dt, which points into the tube;
    // reverse the winding and normals so they face away from the tube axis.
    const from=flipStart(m)
    m.sheet(steps,cross,(s,t)=>{
      const a=s*tau,b=t*tau,R=r+Math.cos(b)*d
      return [R*Math.sin(a),R*Math.cos(a),Math.sin(b)*d]
    },mat)
    flipEnd(m,from)
  })
}
// Reverse winding and normals for everything recorded since flipStart().
// Positions, UVs, vertex order and index/face counts stay untouched; only
// the in-triangle index order and the sign of the normals change.
function flipStart(m){return [m.xyz.length/3,m.indices.length]}
function flipEnd(m,[v,i]){
  for(let k=v*3;k<m.norm.length;k++)m.norm[k]=-m.norm[k]
  for(let k=i;k<m.indices.length;k+=3){
    const swap=m.indices[k+1];m.indices[k+1]=m.indices[k+2];m.indices[k+2]=swap
  }
}
// Joinery.sheet() winds triangles along dP/ds x dP/dt. Cloth, mats, leaves
// and saddles whose outward side faces the other way use this wrapper.
export function outwardSheet(m,cols,rows,position,mat,uv){
  const from=flipStart(m)
  m.sheet(cols,rows,position,mat,uv)
  flipEnd(m,from)
}
// Same for a lathed profile whose normals point into the solid.
export function outwardTurn(m,x,y,z,profile,mat,segments=32,sx=1,sz=1){
  const from=flipStart(m)
  m.turn(x,y,z,profile,mat,segments,sx,sz)
  flipEnd(m,from)
}
// Numeric inscriptions are physical enamel segments on the devices.
const digits=['abcdef','bc','abged','abgcd','fgbc','afgcd','afgcde','abc','abcdefg','abfgcd']
export function seven(m,x,y,z,n,h,mat=t.display,thickness=.00086){
  const rows={a:[0,.456],b:[.248,.228],c:[.248,-.228],d:[0,-.456],e:[-.248,-.228],f:[-.248,.228],g:[0,0]}
  const str=String(n)
  for(let j=0;j<str.length;j++){
    const left=x+(j-(str.length-1)/2)*h*.731
    const digit=str[j]
    if(digit==='.'||digit===':'){
      for(const dy of digit==='.'?[-.44]:[-.19,.21])drum(m,left,y+dy*h,z,h*.049,thickness,mat,9)
      continue
    }
    for(const k of digits[Number(digit)]??''){
      const [dx,dy]=rows[k],horizontal=dx===0
      m.box(left+h*dx,y+h*dy,z,h*(horizontal?.418:.066),h*(horizontal?.066:.365),thickness,mat)
    }
  }
}
