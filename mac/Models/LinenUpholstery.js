import * as T from 'three'
import { kind } from '../Scene/interiorModel.js'

const {abs,sin,cos,exp,min,max}=Math
const smooth=x=>{const u=max(0,min(1,x));return u*u*(3-2*u)}
const bell=x=>exp(-x*x)
const clamp=(x,lo=0,hi=1)=>max(lo,min(hi,x))

// Cloth vertices carry the material id, gloss and one spare channel (the
// third detail component, baked as fx.x). The material classes are encoded as
// agreed with House.metal:
//   leather  -> gloss>.315 selects the hide branch; gloss in .335-.46 carries
//               local wear (contact patches and convex edges), fx stays 0
//   linen    -> gloss .08-.20, fx is weave fineness 0..1 (the channel
//               LinenBed already uses for sheets)
//   velvet   -> gloss .27 and the VELVET sentinel in fx; House.metal gives it
//               a soft backlit rim instead of a woven crosshatch
export const VELVET=1.62
const shades=(tint,i,...rgb)=>{
  for(let k=0;k<3;k++)if(abs(tint.getComponent(i,k)-rgb[k]/255)>.004)return false
  return true
}

// Contact patches for leather upholstery. The anchors follow Rest.swift's
// sitting and writing positions, so the polish gathers where hands and backs
// actually touch instead of ageing every hide in the house evenly. Each row
// is [x,y,z, rx,ry,rz, use]: the ellipsoid is the contact patch and `use`
// how often that spot is taken. The pulled-back dining chair is the one in
// use; the far chairs against the table are barely worked in.
const leatherUse={
  'Rain lounge':[
    [1.287,.46,20.845,.58,.10,.58,1],[1.085,.68,20.61,.44,.40,.34,.9],
    [8.728,.48,22.785,.40,.10,.38,1],[8.728,.70,22.90,.36,.34,.28,.8],
    [9.75,.48,22.733,.40,.10,.38,.55],[9.75,.70,22.90,.36,.34,.28,.45],
    [10.763,.48,22.733,.40,.10,.38,.42],[10.763,.70,22.90,.36,.34,.28,.34],
    [8.737,.48,21.147,.40,.10,.38,.58],[8.737,.70,20.98,.36,.34,.28,.46],
    [9.75,.48,21.147,.40,.10,.38,.66],[9.75,.70,20.98,.36,.34,.28,.53],
    [10.763,.48,21.147,.40,.10,.38,.46],[10.763,.70,20.98,.36,.34,.28,.37]
  ],
  'Court lounge':[
    [14.73,.47,-12.58,.36,.10,.36,1],[15.09,.70,-12.32,.32,.32,.30,.85],
    [9.00,.47,-17.97,.36,.10,.36,1],[8.54,.70,-18.10,.32,.32,.30,.85]
  ],
  'Sea suite':[
    [13.612,.50,-13.002,.34,.10,.32,.7],[13.626,.78,-13.18,.34,.28,.22,.6],
    [13.64,.79,-12.38,.60,.08,.36,.72],
    // The leather foot-of-bed bench is sat on when dressing; without this
    // anchor it would stay at the untouched-hide gloss and lose its worn band.
    [9.61,.50,-17.173,1.10,.11,.32,.9]
  ]
}

// Convex edges (the rounded box bevels, piped rims and cushions' corners)
// catch the first wear. Curvature is measured from the surrounding ring;
// creases and flat panels score zero.
function convexity(g,leather){
  const {position:p,normal:n}=g.attributes,ix=g.index?.array
  if(!ix)return null
  const adj=new Map()
  const link=(u,v)=>{
    if(!leather[u])return
    const list=adj.get(u)
    if(list)list.push(v)
    else adj.set(u,[v])
  }
  for(let t=0;t<ix.length;t+=3){
    const u=ix[t],v=ix[t+1],w=ix[t+2]
    link(u,v);link(v,u);link(v,w);link(w,v);link(w,u);link(u,w)
  }
  const edge=new Float32Array(p.count)
  for(const [i,nb] of adj){
    const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
    let sx=0,sy=0,sz=0,ds=0
    for(const j of nb){
      const dx=p.getX(j)-x,dy=p.getY(j)-y,dz=p.getZ(j)-z
      sx+=dx;sy+=dy;sz+=dz;ds+=Math.hypot(dx,dy,dz)
    }
    const m=nb.length;ds/=m
    if(ds<1e-7)continue
    const curv=-2*(sx/m*n.getX(i)+sy/m*n.getY(i)+sz/m*n.getZ(i))/(ds*ds)
    edge[i]=smooth((curv-5)/16)
  }
  return edge
}

