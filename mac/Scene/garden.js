import { upper } from './layout.js'
import { Bed, leaf, plantKey, randSource } from './floraMesh.js'
import { wildMaterial } from './floraLight.js'
import { Plant } from './floraPlants.js'
import { Flowering } from './floraBlooms.js'

const {banana,fern,glossy,lance,blade,split,grass}=leaf
const understory=[fern,fern,glossy,banana,split,lance,glossy]
const border=[fern,grass,lance,fern,blade,glossy,grass]
const jungle=[split,banana,fern,banana,glossy,split,blade,banana]

export function garden(parent,U){
  const bed=new Bed(parent,wildMaterial(),U.lamps?.value??[])
  const specimen=(...p)=>new Plant(bed,...p)
  const bloom=(...p)=>new Flowering(bed,...p)
  const palm=(x,y,z,h,...shape)=>specimen(x,y,z,h).palm(...shape)

  // The central part of the trough is shaded by closely packed crowns.
  // Small irregular clumps break up the hard seam between soil and stone.
  function soil(x,z,u,v,y){
    const seed=randSource(plantKey(x,y,z))
    const w=u-x,d=v-z
    bed.root(x+w*.5,y,z+d*.5,w+d)
    bed.patch(Math.ceil(w*9),Math.ceil(d*9),(s,t)=>{
      const edge=Math.min(.09,s*w,(1-s)*w,t*d,(1-t)*d)/.09
      const bumps=seed()*.029
      const ao=.21+seed()*.24+.12*(1-edge)
      bed.point(x+w*s,y+.007+bumps*edge,z+d*t,s,t,leaf.soil,.44,.66,ao)
    })
  }
  function row(x,z,u,v,y,n,h,species=understory,spread=.81,detail=1){
    const rng=randSource(plantKey(x,y,z))
    let k
    for(let i=0;i<n;i++){
      const f=(i+.21+rng()*.51)/n
      const px=x+f*(u-x)+rng()*.171-.086,pz=z+f*(v-z)+rng()*.194-.097
      const size=h*(.567+rng()*.66)
      // Neighbouring offsets share species like natural running rhizomes.
      if(!i||rng()>.251)k=species[Math.floor(rng()*species.length)]
      const count=(k===grass?18:k===blade?13:9)+Math.floor(rng()*6.)
      specimen(px,y,pz,size).tuft(k,count,spread,detail)
    }
  }

  // Low and high windward palms form two irregular groups, leaving an
  // open view along the surf from inside the pool and from the upper deck.
  palm(-4.42,-5.82,-8.19,10.97,1.43,.25,3.14,7)
  palm(-5.46,-7.41,-3.6,8.47,1.02,.46,2.42,5)
  palm(-9.6,-10.1,.63,7.36,1.18,.19,2.6,2)
  palm(-10.28,-10.4,5.17,7.92,-.99,.34,2.75,2)
  palm(-11.08,-10.58,8.67,9.28,1.07,1.53,2.74)
  palm(-7.3,-7.76,10.73,8.99,-1.15,.22,2.28,2)
  palm(-3.62,-3.52,16.44,9.65,-.72,-.36,2.69,5)
  palm(-4.84,-4.14,20.19,11.33,.83,-.49,2.77,3)
  row(-1.39,-12.4,-1.2,-3.41,-.79,19,2.31,jungle,.78,0)
  row(-.33,-11.13,-.37,-5.26,1.10,13,.93)
  row(-1.2,-3.1,-1.31,.58,-1.66,9,1.39)
  row(-1.66,.16,-6.37,9.14,-3.62,19,2.54,jungle,.89,0)
  row(-3.9,8.9,-2.85,14.92,-1.07,12,1.86,jungle,.88,0)
  row(-1.83,12.01,-1.11,18.4,1.36,10,2.62,jungle,.93,0)
  specimen(-1.68,-.29,-3.73,2.674).fan()
  bloom(-.56,1.13,-7.73,.991).heliconia(1.39)
  bed.finish('Windward cliff palms')

  // Keep the rear grove beyond both rows of inhabited rooms.
  palm(-3.99,-.37,-14.82,5.33,.46,-.66,2.02,2)
  palm(-3.58,-.42,-18.62,8.21,.213,.81,2.43,2)
  for(const [x,z,h,dx,dz,len] of [[2.3,-25.4,7.62,-.34,.27,2.1],[8.18,-24.61,9.23,1.13,-.34,2.89],
    [12.2,-26.48,10.63,-.53,.16,2.52],[15.29,-25.11,8.28,-.69,.61,2.53],
    [21.41,-25.94,9.88,1.1,.43,2.68],[27.84,-16.81,8.17,.3,.79,2.51],
    [29.33,-11.13,9.38,.92,-.49,2.63],[28.27,-4.23,8.26,.18,.51,2.31],
    [27.98,4.33,11.06,.71,.19,2.92],[29.19,13.41,10.33,-.31,-.45,2.61]]){
    palm(x,-.23,z,h,dx,dz,len)
  }
  bed.finish('Palms behind the villa')

  // The left trough stays low to preserve the view over the court.
  soil(.026,-4.862,3.93,-2.676,1.18)
  soil(7.16,-4.87,15.22,-3.003,1.01)
  row(.05,-3.12,3.81,-3.17,1.162,12,.586)
  row(.01,-2.772,3.96,-2.79,1.172,18,.366,border)
  row(.12,-4.31,3.77,-4.33,1.16,10,.46,border,.86,0)
  row(.18,-4.653,3.76,-4.647,1.173,17,.341,[fern,grass,grass,lance],.86)
  row(.25,-3.759,3.74,-3.643,1.172,14,.407,[fern,lance,glossy],.92)
  bloom(1.154,1.171,-4.29,.45).flamingo(-1.39,3)
  bloom(3.07,1.176,-2.916,.535).flamingo(1.37,3)
  row(7.28,-3.71,14.94,-3.65,.992,21,1.248,jungle)
  row(7.13,-3.121,15.21,-3.112,1.008,24,.509,border)
  row(7.31,-4.51,15.12,-4.511,.996,18,.682,understory,.83,0)
  specimen(12.84,.989,-4.011,1.78).fan()
  bloom(11.109,.986,-3.947,2.364).frangipani()
  bloom(8.907,1.009,-3.347,1.19).heliconia(.329)
  bloom(12.081,.998,-3.201,.819).flamingo(1.734,5)
  bloom(14.671,1.002,-4.492,.936).flamingo(-1.61,3)
  row(1.52,-10.86,5.53,-10.83,4.718,11,.67,understory)
  bed.finish('Court planters')

  // Grouping fruiting palms with ferns and fan palms gives an open
  // mid-storey. Hedges and flowers follow the low step lights.
  soil(13.278,.105,15.261,8.99,.52)
  soil(10.68,9.15,12.89,13.42,.127)
  soil(13.005,9.16,15.473,18.51,.197)
  for(const [x,z,h,dx,dz,len] of [[14.31,1.491,6.82,-.883,.118,1.96],
    [14.19,4.153,5.534,-1.051,-.308,1.804],[13.89,7.62,6.416,.163,.342,1.867],
    [13.57,10.88,8.4,.46,-.231,1.942],[13.46,14.33,8.67,-.017,.28,2.012]]){
    palm(x,z>9?.165:.42,z,h,dx,dz,len,5)
  }
  row(14.112,.32,14.176,8.87,.49,18,1.603,jungle,.694)
  row(13.53,.234,13.529,8.811,.508,19,.733,border)
  row(13.77,9.1,13.622,17.19,.18,15,2.46,jungle,.76,0)
  row(11.365,9.85,11.47,13.19,.11,8,1.96,jungle,.731,0)
  row(10.849,9.32,12.678,9.445,.119,7,.611,border)
  row(12.49,9.31,12.39,13.19,.117,9,.862,border)
  row(14.83,9.36,14.81,18.23,.193,18,1.02,understory,.668)
  bloom(12.438,.121,10.82,1.31).heliconia(.94)
  bloom(11.754,.121,9.618,.884).flamingo(-1.641,3)
  bloom(14.582,.192,12.867,1.042).flamingo(.221,5)
  bloom(14.278,.188,16.146,1.408).heliconia(-.823)
  specimen(14.221,.477,2.681,2.124).fan()
  bloom(14.356,.49,5.77,2.618).frangipani()
  bloom(13.753,.512,.977,.994).heliconia(1.06)
  bloom(13.436,.511,3.91,.841).flamingo(3.14,4)
  bloom(13.784,.516,6.598,1.061).heliconia(1.851)
  bloom(13.543,.512,7.895,.795).flamingo(3.64,4)
  bed.finish('Tropical courtyard')

  row(.18,13.58,.13,18.17,3.95,11,.861)
  row(12.43,13.7,12.44,18.14,4.03,8,1.104)
  for(let i=0;i<upper.n;i++){
    const z=upper.start+(i+.5)*(upper.end-upper.start)/upper.n
    const y=(i+1)*upper.rise/upper.n+.142
    for(const x of [.46,10.1]){
      const rng=randSource(plantKey(x,y,z)),k=understory[Math.floor(rng()*understory.length)]
      specimen(x,y,z,(x<1?.51:.71)+.5*rng()).tuft(k,10)
    }
  }
  for(const z of [9.45,10.48,11.48,12.47,13.30]){
    const y=Math.ceil(upper.n*(z-upper.start)/(upper.end-upper.start))*upper.rise/upper.n+.302
    for(const x of [1.65,9.01]){
      const rng=randSource(plantKey(x,y,z))
      specimen(x,y,z,.54+.115*rng()).tuft(rng()<.5?fern:glossy,15)
    }
  }
  // Arch over the verge only. The centre of each tread remains walkable.
  specimen(8.93,.83,9.51,1.993).tuft(banana,16,1.04,2)
  specimen(8.76,1.52,10.41,1.529).tuft(split,12,1.027,2)
  specimen(8.94,2.401,11.55,1.266).tuft(fern,15,1.036,2)
  specimen(1.62,1.66,10.5,1.186).tuft(banana,15,1.05,2)
  specimen(1.6,2.4,11.57,.883).tuft(fern,14,1.02,2)
  bloom(1.603,1.102,9.929,.769).flamingo(.34)
  bloom(8.904,2.912,12.319,.872).heliconia(1.39)
  bloom(12.317,4.029,15.365,1.055).flamingo(3.68,5)
  bloom(.212,3.972,16.735,.913).flamingo(-.49,3)
  bed.finish('Terrace stair garden')
  return bed.meshes
}
