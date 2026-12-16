import {
  materials as k, bookcase, books, curtains, strip, flowers, fluting, lamp, lantern,
  leafSpray, painting, palm, porcelain, rug
} from './salonObjects.js'
import { kingBed, readingChair, sofa, tubChair } from './salonSeating.js'

function consoleTable(m,x,z,width,depth,height=.769,drawers=4){
  m.group(x,0,z,0,()=>{
    m.box(0,.066,0,width-.154,.128,depth-.097,k.dark)
    m.box(0,(height+.068)*.5,0,width-.025,height-.132,depth-.045,k.walnut,.012)
    m.box(0,height-.026,0,width,.052,depth,k.limestone,.008)
    const w=(width-.062)/drawers
    for(let i=0;i<drawers;i++){
      const u=(i+.5-.5*drawers)*w
      m.box(u,(height+.072)*.5,depth*.5-.009,w-.008,height-.226,.031,k.teak,.005)
      m.box(u,height-.148,depth*.5+.019,.173,.013,.036,k.champagne,.003)
    }
  })
}
function sideTable(m,x,z,height,r=.244){
  // Rugs in these rooms have their finishing sheet at .029 and the mat body
  // top at .024; sink the base 2 mm into the sheet so it neither floats nor
  // shares a coplanar face with the rug.
  // profile heights grow by 2 mm so the top still meets the slab at the
  // original height while the foot sinks into the rug sheet
  m.turn(x,.027,z,[[0,0],[r*.77,0],[r*.848,.025],[r*.879,height-.089],[r*.79,height-.069],[0,height-.069]],k.marble,32)
  m.turn(x,height-.043,z,[[0,0],[r,0],[r,.036],[r-.009,.043],[0,.043]],k.limestone,36)
}

function teaCup(m,x,y,z,scale=1){
  const curve=a=>a.map(([r,h])=>[r*scale,h*scale])
  m.turn(x,y,z,curve([[0,0],[.05,0],[.08,.008],[.074,.013],[.044,.006],[0,.006]]),k.blackware,20)
  m.turn(x,y,z,curve([[0,.006],[.024,.006],[.027,.012],[.044,.024],[.049,.072],[.043,.072],[.04,.033],[0,.021]]),k.vessel,26)
  m.turn(x,y,z,curve([[0,.056],[.047,.056]]),k.dark,20)
}
function teaTray(m,x,y,z){
  m.group(x,y,z,.08,()=>{
    m.box(0,.019,0,.772,.037,.442,k.walnut,.016,0,2)
    for(const side of [-1,1]){
      m.box(side*.368,.044,0,.026,.027,.433,k.teak,.006)
      m.box(0,.044,.203*side,.736,.027,.025,k.teak,.006)
    }
    for(let i=0;i<14;i++)m.box((i-6.5)*.046,.041,0,.041,.009,.35,k.teak)
    m.group(-.105,.046,-.041,.396,()=>{
      m.turn(0,0,0,[[0,0],[.069,0],[.078,.012],[.112,.041],[.128,.084],[.114,.141],[.084,.165],[0,.166]],k.blackware,36)
      m.turn(0,.166,0,[[0,0],[.081,0],[.087,.011],[.059,.022],[.021,.027],[.014,.052],[0,.053]],k.bronze,28)
      m.path([[-.119,.104,0],[-.142,.196,0],[-.092,.285,0],[0,.311,0],[.097,.282,0],[.146,.204,0],[.113,.108,0]],.009,k.teak,false,20,8)
      m.pipe([.073,.062,.042],[.161,.132,.084],.044,k.blackware,.028)
      m.pipe([.161,.132,.084],[.171,.183,.091],.028,k.blackware,.021)
    })
    teaCup(m,.127,.046,.104,1.016)
    teaCup(m,.239,.046,-.083,.972)
  })
}