function wear(x,y,z,edge,anchors){
  let touch=0,use=0
  for(const [ax,ay,az,rx,ry,rz,w] of anchors){
    const d=((x-ax)/rx)**2+((y-ay)/ry)**2+((z-az)/rz)**2
    if(d>8)continue
    touch=max(touch,exp(-d))
    use=max(use,w*exp(-.55*d))
  }
  // A touched panel still shows a soft hand-polish; convex edges and the
  // contact patch itself take the brightest wear. The back and underside
  // of the same piece stay near the small base value.
  return clamp(use*(.22+.55*edge+.55*touch))
}

// Velvet: the screening-room recliners (not the wall panels, books or
// thermal curtains) and the moss/chestnut library chairs. The throw and the
// linen piping on the cinema seats stay woven, so both fabrics appear in the
// same room under one lamp.
function velvet(room,x,y,z,tint,i){
  if(room==='影音室'){
    if(!(x>16.8&&x<19.95&&z>-1.55&&z<.97&&y>.10&&y<1.25))return false
    return !shades(tint,i,0xe6,0xdb,0xc7)&&!shades(tint,i,0x88,0x69,0x52)&&
      !shades(tint,i,0x98,0x77,0x62)
  }
  if(room==='藏书室')return shades(tint,i,0x63,0x69,0x51)||shades(tint,i,0xa4,0x65,0x41)
  return false
}

// Classify the cloth on the room mesh before baking. Must run after the
// displacement pass so it sees the final vertices and their material data.
function finishCloth(g,folded,name){
  const {position:p,detail,tint}=g.attributes
  const leather=new Uint8Array(p.count)
  let hides=0
  for(let i=0;i<p.count;i++){
    if(detail.getX(i)===kind.cloth&&detail.getY(i)>.315){leather[i]=1;hides++}
  }
  const edge=hides?convexity(g,leather):null
  const use=leatherUse[name]||[]
  for(let i=0;i<p.count;i++){
    if(detail.getX(i)!==kind.cloth)continue
    const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
    if(leather[i]){
      // Gloss itself is the wear amount: the hide branch maps .33-.46 to a
      // polish that brightens contact patches and convex edges. fx stays 0
      // so the spare channel cannot be read as weave or velvet.
      const w=use.length?wear(x,y,z,edge?edge[i]:0,use):.22
      detail.setY(i,.335+.115*w)
      detail.setZ(i,0)
    }else if(velvet(name,x,y,z,tint,i)){
      detail.setY(i,.27)
      detail.setZ(i,VELVET)
    }else{
      // Curtains hang finer than heavy upholstery; both are woven linen.
      detail.setZ(i,folded[i]?.66:.46)
    }
  }
}

// One continuous displacement for the fabric, sewn-in edging and piping.
// Move their normals by the inverse transpose of the local deformation,
// keeping the original smoothed bevels and all other room normals intact.
function displace(a,i,field){
  const {position:p,normal:n}=a
  const x=p.getX(i),y=p.getY(i),z=p.getZ(i),h=.0001
  const d=field(x,y,z)
  if(d.lengthSq()<1e-16)return
  const u=field(x+h,y,z).sub(d).multiplyScalar(1/h)
  const v=field(x,y+h,z).sub(d).multiplyScalar(1/h)
  const w=field(x,y,z+h).sub(d).multiplyScalar(1/h)
  const matrix=new T.Matrix3().set(1+u.x,v.x,w.x,u.y,1+v.y,w.y,u.z,v.z,1+w.z)
  const normal=new T.Vector3().fromBufferAttribute(n,i).applyNormalMatrix(matrix.invert().transpose())
  p.setXYZ(i,x+d.x,y+d.y,z+d.z)
  n.setXYZ(i,normal.x,normal.y,normal.z)
}

