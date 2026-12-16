import { finish } from './interiorModel.js'
import { PI,c,branch,cabinetry,curtains,mounting,ring,rug,stack,vessel } from './socialWingObjects.js'

const linen=finish('cloth','bda687',1.7,.19),woven=finish('rug','847360',1.4,.09)
const seafoam=finish('porcelain','b6bdae',1,.48)
const reed=finish('wood','b18354',1.8,.29)

function wishbone(m,x,z,yaw,cloth){
  m.group(x,.019,z,yaw,()=>{
    for(const s of [-1,1]){
      m.pipe([s*.228,0,-.206],[s*.176,.686,-.171],.018,c.walnut,.022)
      m.pipe([s*.211,0,.225],[s*.213,.613,.144],.015,c.walnut,.024)
      m.pipe([s*.221,.247,-.203],[s*.208,.247,.194],.012,c.walnut)
      m.pipe([-.211,.222,s*.202],[.211,.222,s*.202],.011,c.wenge)
    }
    m.box(0,.383,0,.482,.058,.448,c.teak,.026)
    m.box(0,.438,.003,.469,.095,.438,cloth,.046,0,2)
    // Steam-bent rail. A thinner matching stave follows the contour 12 cm
    // below its crest and the hand-woven back spans them without a panel.
    const arc=(s,t)=>{
      const a=(s-.5)*4.18
      const g=Math.sin(s*PI)
      return [Math.sin(a)*(.25+.009*t),.505+.162*g+.101*t,-Math.cos(a)*(.242+.029*t)]
    }
    for(let t=0;t<=1;t++)m.path(Array.from({length:15},(_,j)=>arc(j/14,t)),t?.024:.014,c.walnut,false,31,7)
    for(let j=0;j<=26;j++){
      const s=j/26
      m.pipe(arc(s,0),arc(s,1),j%13?.005:.01,j%13?reed:c.walnut,j%13?.005:.01,5)
    }
    m.path([[0,.404,-.176],[0,.578,-.213],arc(.414,1)],.017,c.wenge,false,10,7)
    m.pipe([0,.578,-.213],arc(.586,1),.016,c.wenge)
  })
}

// A rounded rectangular top with softened edges along the same continuous
// contour. Planar grain stays aligned on the end caps and the broad face.
function supperTable(m,x){
  const f=u=>Math.sign(u)*Math.pow(Math.abs(u),.547)
  const edge=(s,h,scale=1)=>[.768*f(Math.cos(s*2*PI))*scale,h,1.649*f(Math.sin(s*2*PI))*scale]
  m.group(x,0,0,0,()=>{
    for(const s of [-1,1]){
      const z=s*.794
      m.turn(0,.019,z,[[0,0],[.307,0],[.318,.03],[.302,.055],[.27,.078],[.254,.585],[.344,.648],[.344,.673],[0,.673]],c.wenge,40,.839,1.28)
      for(let j=0;j<40;j++){
        const a=j*PI/20
        m.pipe([.226*Math.cos(a),.097,z+.345*Math.sin(a)],[.214*Math.cos(a),.61,z+.329*Math.sin(a)],.012,c.walnut,.012,6)
      }
      m.turn(0,.04,z,[[.31,0],[.32,.011],[.319,.03]],c.bronze,36,.84,1.286)
    }
    const profile=[[.001,.685],[.978,.685],[.996,.709],[1,.722],[.999,.749],[.995,.758],[.001,.758]]
    for(let i=1;i<profile.length;i++){
      const a=profile[i-1],b=profile[i]
      const pos=(s,t)=>edge(s,a[1]+(b[1]-a[1])*t,a[0]+(b[0]-a[0])*t)
      m.sheet(80,1,pos,i===3?c.brass:i===6?c.walnut:c.wenge,(s,t)=>{
        const [u,,v]=pos(s,t);return [v*.777,u]
      })
    }
    m.turn(0,.758,0,[[0,0],[.002,0]],c.walnut,8)
  })
}