export function teaRoom(m){
  curtains(m,.53,6.04,-11.36,3.01)
  rug(m,3.248,-13.112,4.23,2.521,[.688,.649,.561])
  bookcase(m,.767,-13.19,2.633,Math.PI/2,3)
  readingChair(m,2.173,-13.559,.419)
  readingChair(m,4.516,-13.693,-.432,k.oat)
  sideTable(m,3.315,-13.175,.536,.287)
  lamp(m,3.315,-13.175,.536,1.116,1)
  // Keep the canopy inside the pot's collision footprint [5.23,5.92]x
  // [-12.61,-11.92]: no leaf enters the aisle or reaches the curtain.
  palm(m,5.571,-12.266,1.31,[.329,.337,.334,.332])
  // A low tasting table between two barrel-backed chairs. A ceramic lantern
  // and an illuminated niche frame the mountain print along the rear wall.
  rug(m,3.155,-18.126,4.793,2.365,[.641,.618,.541])
  tubChair(m,1.851,-18.115,1.527,k.flax)
  tubChair(m,4.396,-18.116,-1.529,k.oat)
  // The tasting-table legs rest 2 mm into the rug sheet (.029) instead of
  // sharing its plane; the rug body top is .024, so nothing floats or sinks
  // through the floor.
  for(const x of [2.568,3.709])m.box(x,.311,-18.105,.139,.568,.785,k.walnut,.031)
  m.box(3.14,.521,-18.105,1.498,.083,.621,k.dark,.029)
  m.box(3.14,.607,-18.105,1.588,.126,1.041,k.teak,.043,0,2)
  teaTray(m,3.192,.671,-18.055)
  porcelain(m,2.652,.671,-18.258,.099,k.celadon,1)
  flowers(m,2.652,.914,-18.258,.593)
  lantern(m,3.14,1.98,-18.105,.422)
  consoleTable(m,3.264,-19.774,5.035,.426,.753,6)
  fluting(m,3.276,1.809,-20.056,5.252,2.132,.068)
  painting(m,3.14,1.802,-20.004,2.43,1.217,1)
  for(const [x,s] of [[1.168,.133],[1.448,.108],[4.997,.155]]){
    porcelain(m,x,.754,-19.781,s,s<.121?k.celadon:k.vessel,s>.12?1:0)
  }
  books(m,4.364,.754,-19.774,3,.367)
  porcelain(m,5.378,.754,-19.749,.134,k.blackware)
  leafSpray(m,5.378,.985,-19.749,.418,13,3)
  m.box(3.26,2.761,-19.947,4.96,.09,.151,strip(2.753),.005)
  painting(m,5.998,1.577,-18.228,1.222,1.527,4,-Math.PI/2)
  // Shallow hand-turned bowls displayed as a clustered bronze wall relief.
  m.group(.546,1.583,-17.913,Math.PI/2,()=>{
    for(const [u,h,r] of [[-.547,.19,.34],[.104,-.138,.305],[.507,.231,.192],[-.386,-.359,.15]]){
      m.group(u,h,.018,[Math.PI/2,0,0],()=>{
        m.turn(0,0,0,[[0,-.02],[r*.38,-.02],[r,.035],[r,.051],[r*.913,.053],[r*.49,.024],[0,.017]],k.pewter,40)
        for(let i=0;i<3;i++){
          const radius=(.58+i*.108)*r
          m.turn(0,0,0,[[radius-.006,.023],[radius,.043+i*.006],[radius+.007,.023]],k.champagne,40)
        }
      })
    }
  })
}

function frontSet(m){
  rug(m,12.833,-13.161,4.923,2.866,[.747,.706,.611])
  sofa(m,12.598,-14.001,3.071)
  for(const [x,type,light] of [[10.745,1,1.133],[14.445,0,1.175]]){
    sideTable(m,x,-14.02,.559,.252)
    lamp(m,x,-14.02,.559,light,type)
  }
  m.box(12.534,.153,-12.59,1.863,.249,.611,k.dark,.041)
  m.box(12.54,.341,-12.59,2.289,.169,.821,k.marble,.031,0,2)
  books(m,11.832,.427,-12.58,3,.373)
  porcelain(m,12.697,.427,-12.65,.154,k.vessel)
  leafSpray(m,12.697,.659,-12.65,.519,13,1)
  porcelain(m,12.285,.427,-12.609,.156,k.blackware,2)
  teaCup(m,13.13,.427,-12.467,1.187)
  tubChair(m,14.757,-12.557,-2.192,k.leather,.429)
  painting(m,15.494,1.808,-13.782,1.21,1.589,2,-Math.PI/2)
  // Slim entry console on the left, outside the sliding door's travel.
  m.group(6.756,0,-13.261,Math.PI/2,()=>{
    consoleTable(m,0,0,2.113,.531,.756,3)
    painting(m,0,1.764,-.326,1.296,1.133,5)
  })
  lamp(m,6.81,-13.16,.756,1.305)
  books(m,6.776,.757,-12.585,3,.283)
  porcelain(m,6.779,.757,-13.938,.142,k.celadon,1)
}