// Curtains in the garden wing run along Z. The court and terrace curtains
// run along X. Keep the rail pinned while allowing each hem to unfurl.
function curtain(wing,top,phase){
  return (x,y,z)=>{
    const s=wing?z:x
    const drop=max(0,1-y/top)
    const bias=phase+drop*.83
    const sweep=sin(10.4*s+bias)+.42*cos(23.7*s-1.2*bias)
    const slack=drop*(.017*sweep+.014*sin(4.1*drop+phase))
    const fullness=drop*(.011*cos(16.2*s+phase)+.006*sin(41.3*s-bias))
    const fall=drop*drop*(.0043*sweep-.002)
    return new T.Vector3(wing?fullness:slack,fall,wing?slack:fullness)
  }
}

// The corner palms in salonRooms have enough clearance from the glass,
// but the folds of the curtain extend further into the room. Tilt only
// the fronds that enter that volume, pivoting the blade and its stalk as
// one rigid piece at the soil line. The pot stays on its original footprint.
function clearPalm(a,rootZ){
  const {position:p,normal:n,detail,tint}=a
  const folds=[],blades=[],point=new T.Vector3()
  for(let i=0;i<p.count;){
    const id=detail.getX(i)
    if(id!==kind.silk&&id!==kind.leaf){i++;continue}
    const start=i,box=new T.Box3()
    while(i<p.count&&detail.getX(i)===id)box.expandByPoint(point.fromBufferAttribute(p,i++))
    if(id===kind.silk)folds.push(box.expandByScalar(.018))
    else blades.push({box,start,end:i})
  }
  for(const {box,start,end} of blades){
    const fold=folds.find(f=>f.intersectsBox(box))
    if(!fold)continue
    const reach=fold.min.z-rootZ
    let tilt=0,inside=false
    for(let j=start;j<end;j++){
      const y=p.getY(j)-.414,z=p.getZ(j)-rootZ
      if(z<=reach)continue
      // A blade can begin beside the pleats and open over clear glass.
      // Only turn it up when its extended part enters the curtain width.
      if(p.getX(j)>=fold.min.x&&p.getX(j)<=fold.max.x)inside=true
      tilt=max(tilt,Math.atan2(z,y)-Math.asin(reach/Math.hypot(y,z)))
    }
    if(!inside||!tilt)continue
    // leafSpray emits the stem directly before its blade. The adjacent
    // soil disk also uses the paper finish but has a different tint.
    let first=start
    while(first>0&&detail.getX(first-1)===kind.paper&&tint.getX(first-1)===tint.getX(start-1))first--
    const c=cos(tilt),s=sin(tilt)
    for(let j=first;j<end;j++){
      const y=p.getY(j)-.414,z=p.getZ(j)-rootZ
      p.setXYZ(j,p.getX(j),.414+c*y+s*z,rootZ+c*z-s*y)
      n.setXYZ(j,n.getX(j),c*n.getY(j)+s*n.getZ(j),c*n.getZ(j)-s*n.getY(j))
    }
  }
}

