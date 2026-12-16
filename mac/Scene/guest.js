import { finish } from './interiorModel.js'
import { tubChair,pillow,readingChair } from './salonSeating.js'
import { c,curtains,rug,cabinetry,vessel,cup,stack,branch,mounting } from './socialWingObjects.js'

const plume=finish('cloth','ede6d9',1.93,.16),ash=finish('cloth','788681',1.72,.16)
const bronze=finish('metal','986844',1,.69)
const celadon=finish('porcelain','547269',1,.44)
// The bedside and credenza lamps carry fabric shades; the credenza shade is
// a lit shade finish so the light belongs to a real emitter rather than a
// plain cloth shell.
const pineShade=finish('shade','3b504a',1,.16)
const artistBoard=(id)=>({...c.pulp,id:7,intensity:id})

// The two procedural print families have different native proportions.
// Crop the print once, then cut the segments at the actual frame spacing.
export function printUV(series,w,h,{index=0,count=1,pitch=w}={}){
  const width=w+pitch*(count-1)
  const ratio=width/h/(series>2.5?1/1.24:1.57)
  const sx=Math.min(1,ratio),sy=Math.min(1,1/ratio)
  const y=Math.min(.56,1-.5*sy)
  return (u,v)=>[.5+sx*((index*pitch+u*w)/width-.5),y+sy*(v-.5)]
}
export function picture(m,x,y,z,w,h,variant=0,standOff=.04,section){
  // Recessed hanging rails run all the way back to the wall or headboard.
  for(const sign of [-1,1]){
    m.box(x,y+sign*h*.31,z-.011-standOff*.5,w*.83,.067,standOff+.002,c.smoked)
  }
  m.box(x,y,z,w+.049,h+.049,.024,c.wenge,.006)
  m.box(x,y,z+.014,w+.023,h+.023,.005,c.brass)
  m.box(x,y,z+.018,w,h,.008,c.linen)
  m.sheet(1,1,(u,v)=>[x+(u-.5)*(w-.067),y+(v-.5)*(h-.063),z+.024],artistBoard(variant),
    printUV(variant,w-.067,h-.063,section))
}