export function reception(m){
  curtains(m,6.39,15.53,-11.36,3.01)
  frontSet(m)
  // Back-lit stone, brushed metal and a single long walnut credenza.
  bookcase(m,8.375,-19.76,1.429,0,2)
  for(let i=0;i<5;i++){
    m.box(9.538+i*.901,1.76,-20.033,.895,2.248,.093,k.basalt,.007)
  }
  fluting(m,14.552,1.756,-20.051,1.891,2.254)
  consoleTable(m,12.054,-19.789,5.892,.461,.711,7)
  m.box(12.042,2.819,-19.952,5.887,.087,.174,strip(2.791),.005)
  painting(m,11.401,1.831,-19.94,2.711,1.486)
  lamp(m,13.83,-19.72,.711,1.259)
  porcelain(m,9.614,.712,-19.746,.148,k.vessel)
  flowers(m,9.614,.977,-19.746,1.046)
  porcelain(m,10.074,.711,-19.754,.12,k.blackware,2)
  books(m,12.897,.712,-19.787,3,.414)
  porcelain(m,14.527,.712,-19.772,.134,k.celadon,1)
  // Canopy stays within the corner footprint [14.66,15.41]x[-18.27,-17.52].
  palm(m,15.039,-17.917,1.439,[.367,.359,.385,.341])
  rug(m,10.868,-18.041,5.464,2.391,[.519,.5,.442])
  tubChair(m,8.969,-17.981,1.293,k.leather,.461)
  tubChair(m,12.701,-18.001,-1.281,k.flax,.467)
  m.turn(10.784,.027,-18.093,[[0,0],[.364,0],[.382,.041],[.217,.214],[.276,.343],[0,.347]],k.walnut,36,1.681,.874)
  m.turn(10.784,.357,-18.093,[[0,0],[.392,0],[.438,.029],[.438,.067],[.426,.079],[0,.079]],k.limestone,48,1.918,1)
  teaTray(m,10.795,.437,-18.088)
  for(const i of [-1,0,1]){
    lantern(m,10.78+.604*i,1.959+.118*Math.abs(i),-18.075,.242,3.01,true)
  }
  m.group(6.847,0,-18.488,Math.PI/2,()=>{
    consoleTable(m,0,0,2.484,.603,.914,4)
    m.box(0,1.481,-.281,2.464,1.199,.069,k.basalt,.008)
    for(const y of [1.517,2.084])m.box(0,y,-.084,2.468,.057,.372,strip(y-.011),.006)
    for(let i=0;i<6;i++){
      const px=-.89+i*.171
      porcelain(m,px,1.546,-.024,.072,i%2?k.vessel:k.blackware,2)
    }
    for(let i=0;i<3;i++){
      porcelain(m,.4+i*.178,1.546,-.09,.094,i%2?k.blackware:k.celadon,1)
    }
    teaTray(m,-.314,.915,.016)
    porcelain(m,.788,.915,.03,.143,k.blackware)
    leafSpray(m,.788,1.148,.03,.32,10,2)
  })
}

function headboard(m){
  rug(m,9.61,-18.341,5.18,3.368,[.808,.76,.689])
  fluting(m,9.61,1.481,-20.053,6.099,2.883,.079)
  m.box(9.61,1.446,-19.959,3.909,2.794,.089,k.limestone,.015)
  m.box(9.61,.734,-19.902,6.061,1.358,.103,k.walnut,.024)
  m.box(9.61,1.423,-19.904,6.068,.063,.136,strip(1.431),.009)
  for(let i=0;i<8;i++)m.box(8.314+i*.37,.858,-19.819,.366,.942,.117,k.flax,.053,0,2)
  painting(m,9.61,2.132,-19.877,2.496,1.021,3)
  for(const x of [7.71,11.51]){
    consoleTable(m,x,-19.378,.803,.664,.547,1)
    lamp(m,x,-19.35,.547,1.072)
  }
  books(m,7.527,.548,-19.14,2,.21)
  teaCup(m,11.702,.548,-19.154,.944)
}

