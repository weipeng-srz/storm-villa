import {BufferGeometry,Float32BufferAttribute,Uint8BufferAttribute,Uint16BufferAttribute,Mesh} from 'three'
import {clamp} from '../Scene/floraMesh.js'
import {bank,poolLength} from '../Scene/layout.js'

const {cos,sin,round,max,hypot,exp,floor}=Math
const ease=x=>clamp(x)**2*(3-2*clamp(x))
const byte=v=>round(clamp(v)*255)

// Horizontal distance from the overflow lip. The headland recedes again
// under the return of the high stair, on the other side of the basin.
export const bluff=z=>clamp(z,0,poolLength)*(1-ease((z-poolLength)/5.7))
export function shoulder(d,z){
  const over=bluff(z)
  const x=-.17-bank*over-d
  const ridge=.73*sin(1.65*z+.66*d)+.22*cos(2.71*d-1.23*z)+.19*sin(5.3*d+2.7*z)
  const high=1.13*ease((-z-1.2)/5)+2.84*ease((z-9)/5.62)
  const bed=-.86+high-.324*over-.91*d-.122*max(0,d-5.3)**2
  const y=bed+(.15+.59*ease(d*.48))*ridge-11*ease((-z-16)/5.4)-9*ease((z-18)/5.6)
  return [x,y,z,0]
}

// Rounded rock benches and eroded gullies on the bluff face. The uplift is
// exactly zero where the low shore shrubs root, and only rises downslope, so
// every planted root stays embedded in the terrain instead of floating on a
// sculpted ledge. It breaks the regular shoulder grid into readable strata.
export function bench(d,z){
  const rise=ease((d-2.85)/2.6)
  const strata=.58+.4*sin(2.68*d+1.19*z+.4)+.28*sin(5.42*d-.81*z+1.3)
    +.2*sin(9.3*d+2.1*z)+.14*sin(14.7*d-2.6*z)
  const gully=.52*max(0,sin(1.83*z+.74*d+1.4)-.42)**1.4
  const terraces=.82*max(0,sin(2.37*d-.57*z)-.55)**1.2
  const ripple=.34*sin(9.7*d+5.3*z+.8)+.26*sin(4.6*d-8.9*z+1.1)
  return rise*(.28*clamp(strata)+.48*gully+.72*terraces+.17*ripple+.12)
}

// Terrain-derived habitat for the coastal planting. Salt spray falls off
// with distance below the lip and rises on the exposed headland; wind
// exposure follows steep seaward-facing faces and crests; understory
// moisture pools in concave hollows and the sheltered return of the stair.
export function habitat(d,z){
  const e=.32
  const [x,y]=shoulder(d,z)
  const yd=shoulder(d+e,z)[1],y0=shoulder(max(0,d-e),z)[1]
  const yz=shoulder(d,z+e)[1],yz0=shoulder(d,z-e)[1]
  const dd=(yd-y0)/(2*e),dz=(yz-yz0)/(2*e)
  const slope=hypot(dd,dz)
  const curvature=(yd+y0-2*y)/(e*e)+(yz+yz0-2*y)/(e*e)
  const over=bluff(z)
  // Sea salt carried on the onshore wind: heavy at the lip and the
  // headland, thinner below the lee of the high stair.
  const salt=clamp(exp(-d/2.35)*(.55+.45*clamp(over/5.6))+.24*clamp((-z-11)/6)-.16*clamp((z-10)/5)*clamp((4-d)/3))
  // Windward faces and the upper crest are scoured; the hollow behind the
  // stair return is sheltered.
  const wind=clamp(.18+.46*clamp(slope/1.1)*exp(-d/9)+.34*exp(-d/3.0)
    -.4*clamp((z-9.5)/4.5)*clamp((7-d)/3))
  // Root-zone moisture: concave hollows, low benches and the shaded return
  // hold water; steep convex rock drains quickly.
  const moisture=clamp(.46+.34*clamp(-curvature*.85)+.23*clamp((y+2.6)/4.6)
    +.28*clamp((d-3)/7)-.27*clamp(slope-.82)-.12*salt)
  // Crown width contracts under salt and wind, expands in sheltered wet
  // hollows; age follows moisture and shelter; spacing opens on steep faces.
  const crown=clamp(1.27-.56*salt-.25*wind+.22*moisture,.5,1.44)
  const age=clamp(.4+.42*moisture+.2*(1-salt)+.08*(1-wind),.24,.96)
  const spacing=clamp(.82+.5*slope+.4*salt-.24*moisture,.62,1.68)
  return {x,y,z,d,salt,wind,slope,moisture,crown,age,spacing}
}

