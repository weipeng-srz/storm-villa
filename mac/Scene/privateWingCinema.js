import {finish} from './interiorModel.js'
import {pi,tau,k,band,trim,candle,book,grasses,paint,fabric} from './privateWingCraft.js'

const fabricA=fabric('635f57'),fabricB=fabric('857967')
const pipeMat=fabric('b19a7e'),dark=fabric('373936'),charcoal=fabric('202222')
const cone=paint('242725'),screenCenter=18.665

function speaker(m,x,y,z,r){
  m.pipe([x,y,z-.001],[x,y,z-.025],r,k.titanium,r,32)
  m.pipe([x,y,z-.025],[x,y,z-.027],r*.871,cone,r*.871,30)
  m.group(x,y,z-.027,[pi/2,0,0],()=>{
    band(m,0,0,0,r*.88,.0024,k.nickel,30)
    m.turn(0,0,0,[[r*.18,.021],[r*.63,.011],[r*.71,.003],[r*.76,-.003],[r*.81,.001]],k.iron,28)
  })
  m.ball(x,y,z-.024,r*.305,r*.305,r*.15,k.titanium,0,12)
}

function screen(m,lights){
  const x=screenCenter
  // Absorber backing and asymmetrical veneered baffles along the front wall.
  m.box(18.75,1.479,3.573,5.43,2.945,.099,charcoal)
  for(let i=0;i<82;i++){
    const v=16.089+.0654*i
    m.box(v,1.462,3.49,.038,2.902,.071,k.umber)
  }
  m.box(x,1.572,3.425,3.914,1.977,.112,k.iron,.017)
  m.box(x,1.572,3.357,3.828,1.906,.039,k.titanium,.009)
  // Each side of the cinema canvas has a real rolled black border.
  m.sheet(1,1,(u,v)=>[x-1.873+u*3.746,.679+v*1.787,3.336],k.film)
  for(const y of [.568,2.568])m.box(x,y,3.465,3.79,.017,.037,k.glow)
  for(const side of [-1,1]){
    const cx=x+2.272*side
    m.box(cx,.057,3.333,.409,.113,.418,k.ebony,.018)
    m.box(cx,.745,3.346,.347,1.284,.385,k.iron,.02)
    for(const [y,r] of [[.404,.129],[.759,.127],[1.073,.082],[1.248,.041]])speaker(m,cx,y,3.154,r)
  }
  m.box(x,.284,3.338,3.923,.299,.431,k.ebony,.021)
  m.box(x,.446,3.333,3.96,.067,.45,k.ash,.016)
  for(let j=-2;j<=2;j++)m.box(x+.776*j,.286,3.125,.761,.287,.04,k.umber,.006)
  m.box(x,.127,3.261,3.825,.016,.027,k.glow)
  m.box(x,.521,3.214,1.61,.077,.137,k.iron,.028)
  for(let j=-3;j<=3;j++)m.box(x+j*.207,.517,3.144,.201,.055,.013,charcoal,.006)
  // Each screen halo strip carries a source: lower step strip, screen bottom
  // strip and the top strip above the bezel.
  lights.push([x,.54,3.42,.274*1.58,0,.06],
    [x,2.59,3.42,.274*1.58,0,.06],
    [x,.126,3.183,.38*1.58,0,.06])
}

function recliners(m){
  const cx=18.351,z=-.991
  m.box(cx,.087,z,2.96,.141,.908,k.ebony,.048)
  m.box(cx,.217,z,3.011,.218,1.009,fabricA,.056,0,2)
  for(let j=-1;j<=1;j++){
    const x=cx+j*.972
    m.box(x,.392,z+.088,.816,.18,.782,fabricB,.073,0,3)
    trim(m,x,.39,z+.088,.816,.781,.084,.0036,pipeMat)
    m.group(x,.756,z-.294,[-.179,0,0],()=>{
      m.box(0,-.078,0,.845,.698,.271,fabricA,.099,0,4)
      m.box(0,-.186,.071,.778,.246,.262,fabricB,.09,0,3)
      m.box(0,.313,-.002,.801,.245,.307,fabricA,.103,0,4)
      for(const side of [-1,1])m.box(side*.348,-.027,.073,.127,.493,.191,fabricB,.063,0,3)
      for(let r=0;r<4;r++)m.box((r-1.5)*.133,.069,.136,.132,.258,.031,fabricB,.015,0,2)
      for(const s of [-1,1]){
        const x1=s*.321
        m.path([[x1,.202,.094],[x1,.233,.151],[x1,.347,.158],[x1,.421,.099]],.003,pipeMat,false,11,5)
      }
    })
  }
  for(let j=0;j<4;j++){
    const x=cx+(j-1.5)*.971
    m.box(x,.437,z+.019,.139,.504,.968,fabricA,.052,0,2)
    m.box(x,.701,z+.034,.142,.062,.924,fabricB,.031,0,2)
    trim(m,x,.701,z+.034,.139,.922,.05,.002,k.linen)
    m.pipe([x,.702,z+.333],[x,.737,z+.333],.049,k.iron,.049,24)
    band(m,x,.735,z+.333,.047,.002,k.brass)
  }
  // Staggered individual footrests and a relaxed throw across the first seat.
  for(let j=-1;j<=1;j++){
    const x=cx+j*.718,z1=.262+(j===0?.112:0)
    m.box(x,.148,z1,.61,.274,1.024,k.ebony,.031)
    m.box(x,.286,z1,.661,.197,1.093,fabricB,.072,0,3)
    trim(m,x,.272,z1,.659,1.09,.069,.003,pipeMat)
  }
  const mat=fabric('886952')
  m.sheet(28,17,(s,t)=>{
    const y=.479+.021*Math.sin(s*22+t*.51)+.029*Math.sin(pi*s)
    const drop=Math.max(0,t-.783)*4.6
    return [17.131+.522*s+.069*t,y-drop*.258,-.981+.579*t-.076*drop+.022*Math.sin(3*s)]
  },mat,(u,v)=>[u*.61,v*.87])
  m.box(cx+.948,.604,-1.039,.526,.405,.219,fabric('987762'),.093,[-.168,-.136,.116],3)
}