function writingDesk(m){
  const x=13.639,z=-12.307
  for(const side of [-1,1]){
    const u=x+side*1.033
    m.box(u,.353,z,.078,.702,.568,k.teak,.016)
    // The pewter sleeve reaches the floor (bottom 0); the teak foot starts
    // 2 mm higher inside it, so their bottom faces no longer coincide.
    m.box(u,.029,z,.117,.058,.604,k.pewter,.012)
  }
  m.box(x,.738,z,2.356,.078,.656,k.teak,.022,0,2)
  m.box(x,.656,z,2.126,.105,.536,k.walnut,.014)
  for(const s of [-1,1])m.box(x+s*.527,.651,z-.274,1.042,.09,.027,k.teak,.006)
  m.box(x,.784,z,.934,.014,.487,k.leather,.006)
  lamp(m,14.47,-12.30,.778,1.204,3)
  books(m,12.802,.779,-12.286,3,.338)
  m.group(x-.039,.793,z-.022,-.126,()=>{
    for(const s of [-1,1]){
      m.box(s*.126,.011,0,.249,.022,.313,k.flax,.004,[0,0,s*.025])
      m.box(s*.126,.026,0,.247,.007,.309,k.paper,.003,[0,0,s*.025])
    }
    m.pipe([.114,.037,-.111],[.196,.037,.076],.006,k.pewter,.006,9)
  })
  m.group(13.612,0,-13.002,-.078,()=>{
    for(const s of [-1,1])for(const v of [-1,1]){
      m.pipe([s*.254,.006,v*.234],[s*.212,.411,v*.188],.016,k.walnut,.033)
    }
    m.box(0,.412,0,.567,.074,.499,k.walnut,.034)
    m.box(0,.484,0,.542,.099,.49,k.leather,.046,0,2)
    for(const s of [-1,1])m.pipe([s*.221,.396,-.187],[s*.228,.954,-.235],.023,k.walnut)
    m.box(0,.796,-.224,.567,.359,.082,k.teak,.039,[-.124,0,0],2)
    m.box(0,.797,-.18,.517,.318,.075,k.leather,.036,[-.124,0,0],2)
  })
}

export function bedroom(m){
  curtains(m,6.28,15.53,-11.46,3.03)
  headboard(m)
  kingBed(m)
  // Wardrobe lies entirely to the rear of the landing opening.
  m.group(15.128,0,-18.567,-Math.PI/2,()=>{
    m.box(0,1.404,0,2.764,2.794,.619,k.dark,.023)
    m.box(0,2.773,.307,2.75,.086,.111,strip(2.752),.008)
    for(let i=0;i<4;i++){
      const u=(i-1.5)*.676
      m.box(u,1.412,.314,.668,2.622,.057,i===2?k.walnut:k.teak,.009)
      m.box(u+(i%2?-.265:.265),1.234,.365,.022,.672,.053,k.champagne,.007)
    }
  })
  // Canopy stays within the corner footprint [6.66,7.29]x[-12.58,-11.95],
  // clear of the left curtain (z <= -11.77).
  palm(m,6.975,-12.252,1.21,[.303,.303,.290,.316])
  rug(m,9.426,-13.577,3.684,2.132,[.613,.582,.501])
  sofa(m,8.975,-13.72,2.153,true)
  sideTable(m,10.75,-13.46,.493,.256)
  lamp(m,10.75,-13.46,.493,1.045,1)
  writingDesk(m)
  painting(m,6.329,1.711,-13.822,1.253,1.494,2,Math.PI/2)
  m.group(6.294,1.612,-17.639,Math.PI/2,()=>{
    for(const side of [-1,1]){
      const x=side*.434
      m.box(x,0,.042,.819,1.566,.066,k.walnut,.009)
      m.box(x,0,.089,.756,1.501,.036,k.umber,.009)
      for(let i=0;i<16;i++){
        const a=x+(i-7.5)*.045
        const peak=.52*Math.cos(3.739*a-.364)
        const h=.333+.225*Math.cos(4*a)
        m.box(a,peak*.632,.119,.027,h,.041,i%3?k.teak:k.champagne,.008)
      }
    }
  })
}