// The throw pillows are what settles. Rest.swift's sofa seat is the anchor:
// the pillow behind that spot takes most of the weight, the others only sag
// in proportion to how near their seat is to it, so no sofa reads as uniformly
// aged. Pressure on the upper centre displaces stuffing towards the flanks;
// seat surfaces (y<.537) and the approach to every RestSeat stay where they
// were.
const restOnSofa={'Rain lounge':4.56,'Court lounge':12.58,'Sea suite':8.877}
const settled=(x,rest)=>{
  const d=x-rest
  return .3+.7*exp(-1.6*d*d)
}
function cushion(centre,front,direction,used){
  const bias=sin(4.17*centre)
  return (x,y,z)=>{
    const s=x-centre,t=y-.72
    const near=bell((z-front)/.286)
    const support=near*smooth((y-.537)/.376)*smooth((.344-abs(s))/.224)
    const hollow=bell((s+.044-.22*t)/.119)
    const pleat=bell((s-.098+.33*t)/.054)
    const loss=used*(.011+.036*hollow-.009*pleat)
    const fall=loss+.005*sin(19*s+4*t+centre)
    // The load in the hollow pulls a short diagonal fold out of one
    // shoulder. Warp the piped edge and both cloth faces together.
    const corner=near*smooth((y-.537)/.212)*smooth((.344-abs(s))/.176)
    const pull=s-(bias>0?.178:-.166)+(t-.158)*(.32-.52*bias)
    const gather=bell((t-.147-.032*bias)/.129)*(bell(pull/.053)-.52*bell((pull-.066)/.044))
    const ear=bell((abs(s)-.201)/.087)*sin(15*t+3*bias-4*s)
    const tension=corner*(.59+.41*used)
    return new T.Vector3(-.013*used*support+.004*tension*ear,
      -support*fall-tension*(.008*gather+.004*ear),
      direction*(support*(.67*loss-.017*pleat)+tension*(.011*gather-.006*ear)))
  }
}

export function upholstery(scene){
  for(const [name,top,panels,phase,sofa] of [
    // The four throw pillows; the sag weights come from RestSeat 5 at x=4.56.
    ['Rain lounge',3.344,121*21,.41,[23.06,1,[1.981],[2.382],[3.943],[4.557]]],
    ['Tea room',2.957,75*16,2.17],
    // RestSeat 6 sits in the middle of the court sofa (x=12.58).
    ['Court lounge',2.957,75*16,3.74,[-14,-1,[11.503],[11.887],[13.22],[13.698]]],
    // RestSeat 8 perches beside the left pillow of the sea-suite daybed.
    ['Sea suite',2.977,75*16,5.8,[-13.72,-1,[8.339],[9.617]]],
    ['海景餐厅',2.878,73*19,1.51],
    ['藏书室',2.878,73*19,3.52],
    ['花园客卧',2.878,73*19,5.04],
    ['海风画室',2.878,73*19,6.21],
    ['影音室',2.91,95*11,4.93]
  ]){
    const g=scene.getObjectByName(name).geometry,a=g.attributes
    const {position:p,detail,tint,uv}=a
    const wing=top<2.95,lounge=top>3
    const drape=curtain(wing,top,phase)
    const forms=sofa?.slice(2).map(([x])=>[x,cushion(x,sofa[0],sofa[1],settled(x,restOnSofa[name]))])
    const folded=new Uint8Array(p.count)
    let count=0
    for(let i=0;i<p.count;i++){
      const id=detail.getX(i)
      if(id!==kind.cloth&&id!==kind.silk)continue
      const x=p.getX(i),z=p.getZ(i)
      const fabric=wing?id===kind.cloth&&abs(x-15.755)<.074&&abs(z)>2.65:
        id===kind.silk&&(lounge?z<19:z>-11.8)
      if(fabric){
        displace(a,i,drape)
        if(!wing)uv.setXY(i,uv.getX(i)*(lounge?.485:2.13),uv.getY(i)*(lounge?.91:4.97))
        folded[i]=1
        count++
      }else if(forms&&id===kind.cloth&&p.getY(i)>.537&&abs(z-sofa[0])<.72){
        for(const [cx,shift] of forms)if(abs(x-cx)<.344)displace(a,i,shift)
      }
    }
    if(count!==panels*2)throw Error(name+' · unexpected curtain mesh ('+count+' vertices)')
    finishCloth(g,folded,name)
    if(name==='Tea room')clearPalm(a,-12.266)
    if(name==='Sea suite')clearPalm(a,-12.252)
    g.computeBoundingBox()
    g.computeBoundingSphere()
  }
}
