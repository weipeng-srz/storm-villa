import { ground, inPool, upper, lower, poolLength } from './layout.js'

export const fieldSpan=9
export const sources=6350

export function seeded(seed=83247) {
  return ()=> ((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
}

// Only horizontal surfaces exposed to the storm can receive a splash.
// This is smaller than the walkable footprint, which includes covered areas.
export function contactHeight(x,z) {
  if (inPool(x,z)) return 0
  if (x<.19 || x>14.82 || z< -10.02 || z>17.135) return null
  if (z>upper.end && (x<.39 || x>12.03)) return null
  if (z>upper.start && z<=upper.end && (x<.96 || x>9.64)) return null
  if (z>0 && z<=poolLength && x>13.17) return null
  if (z>poolLength && z<=upper.start && x>13.96) return null
  if (z>=lower.start && z<lower.end && (x<4.045 || x>7.04)) return null
  if (z>lower.end && z< -2.54 && x<4.05) return null
  return ground(x,z)
}

// Every periodic copy of a falling drop must be able to wander by the same
// amount. Reject displacements near treads, coping and obstacles.
// Eight probes enclose the whole disk used by the shader.
function safeSpread(x,z,y,pool,max){
  for(const r of [.053,.026,.012]){
    if(max<r)continue
    let valid=true
    for(let i=-1;i<=1 && valid;i++)for(let k=-1;k<=1;k++){
      if(!i && !k)continue
      const u=x+i*r,v=z+k*r
      if(inPool(u,v)!==pool || contactHeight(u,v)!==y){valid=false;break}
    }
    if(valid)return r
  }
  return 0
}

// For a seed [x,z,phase,size] in the wave atlas, each of its repeated
// copies in the world has exactly the same phase and size. Carpet density
// no longer depends on how many frames have been rendered.
export function contactAtlas() {
  const random=seeded(83247)
  const spread=new Map()
  const events=[],waves=[]
  for(let i=0;i<sources;i++){
    const s=random(),q=random(),phase=random(),size=random()
    let radius=.053
    // The entrance court extends beyond z=-9 m, into a second negative tile.
    for(let j=-1;j<2;j++)for(let k=-2;k<2;k++){
      const u=s+j,v=q+k
      // Max packet radius plus wander stays below .35 m. Draw overlapping neighbours through
      // the edges of the periodic map so rings cannot break at a seam.
      if(u>-.041 && u<1.041 && v>-.041 && v<1.041)waves.push(u,v,phase,size)
      const x=u*fieldSpan,z=v*fieldSpan
      const y=contactHeight(x,z)
      if(y===null) continue
      const inWater=inPool(x,z)
      if(radius>0)radius=safeSpread(x,z,y,inWater,radius)
      events.push(x,y,z,phase,size)
    }
    spread.set(phase,radius)
  }
  return {waves,events,spread}
}


// Intermittent roof run-off. A few low spots along the edge collect water
// and release small groups of heavier drops. A site shares a release clock
// and the members within that group have slightly different fall times.
export function eaveSites(){
  const random=seeded(3412),data=[]
  function roof(x0,z0,x1,z1,y){
    const count=Math.ceil(Math.hypot(x1-x0,z1-z0)*1.13)
    for(let i=0;i<count;i++){
      const f=(i+.07+.86*random())/count
      const x=x0+f*(x1-x0),z=z0+f*(z1-z0),phase=random()
      const level=(x>13.2 && z>9.09) ? .197 : (x>13.2 && z>=0 && z<=9.09) ? .52 :
        (x>7.06 && z< -2.91 && z> -4.99) ? 1.01 : ground(x,z)
      const drops=3+Math.floor(5*random())
      for(let n=0;n<drops;n++){
        const delay=n*(.032+.014*random())
        data.push(x,y,z,phase,level,delay,.73+.66*random(),random())
      }
    }
  }
  roof(.46,17.151,11.92,17.151,7.25)
  roof(.27,-10.026,14.67,-10.026,4.046)
  roof(14.87,-9.95,14.87,18.705,3.97)
  // Upper drops land on the broad ledge below rather than passing
  // through its stone coping all the way to the understory.
  const lip=data.length
  roof(14.88,-9.6,14.88,18.705,7.45)
  for(let i=lip;i<data.length;i+=8)data[i+4]=4.44
  return data
}