function setting(m,x,z,rot,i){
  m.group(x,.759,z,rot,()=>{
    m.box(0,.002,0,.466,.004,.346,linen,.002)
    m.turn(0,.004,0,[[.0,0],[.066,0],[.074,.006],[.121,.013],[.148,.026],[.148,.031],[.137,.031],[.107,.017],[.083,.011],[0,.011]],c.stoneware,32)
    ring(m,0,.032,0,.147,.0018,c.brass)
    m.turn(0,.015,0,[[.0,0],[.055,0],[.065,.006],[.096,.017],[.108,.021],[.108,.027],[.093,.024],[.071,.014],[0,.009]],seafoam,28)
    // Folded napkin gathered through a hammered brass ring.
    m.group(0,.055,.002,.179+.018*(i%3),()=>{
      m.sheet(9,8,(u,v)=>{
        const d=Math.abs(v-.5)
        return [(u-.5)*(.049+.112*d),.019*d+.007*Math.cos(u*PI*5+.31*v),.236*(v-.5)]
      },c.pine)
      m.group(0,0,0,[PI/2,0,0],()=>m.turn(0,-.014,0,[[.028,0],[.028,.027],[.024,.027],[.024,0],[.028,0]],c.brass,14))
    })
    m.box(.177,.014,.039,.055,.019,.014,c.jade,.005)
    for(const j of [-1,1]){
      m.pipe([.177+.007*j,.012,-.103],[.177+.009*j,.029,.154],.004,c.wenge,.002,6)
      m.pipe([.177+.007*j,.012,-.117],[.177+.007*j,.012,-.102],.0045,c.brass,.0045,6)
    }
    const u=-.17,v=.097
    m.turn(u,.005,v,[[0,0],[.029,0],[.031,.007],[.043,.081],[.044,.097],[.04,.097],[.027,.014],[0,.012]],c.smoke,18)
    ring(m,u,.101,v,.044,.0014,c.ice,20)
  })
}
function suspended(m,x,z,size,base,lights){
  mounting(m,x,base+size*.71,z)
  m.group(x,base,z,0,()=>{
    // Pleated rice-paper surface with individually placed bamboo ribs.
    const radius=v=>size*(.24+.728*Math.sin(PI*v)**.68)
    const height=v=>size*v*1.19
    const segments=64
    m.sheet(segments,30,(u,v)=>[radius(v)*Math.cos(2*PI*u)*.866,height(v),radius(v)*Math.sin(2*PI*u)],c.pearl)
    // Match the radial vertices and rows of the diffuser exactly. A
    // coarser spline would cut in and out of the paper around each ring.
    for(let j=1;j<=14;j++){
      const v=j/15,r=radius(v)
      m.turn(0,height(v),0,[[r-.001,-.003],[r+.003,-.003],[r+.005,0],
        [r+.003,.003],[r-.001,.003],[r-.001,-.003]],reed,segments,.866)
    }
    m.pipe([0,size*1.156,0],[0,size*1.256,0],size*.28,c.ebony,size*.187,18)
    m.pipe([0,.007,0],[0,.037,0],size*.274,c.bronze,size*.254,18)
    m.ball(0,.019,0,size*.237,.029,size*.233,c.light,0,14)
  })
  // Rice-paper shade around the opal bulb: broad shaded source.
  lights.push([x,base-.016,z,.674*1.58,0,.148])
}
function displayCabinet(m,lights){
  m.group(21.296,0,-2.577,-PI*.5,()=>{
    cabinetry(m,0,0,1.958,.506,.717,3,c.walnut,1)
    m.box(0,.742,0,1.979,.05,.544,c.basalt,.007)
    m.box(0,1.776,-.19,1.962,2.011,.114,c.smoked)
    for(const x of [-.941,.0,.941])m.box(x,1.77,-.004,.049,1.993,.487,c.teak,.008)
    for(const y of [1.277,1.764,2.248,2.742]){
      m.box(0,y,0,1.953,.034,.52,c.walnut,.005)
      m.box(0,y-.018,.197,1.864,.006,.017,c.strip)
    }
    for(let i=0;i<7;i++){
      const u=-.813+i*.116
      for(const [j,v] of [[0,.769],[2,1.781]]){
        const h=.259+.111*m.random()
        vessel(m,u,v,.025,.048,h,(i+j)%3===0?c.celadon:c.jade,1)
        m.pipe([u,v+h*.164,.025],[u,v+h*.506,.025],.0488,(i+j)%4?c.pulp:c.wenge,.0488,16)
      }
    }
    for(const [x,y,material] of [[.328,1.294,c.celadon],[.741,1.294,c.stoneware],[-.396,2.265,c.copper],[.536,2.265,c.ink]]){
      vessel(m,x,y,.035,.143,.215+.166*m.random(),material)
    }
    for(let j=0;j<5;j++)vessel(m,.446,.773+j*.029,-.01,.156,.059,c.stoneware,2)
    for(let j=0;j<5;j++)vessel(m,.163+j*.152,1.782,.057,.057,.153,c.smoke,1)
    stack(m,-.49,1.294,.036,5,.336)
  })
  // One source in each display bay, seated just under the shelf strips
  // (mesh x=21.066, z=-2.577 +/- .47) instead of inside the centre board.
  for(const [y,z] of [[1.234,-3.047],[2.205,-2.107]])lights.push([21.066,y,z,.527*1.58,1,.06])
}
function service(m,lights){
  m.group(18.405,0,3.354,PI,()=>{
    cabinetry(m,0,0,4.571,.515,.79,7,c.wenge,1)
    m.box(0,.814,0,4.628,.048,.538,c.travertine,.006)
    m.box(0,1.797,-.248,4.672,1.913,.056,c.smoked)
    m.box(0,1.816,-.19,2.357,1.349,.069,c.brass,.004)
    m.sheet(1,1,(s,t)=>[(s-.5)*2.306,.5+(t+.49)*1.317,-.151],finish('art','fce9c6',1,.12))
    for(const s of [-1,1]){
      for(let i=0;i<17;i++)m.box(s*(1.279+i*.063),1.785,-.18,.038,1.887,.062,c.walnut)
      const x=s*1.836
      vessel(m,x,.841,0,.13,.343,c.jade,1)
      m.pipe([x,1.147,0],[x,1.447,0],.013,c.brass)
      m.turn(x,1.231,0,[[.209,0],[.202,.026],[.14,.278],[.133,.29]],c.pearl,32)
      ring(m,x,1.229,0,.21,.005,c.bronze)
      ring(m,x,1.513,0,.137,.005,c.brass)
    }
    vessel(m,-.983,.839,.024,.15,.332,c.stoneware)
    branch(m,-.983,1.161,.024,.431,12)
    vessel(m,-.495,.839,.03,.168,.122,c.copper,2)
    stack(m,1.043,.84,0,4,.368)
    vessel(m,.415,.84,.076,.096,.265,c.ink,1)
  })
  // On the axis of each pearl counter lamp at shade height.
  for(const x of [16.569,20.241])lights.push([x,1.357,3.354,.574*1.58,0,.148])
}
function mural(m,lights){
  // A sculpted tide on the long wall: each stave has a different depth
  // and slope. A low grazing light catches their alternating cut faces.
  m.box(18.267,1.576,-3.597,4.871,2.466,.057,c.wenge)
  for(let j=0;j<85;j++){
    const x=j/84,y=.122*Math.sin(x*10.53)-.243*Math.cos(x*6.98)
    const h=.671+.622*(.5+.5*Math.sin(x*14.31))+.123*Math.cos(x*3.999)
    const d=.033+.031*(.5+.5*Math.sin(x*15.34))
    m.box(15.96+x*4.612,1.487+y,-3.574,.041,h,d,j%4?c.elm:c.brass,.003,[.032*Math.cos(j),.25*Math.sin(j*3.414),0])
  }
  m.box(18.251,2.715,-3.526,4.691,.05,.104,c.bronze)
  m.box(18.251,2.687,-3.496,4.576,.013,.016,c.strip)
  // Grazing wash from the top LED strip above the tide relief.
  for(const x of [17.122,19.434])lights.push([x,2.66,-3.46,.578*1.58,1,.06])
}