function projection(m,lights){
  const x=screenCenter
  // Rear equipment console, smoked fluted facade and a suspended projector.
  m.box(18.36,.485,-3.432,3.66,.778,.31,k.umber,.018)
  for(let j=-3;j<=3;j++)m.box(18.36+j*.509,.495,-3.275,.49,.722,.023,k.walnut,.004)
  m.box(18.36,.898,-3.423,3.691,.065,.349,k.ash,.009)
  m.box(18.36,1.939,-3.588,3.69,1.966,.083,dark)
  for(let j=-5;j<=5;j++){
    const u=18.36+j*.325
    m.box(u,1.938,-3.493,.311,1.882,.115,charcoal,.027)
    m.box(u+.163,1.938,-3.469,.009,1.832,.031,k.brass)
  }
  for(const dx of [-1.711,1.711])m.box(18.36+dx,1.901,-3.449,.023,1.723,.051,k.glow)
  for(let i=0;i<4;i++)book(m,17.37,.931+.04*i,-3.413,.414,.239,.04,'696352',i*.073)
  grasses(m,19.727,.926,-3.367,.596)
  m.box(18.366,1.021,-3.42,.562,.172,.25,k.titanium,.014)
  m.pipe([18.543,1.023,-3.319],[18.543,1.023,-3.281],.048,k.nickel,.048,24)
  m.box(18.274,1.022,-3.293,.224,.046,.006,k.iron)
  m.box(18.255,1.018,-3.289,.112,.005,.003,k.glow)
  // On the two rear vertical glow strips (x=16.649 / 20.071, y=1.901).
  lights.push([16.649,1.901,-3.4,.291*1.58,0,.06],[20.071,1.901,-3.4,.291*1.58,0,.06])
  m.pipe([x,2.71,-2.359],[x,2.95,-2.359],.042,k.titanium,.042,20)
  m.box(x,2.649,-2.359,.497,.166,.399,k.iron,.038,0,2)
  m.pipe([x,2.651,-2.184],[x,2.651,-2.128],.071,k.titanium,.071,24)
  m.pipe([x,2.651,-2.128],[x,2.651,-2.123],.059,finish('lit','cee7f0'),.059,24)
  for(let i=0;i<9;i++)m.box(x+.12+i*.011,2.648,-2.159,.004,.087,.006,k.titanium)
  // A thermal curtain stack either side of the glazing, open for the view.
  for(const s of [-1,1]){
    m.sheet(94,10,(u,v)=>{
      const fold=Math.sin(u*tau*9.23+.09*Math.sin(v*pi))
      return [15.754+.049*fold,.044+2.889*v,s*(3.529-.757*u)]
    },fabric('4e514c'),(u,v)=>[u*1.6,v*3])
  }
  m.pipe([15.758,2.937,-3.515],[15.758,2.937,3.515],.013,k.brass)
}

function console(m,lights){
  const x=16.29,z=-1.06
  m.turn(x,0,z,[[0,0],[.201,0],[.203,.027],[.116,.043],[.092,.493],[.204,.528],[.22,.551],[0,.557]],k.umber,32)
  band(m,x,.531,z,.201,.006,k.brass)
  candle(m,x-.047,.557,z,.041,.088)
  candle(m,x+.063,.557,z+.052,.036,.132)
  // Between the two candle flames.
  lights.push([x,.7,z,.155*1.58,0,.06])
  m.box(21.316,.461,2.396,.562,.863,1.58,k.ebony,.027)
  m.box(21.291,.903,2.396,.606,.079,1.583,k.soap,.012)
  m.box(21.555,1.86,2.396,.097,1.795,1.584,k.umber,.008)
  for(const a of [1.444,1.973,2.497])m.box(21.349,a,2.396,.453,.045,1.543,k.walnut,.009)
  for(const z of [1.724,3.068])m.box(21.268,1.802,z,.23,1.658,.022,k.brass,.006)
  for(let j=0;j<3;j++){
    const y=[.946,1.467,1.995][j]
    for(let i=0;i<4;i++)book(m,21.341,y+.043*i,2.053,.433,.276,.043,['50483c','77644f','9e9279'][i%3],-pi*.5+.061*i)
    m.turn(21.331,y,2.694,[[0,0],[.097,0],[.134,.09],[.114,.18],[.056,.236],[.04,.331],[.032,.331],[.032,.312]],j===1?k.teak:k.cream,24)
  }
}
export function cinema(m,lights){
  m.box(18.423,.005,-.157,3.638,.01,3.563,finish('rug','736a5e',1,.047),.005)
  screen(m,lights)
  recliners(m)
  projection(m,lights)
  console(m,lights)
}
