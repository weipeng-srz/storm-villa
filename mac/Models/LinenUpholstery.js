import * as T from 'three'
import { kind } from '../Scene/interiorModel.js'

const {abs,sin,cos,exp,min,max}=Math
const smooth=x=>{const u=max(0,min(1,x));return u*u*(3-2*u)}
const bell=x=>exp(-x*x)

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

// A few cushions have settled more than their neighbours. Pressure on
// the upper centre displaces stuffing towards the flanks. Seat surfaces
// and the approach to each RestSeat remain exactly where they were.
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
    ['Rain lounge',3.344,121*21,.41,[23.06,1,[1.981,.72],[2.382,1.04],[3.943,.46],[4.557,1.1]]],
    ['Tea room',2.957,75*16,2.17],
    ['Court lounge',2.957,75*16,3.74,[-14,-1,[11.503,.75],[11.887,1],[13.22,.49],[13.698,.92]]],
    ['Sea suite',2.977,75*16,5.8,[-13.72,-1,[8.339,.58],[9.617,.92]]],
    ['海景餐厅',2.878,73*19,1.51],
    ['藏书室',2.878,73*19,3.52],
    ['花园客卧',2.878,73*19,5.04],
    ['海风画室',2.878,73*19,6.21],
    ['影音室',2.91,95*11,4.93]
  ]){
    const g=scene.getObjectByName(name).geometry,a=g.attributes
    const {position:p,detail,uv}=a
    const wing=top<2.95,lounge=top>3
    const drape=curtain(wing,top,phase)
    const forms=sofa?.slice(2).map(([x,w])=>[x,cushion(x,sofa[0],sofa[1],w)])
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
        count++
      }else if(forms&&id===kind.cloth&&p.getY(i)>.537&&abs(z-sofa[0])<.72){
        for(const [cx,shift] of forms)if(abs(x-cx)<.344)displace(a,i,shift)
      }
    }
    if(count!==panels*2)throw Error(name+' · unexpected curtain mesh ('+count+' vertices)')
    if(name==='Tea room')clearPalm(a,-12.266)
    if(name==='Sea suite')clearPalm(a,-12.252)
    g.computeBoundingBox()
    g.computeBoundingSphere()
  }
}
