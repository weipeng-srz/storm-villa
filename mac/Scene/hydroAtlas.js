import { ground, inPool, upper, lower, poolLength } from './layout.js'

export const fieldSpan=9
export const sources=6350

export function seeded(seed=83247) {
  return ()=> ((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
}

// Reference storm for the baked roof outlets and the drains they feed. It
// matches the default wind in Player.swift (strength 0.92, 25.54 degrees).
// Rain.metal integrates the same ::rainEave formula with the live wind.
const wind={x:.902,y:-.431,strength:.92}

// Only horizontal surfaces exposed to the storm can receive a splash.
// This is smaller than the walkable footprint, which includes covered areas.
export function contactHeight(x,z) {
  if (inPool(x,z)) return 0
  // The gym light well between the upper lounge and the gym is open to the
  // sky: its raised planted bed, the trim gutter under the gym eave and the
  // gravel pan all catch rain. Heights follow the built top surfaces
  // (GymGarden.courtyard); the strip below the gym roof stays sheltered.
  if (z>18.84 && z<25.98 && x>=12.90 && x<=14.86) {
    if (x>=14.83) return z<25.90 ? 4.54 : 4.44
    if (x>=14.57) return 4.44
    if (z>=19.07 && z<=25.69 && x<=14.50) return 4.64
    if (z>=19.02 && z<=25.72 && x<=14.56) return 4.61
    return 4.44
  }
  if (x<.19 || x>14.82 || z< -10.02 || z>17.135) return null
  if (z>upper.end && (x<.39 || x>12.03)) return null
  if (z>upper.start && z<=upper.end && (x<.96 || x>9.64)) return null
  if (z>0 && z<=poolLength && x>13.17) return null
  if (z>poolLength && z<=upper.start && x>13.96) return null
  // The upper rain-court eave projects 1.76 m over the court; its return
  // 47 cm beyond the lower flashing shelters x in [4.06,14.82] back to
  // z=-9.59. West of x=4.06 only the lower eave shades the paving.
  if (z< -9.59 && x>=4.06) return null
  if (z>=lower.start && z<lower.end && (x<4.045 || x>7.04)) return null
  if (z>lower.end && z< -2.54 && x<4.05) return null
  return ground(x,z)
}

// Real surface under a roof outlet's landing. The sunken east beds and the
// open gym light well are outside the walkable ground(), so a drop must look
// up the built top it actually meets instead of snapping to a stale level.
export function landingHeight(x,z) {
  if (z>18.84 && z<25.98) {
    if (x>=14.83 && x<=15.45) return 4.54
    if (x>=14.57 && x<14.83) return 4.44
    if (x>=12.90 && x<14.57) {
      if (z>=19.07 && z<=25.69 && x<=14.50) return 4.64
      if (z>=19.02 && z<=25.72 && x<=14.56) return 4.61
      return 4.44
    }
  }
  if (x>=12.90) {
    if (z< -4.98) return .96
    if (z< -2.91) return 1.01
    if (z< 0) return 0
    if (z< 9.07) return .52
    if (z< 18.675) return .197
    if (z< 18.72) return .291
  }
  return contactHeight(x,z) ?? ground(x,z)
}

// Ballistic landing of one roof drop (Rain.metal rainEave). The outlet is
// pushed 12 mm outward, the drip edge diverts the stream away from the face,
// and the crosswind bends the fall. `level` is the surface it breaks on.
export function eaveLanding(x,y,z,scatter,level) {
  const side=x>14.8 && z<26.05
  const street=z<0 || z>20
  const ox=side?-1:0,oz=side?0:(street?1:-1)
  let ax=.81*wind.strength*wind.x,az=.81*wind.strength*wind.y
  const push=Math.max(.052-(ax*ox+az*oz),0)
  ax+=ox*push;az+=oz*push
  const lx=ox*(.105+.047*scatter)+oz*.09*(scatter-.5)
  const lz=oz*(.105+.047*scatter)-ox*.09*(scatter-.5)
  const vy=-.19-.28*scatter
  const t=(vy+Math.sqrt(vy*vy+19.62*Math.max(.001,y-level)))/9.81
  return [x+ox*.012+lx*t+.5*ax*t*t,z+oz*.012+lz*t+.5*az*t*t]
}

// Drain slots share the predicted drip lines. The north channel steps out
// with the eaves: west of x=4.06 the lower flashing feeds a drain at
// z=-9.90; the upper rain-court eave feeds a second at z=-9.38. The terrace
// eave drains at z=16.93. Masonry.channels, architecture's slot drains and
// Paving.metal all use these centres.
function drainLine(x,y,z,level) {
  const a=eaveLanding(x,y,z,0,level),b=eaveLanding(x,y,z,1,level)
  return Math.round((a[1]+b[1])*500)/1000
}
export const drains={
  courtLower:drainLine(2,4.046,-10.026,.96),
  courtUpper:drainLine(8,7.53,-9.564,.96),
  terrace:drainLine(6,7.25,17.151,3.7),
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
    // The entrance court extends beyond z=-9 m, into a second negative tile;
    // the gym light well reaches into the third positive tile.
    for(let j=-1;j<2;j++)for(let k=-2;k<3;k++){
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
// Each drop's level is the real surface under its predicted landing, so no
// drip stops in mid-air and no drip under an overhang is fed by rain.
export function eaveSites(){
  const random=seeded(3412),data=[]
  function surface(x,y,z,scatter){
    let level=y-.5
    for(let k=0;k<4;k++){
      const [lx,lz]=eaveLanding(x,y,z,scatter,level)
      level=landingHeight(lx,lz)
    }
    return level
  }
  function roof(x0,z0,x1,z1,y){
    const count=Math.ceil(Math.hypot(x1-x0,z1-z0)*1.13)
    for(let i=0;i<count;i++){
      const f=(i+.07+.86*random())/count
      const x=x0+f*(x1-x0),z=z0+f*(z1-z0),phase=random()
      const drops=3+Math.floor(5*random())
      for(let n=0;n<drops;n++){
        const delay=n*(.032+.014*random())
        const size=.73+.66*random(),scatter=random()
        data.push(x,y,z,phase,surface(x,y,z,scatter),delay,size,scatter)
      }
    }
  }
  // Terrace eave above the viewing deck.
  roof(.46,17.151,11.92,17.151,7.25)
  // Entrance court: only the exposed west end of the lower flashing drips.
  // The rest is under the upper rain-court eave and receives no rain; its
  // landing would drift 20 cm further under that overhang.
  roof(.27,-10.026,3.80,-10.026,4.046)
  // Upper rain-court eave, 47 cm beyond the lower flashing. The last outlet
  // stops 20 cm short of the corner so the east-wing classifier stays
  // unambiguous; the corner drips belong to the upper east eave.
  roof(4.06,-9.564,14.70,-9.564,7.53)
  // East wing: lower and upper flashing, then the gym's west and south eaves.
  roof(14.87,-9.95,14.87,18.705,3.97)
  roof(14.88,-9.6,14.88,18.705,7.45)
  roof(14.93,19.05,14.93,25.95,7.52)
  roof(15.55,26.165,23.45,26.165,7.45)
  return data
}