export function dining(m,lights){
  const x=18.232
  curtains(m,1);curtains(m,-1)
  rug(m,x,0,3.731,5.448,woven)
  supperTable(m,x)
  for(const s of [-1,1]){
    for(let j=-1;j<=1;j++){
      const yaw=-s*PI/2
      wishbone(m,s>0?19.421:17.123,j*.979,yaw+.031*Math.cos(j*2+s),c.flax)
      setting(m,x+s*.501,j*.977,yaw,j+2+s)
    }
    wishbone(m,x,s*2.064,s===1?PI:0,c.moss)
    setting(m,x,s*1.381,s===1?PI:0,1)
  }
  for(const [u,v,r,h,mat] of [[-.014,.017,.109,.274,c.jade],[.081,.367,.067,.157,c.celadon],[-.061,-.375,.061,.145,c.copper]]){
    vessel(m,x+u,.759,v,r,h,mat)
    if(r>.099)branch(m,x+u,1.021,v,.462,14,true)
    else m.pipe([x+u,.759+h-.018,v],[x+u,.759+h+.006,v],.021,c.strip)
  }
  suspended(m,x,-.965,.317,1.902,lights)
  suspended(m,x,.006,.456,1.989,lights)
  suspended(m,x,.977,.292,1.848,lights)
  displayCabinet(m,lights)
  service(m,lights)
  mural(m,lights)
}