function guestBed(m){
  // The perimeter is a quarter cylinder along each falling edge of the
  // coverlet. Beyond it the cloth hangs freely with narrow gathered folds.
  const beach=finish('cloth','609997',1.4,.14)
  const drop=(d,start,r=.092)=>{
    const t=Math.max(0,d-start),a=Math.min(Math.PI/2,t/r)
    return [Math.min(start,d)+r*Math.sin(a),Math.max(0,t-r*Math.PI/2)+r*(1-Math.cos(a))]
  }
  const surface=(s,t,lift=0)=>{
    const ax=2*s-1,sx=Math.sign(ax),z=1.969*t-1.844
    const [x,fall]=drop(Math.abs(ax)*1.439,.996)
    const [along,end]=drop(z,-.385)
    const down=Math.max(end,fall)
    const creases=.009*Math.sin(24.8*s+14*t)+.004*Math.sin(42*s-14*t+1.2)+.003*Math.sin(73*t-28*s)
    const tuck=.031*Math.exp(-((t-.08)**2)/.005)
    const twist=.014*Math.sin(22*t+12*ax+.25)+.009*Math.cos(37*t+2*s)
    const flow=twist+lift
    return [sx*(x+Math.min(1,fall*6)*flow),.651+creases+tuck-down+lift*(1.-Math.min(1,9*down)),along+Math.min(1,end*6)*flow]
  }
  // Bedside oak and upholstered plinth.
  m.box(0,.017,-1.492,1.833,.028,1.941,c.smoked,.006)
  m.box(0,.135,-1.492,1.978,.213,2.043,c.wenge,.052,0,2)
  m.box(0,.281,-1.506,2.037,.222,2.152,c.flax,.091,0,3)
  m.box(0,.471,-1.498,2.018,.287,2.106,plume,.113,0,4)
  m.sheet(84,63,(s,t)=>surface(s,t),plume,(s,t)=>[s*2.87,t*1.85])
  m.sheet(84,12,(s,t)=>surface(s,.047+.108*t,.019+.016*Math.sin(t*Math.PI)),c.linen)
  m.sheet(84,13,(s,t)=>surface(s,.613+t*.245,.013+.009*Math.cos(56*s+4*t)),beach,(s,t)=>[s*2.85,t*.602])
  for(const t0 of [.622,.832])m.sheet(84,2,(s,t)=>surface(s,t0+t*.006,.024),plume)
  for(const sign of [-1,1]){
    pillow(m,sign*.475,.846,-2.331,.894,.566,plume,.018*sign,-.227,.035*sign,.128)
    pillow(m,sign*.46,.782,-2.171,.892,.467,c.linen,.055*sign,-.382,.011,.109)
    pillow(m,sign*.313,.771,-1.982,.573,.38,sign<0?c.pine:ash,-.069*sign,-.268,.06*sign,.11)
  }
  m.box(0,1.205,-2.686,3.943,2.39,.091,c.walnut,.026,0,2)
  for(let i=-18;i<=18;i++){
    const height=1.68+.51*Math.cos(.113*i)**2
    m.box(.101*i,.5*height+.042,-2.626,.094,height,.107,i%3===0?c.wenge:c.walnut,.013,0,2)
  }
  m.box(0,.841,-2.533,2.647,1.02,.11,ash,.055,0,3)
  for(const x of [-1.12,-.601,.0,.601,1.12]){
    m.box(x,.844,-2.472,.006,.93,.005,c.pine)
  }
  m.box(0,1.348,-2.53,2.651,.024,.053,c.brass,.007)
  for(let i=-1;i<2;i++)picture(m,i*.563,1.965,-2.535,.467,.712,.467,.026,{index:i+1,count:3,pitch:.563})
}
// Suspended linen and hand-thrown ceramic bedside lights.
function lantern(m,x,z,lights){
  mounting(m,x,1.215,z)
  m.pipe([x,1.299,z],[x,1.41,z],.018,bronze,.017,16)
  m.turn(x,1.155,z,[[.062,.0],[.114,.009],[.147,.041],[.128,.166],[.071,.223],[.026,.235]],c.pearl,42)
  for(const [y,r]of [[1.169,.12],[1.326,.125]]){
    m.turn(x,y,z,[[r,0],[r+.002,.005],[r,.009]],bronze,34)
  }
  m.ball(x,1.174,z,.064,.045,.064,c.light)
  // Glow ball inside the pearl lantern shade.
  lights.push([x,1.164,z,.858*1.58,0,.148])
}
function credenza(m,x,z){
  m.group(x,0,z,Math.PI,()=>{
    for(const u of [-1.317,1.318]){
      m.box(u,.385,0,.059,.773,.575,c.walnut,.011)
      m.box(u,.041,0,.062,.087,.58,c.brass,.009)
    }
    m.box(.0,.71,.0,3.004,.124,.628,c.walnut,.017,0,2)
    m.box(.0,.785,.0,3.081,.028,.632,c.oyster,.008)
    picture(m,.05,1.782,-.419,1.921,1.092,5)
    stack(m,-.872,.801,.0,3,.34)
    vessel(m,-1.248,.801,.0,.118,.308,celadon,2)
    branch(m,-1.248,1.091,.0,.56,9,true)
    cup(m,.61,.801,.042,celadon,true)
    m.box(.928,.813,-.137,.216,.027,.161,c.flax,.012)
    m.pipe([1.24,.797,.026],[1.24,.818,.026],.104,c.wenge)
    m.pipe([1.24,.814,.026],[1.24,1.168,.026],.019,c.brass)
    m.turn(1.24,1.093,.026,[[.185,0],[.187,.036],[.171,.081],[.122,.137],[.052,.161],[0,.171]],pineShade,34)
    m.ball(1.24,1.097,.026,.083,.041,.083,c.light)
  })
}
export function guestRoom(m,lights){
  for(const sign of [-1,1])curtains(m,sign,3.561,.686,ash)
  rug(m,17.977,-1.85,3.48,3.366,finish('rug','988974',1,.12))
  // Local bed origin puts the actual foot at z=-1.01.
  m.group(17.966,.012,-.772,0,()=>guestBed(m))
  for(const [x,z]of [[16.456,-3.09],[19.524,-3.09]]){
    cabinetry(m,x,z,.62,.47,.534,1,c.walnut,2)
    m.box(x,.548,z,.633,.027,.485,c.travertine,.008)
    lantern(m,x,z,lights)
  }
  stack(m,16.441,.563,-3.13,2,.27)
  vessel(m,19.485,.563,-3.149,.086,.174,c.celadon)
  for(const x of [17.34,18.61]){
    m.box(x,.188,-.603,.068,.355,.325,c.walnut,.012)
    m.box(x,.064,-.603,.08,.111,.34,c.bronze,.015)
  }
  m.box(17.977,.334,-.603,1.625,.084,.43,c.wenge,.029)
  m.box(17.977,.426,-.603,1.629,.13,.437,c.moss,.061,0,3)
  m.group(21.266,0,-2.464,-Math.PI/2,()=>{
    cabinetry(m,0,0,2.161,.572,2.712,4,c.walnut,1)
    for(let i=-1;i<=1;i++){
      m.box(.548*i,1.413,.296,.016,.712,.032,bronze,.006)
    }
  })
  credenza(m,18.879,3.189)
  m.group(18.657,0,2.365,Math.PI,()=>{
    readingChair(m,0,0,0,c.flax)
    // This chair stands on bare stone. Fit brass ferrules and felt pads
    // to the four raked legs at the height of the missing 3 cm rug.
    for(const x of [-.341,.341])for(const z of [-.358,.308]){
      m.turn(x,0,z,[[0,0],[.026,0],[.026,.006],[0,.006]],c.matte,20)
      m.turn(x,0,z,[[0,.005],[.028,.005],[.029,.012],[.03,.048],[.026,.052],[0,.052]],bronze,20)
    }
  })
  tubChair(m,16.734,1.954,2.365,c.pine,.444,0)
  // Brass picture light grazing the triptych from the headboard crest.
  for(const u of [-.62,.62])m.pipe([17.977+u,2.416,-3.4],[17.977+u,2.47,-3.2],.012,c.brass,.012,10)
  m.box(17.977,2.475,-3.17,1.92,.03,.062,c.bronze,.008)
  m.box(17.977,2.455,-3.17,1.78,.012,.038,c.light,.004)
  lights.push([17.639,1.119,3.163,.74*1.58,0,.148],
    [17.977,2.438,-3.17,.53*1.58,1,.06])
}