// Species are chosen by habitat rather than a single hedge mix. `sun` is the
// typical exposure of the site (near-coast or understory) and `palette`
// restricts the choices to species that make sense at that elevation.
const species=[
  // name, salt, wind, slope, moisture, lee, dry, crown, age, spacing, leaf
  {name:'sea grape',salt:1.25,wind:.5,slope:.55,moisture:-.35,lee:-.2,dry:.2,crown:.84,age:-.06,spacing:.9,leaf:'glossy'},
  {name:'naupaka',salt:.9,wind:.78,slope:.1,moisture:-.3,lee:-.12,dry:.3,crown:.72,age:-.12,spacing:1.1,leaf:'lance'},
  {name:'beach almond',salt:.3,wind:.16,slope:.45,moisture:.62,lee:.3,dry:.05,crown:1.2,age:.12,spacing:1.05,leaf:'glossy'},
  {name:'sea hibiscus',salt:.2,wind:.1,slope:.12,moisture:.7,lee:.22,dry:.02,crown:1.12,age:.16,spacing:1.14,leaf:'glossy'},
  {name:'milkwood',salt:.02,wind:0,slope:-.15,moisture:.9,lee:.75,dry:.0,crown:1.3,age:.22,spacing:1.32,leaf:'lance'},
]
export const coastSpecies=species
const hash=(x,z,salt)=>{
  const v=sin(x*12.9898+z*78.233+salt*37.719)*43758.5453
  return v-floor(v)
}
// Map a habitat sample to a tree/shrub species and its local traits.
// The same habitat point always yields the same species: both viewpoints see
// the same individual trees.
export function speciesFor(h,{near}={}){
  if(near===undefined)near=h.d<3.2
  let best=null,score=-Infinity
  for(let i=0;i<species.length;i++){
    const s=species[i]
    // Salt and wind specialists dominate the near cliff, sheltered broadleaf
    // species become more likely downslope and in damp hollows.
    let q=s.salt*h.salt+s.wind*h.wind+(s.slope??0)*clamp(h.slope-.5)
      +(s.moisture??0)*h.moisture+(s.lee??0)*(1-h.wind)+(s.dry??0)*(1-h.moisture)
      +(s.leaf==='glossy'?.05:.03)-.32*(near?0:1)*(s.salt>.45?1:0)
    q+=(hash(h.x,h.z,17.3)-.5)*.34
    if(q>score){score=q;best=s}
  }
  const jitter=.87+.26*hash(h.x,h.z,53.1)
  return {...best,
    crown:clamp(h.crown*best.crown*jitter,.46,1.5),
    age:clamp(h.age+best.age+(hash(h.x,h.z,91.7)-.5)*.12,.2,.97),
    spacing:clamp(h.spacing*best.spacing*(.86+.28*hash(h.x,h.z,7.9)),.55,1.8),
    score}
}

// The terrain is continuous beneath the planted bluff. The former opaque
// crown shells are absent even in reflection and shadow rays.
export function cliff(scene,material){
  const xyz=[],habit=[],motion=[],indices=[]
  const across=84,along=218
  for(let j=0;j<=along;j++)for(let i=0;i<=across;i++){
    const d=14*i/across,z=46*j/along-22
    const [x,y0]=shoulder(d,z)
    // Sculpt the exposed rock below the shore planting without changing the
    // planting surface (shoulder) or the vertex/index topology.
    const y=y0+bench(d,z)
    xyz.push(x,y,z)
    // Keep kind=0: the bluff remains the family-5 ground branch. Habitat
    // variation is carried in seed/ao so adjacent strata don't share a shade.
    const h=habitat(d,z)
    const seed=h.salt*.55+h.moisture*.45
    habit.push(0,byte(seed),byte(clamp(.28+h.moisture*.44+.18*(1-h.wind))),0)
    motion.push(0,0)
    if(i===across||j===along)continue
    const a=j*(across+1)+i,b=a+across+1
    indices.push(a,a+1,b,b,a+1,b+1)
  }
  const g=new BufferGeometry()
  g.setAttribute('position',new Float32BufferAttribute(xyz,3))
  g.setAttribute('habit',new Uint8BufferAttribute(habit,4,true))
  g.setAttribute('motion',new Uint16BufferAttribute(motion,2,true))
  g.setIndex(indices)
  g.computeVertexNormals()
  g.computeBoundingSphere()
  g.boundingSphere.radius+=.62
  const m=new Mesh(g,material)
  m.name='Windward escarpment · exposed rock'
  scene.add(m)
  return m
}
