import { finish } from './interiorModel.js'
import { PI,c,branch,cup,cabinetry,mounting,ring,vessel } from './socialWingObjects.js'

function pantry(m,x,width,ovens){
  m.group(x,0,-3.268,0,()=>{
    // Carcass top meets the walnut cornice bottom at 2.7055; the old 2.622
    // height overlapped it by 12.5 mm and made both end faces coplanar.
    m.box(0,1.407,-.026,width,2.597,.625,c.matte)
    m.box(0,.055,-.026,width-.052,.109,.56,c.ebony)
    m.box(0,2.807,-.021,width,.203,.639,c.walnut)
    const face=(y,h)=>m.box(0,y,.305,width-.009,h,.038,c.walnut,.005)
    if(!ovens){
      face(1.139,2.058);face(2.433,.497)
      m.box(width*.5-.061,1.32,.336,.019,1.058,.023,c.bronze,.004)
      return
    }
    face(.409,.604);face(2.322,.722)
    for(const y of [1.021,1.638]){
      m.box(0,y,.311,width-.013,.608,.056,c.ebony,.007)
      m.box(0,y-.073,.341,width-.069,.367,.012,c.lacquer,.004)
      for(const s of [-1,1]){
        m.pipe([s*.202,y+.237,.332],[s*.202,y+.237,.356],.028,c.satin,.025,18)
        m.box(.205*s,y+.141,.369,.023,.021,.063,c.satin,.004)
      }
      m.box(0,y+.141,.402,width*.815,.024,.022,c.satin,.008)
      for(let k=-5;k<=5;k++)m.box(k*.008,y+.237,.341,.004,k%3?.004:.012,.002,c.light)
    }
  })
}
function induction(m,x,y,z){
  m.group(x,y,z,0,()=>{
    m.box(0,.006,0,.85,.011,.51,c.lacquer,.005)
    for(const u of [-.206,.206])for(const v of [-.111,.108]){
      ring(m,u,.011,v,.094,.0012,c.satin,32)
      m.box(u,.012,v,.026,.001,.002,c.satin)
      m.box(u,.012,v,.002,.001,.026,c.satin)
    }
    m.group(.183,.011,.06,.051,()=>{
      m.turn(0,.001,0,[[0,0],[.109,0],[.132,.012],[.146,.052],[.146,.121],[.151,.127],[.126,.134],[0,.135]],c.copper)
      m.turn(0,.126,0,[[0,.004],[.15,.004],[.13,.019],[.044,.037],[0,.037]],c.satin)
      m.pipe([0,.154,0],[0,.187,0],.016,c.ebony,.031,16)
      for(const s of [-1,1])m.path([[s*.141,.094,-.052],[s*.189,.1,-.045],[s*.189,.1,.045],[s*.141,.094,.052]],.009,c.ebony,false,9,6)
    })
  })
}
function cookWall(m,lights){
  pantry(m,16.274,.875,false)
  pantry(m,20.367,.884,true)
  const x=18.318,w=3.19
  cabinetry(m,x,-3.271,w,.645,.875,4)
  m.box(x,.895,-3.261,w,.041,.693,c.calacatta,.007)
  m.box(x,1.39,-3.552,w,.954,.106,c.travertine,.008)
  m.box(x,2.34,-3.371,w,.983,.457,c.smoked)
  for(let j=-2;j<=2;j++){
    m.box(x+j*.637,2.345,-3.124,.63,.96,.071,c.walnut,.004)
  }
  m.box(x,1.85,-3.358,w,.036,.456,c.bronze,.004)
  m.box(x,1.829,-3.337,w-.051,.01,.04,c.light)
  // Sources on the under-cabinet LED line, aimed down at the worktop.
  lights.push([x-.976,1.771,-3.291,.492*1.58,1,.06],
    [x,1.771,-3.291,.487*1.58,1,.06],[x+.976,1.771,-3.291,.501*1.58,1,.06])
  induction(m,x,.916,-3.235)
  for(const [u,s,w,h] of [[-.972,.026,.331,.44],[-1.224,.068,.216,.316]]){
    m.box(x+u,.919+h/2,-3.428+s,w,h,.043,c.elm,.021,[-.134,0,0],2)
    m.box(x+u,.941+h,-3.458+s,.065,.131,.043,c.elm,.019)
  }
  vessel(m,x+1.219,.916,-3.341,.097,.18,c.celadon)
  branch(m,x+1.219,1.083,-3.341,.358,13)
  for(let i=0;i<3;i++){
    const u=x+.652+i*.126,h=.209-i*.028
    m.turn(u,.916,-3.221,[[0,0],[.055,0],[.055,h],[0,h]],i===1?c.jade:c.stoneware,20)
    m.pipe([u,.916+h,-3.221],[u,.93+h,-3.221],.056,c.walnut,.056,18)
  }
}
function tap(m,x,y,z){
  m.group(x,y,z,0,()=>{
    m.pipe([-.236,0,0],[-.236,.157,0],.021,c.brass,.019,20)
    m.pipe([-.236,.114,.031],[-.236,.114,-.049],.024,c.brass,.021,16)
    m.pipe([-.236,.114,-.047],[-.205,.212,-.047],.009,c.brass,.006,10)
    m.path([[-.236,.139,0],[-.236,.33,0],[-.219,.381,0],[-.165,.418,0],[-.101,.421,0],[-.033,.394,0],[-.009,.339,0],[-.009,.279,0]],.013,c.brass,false,34,10)
    m.pipe([-.009,.29,0],[-.009,.239,0],.016,c.bronze,.017,16)
  })
}

function sink(m){
  const x=16.368,z=-.638
  m.group(x,0,z,PI*.5,()=>{
    cabinetry(m,0,0,4.55,.574,.805,7,c.smoked)
    // Stone rails actually surround a cutout and the basin has depth.
    for(const s of [-1,1]){
      m.box(1.305*s,.855,0,1.959,.104,.626,c.oyster,.003)
      m.box(0,.855,.257*s,.655,.104,.111,c.oyster,.003)
      m.box(0,.846,.193*s,.655,.114,.014,c.satin,.005)
      m.box(.323*s,.846,0,.015,.114,.391,c.satin,.004)
    }
    m.box(0,.82,0,.638,.026,.399,c.ebony,.011)
    m.pipe([.163,.827,0],[.163,.837,0],.046,c.satin,.041,20)
    for(let j=0;j<4;j++)m.box(.163,.84,j*.01-.015,.047,.002,.003,c.matte)
    m.group(0,0,0,-PI*.5,()=>tap(m,0,.907,0))
    m.turn(1.499,.907,-.019,[[0,0],[.143,0],[.121,.126],[.109,.155],[0,.155]],c.jade,26)
    branch(m,1.499,1.061,-.019,.43,12)
    for(let i=0;i<5;i++)vessel(m,-1.24,.907+i*.018,-.037,.151,.041,c.stoneware,2)
    vessel(m,-1.787,.907,.094,.1,.247,c.celadon,1)
  })
}
function stool(m,x,z,rotation){
  m.group(x,0,z,rotation,()=>{
    for(const s of [-1,1]){
      for(const t of [-1,1]){
        m.pipe([.201*s,.003,.196*t],[.152*s,.641,.151*t],.015,c.wenge,.024,10)
        m.pipe([.201*s,.002,.196*t],[.198*s,.049,.194*t],.016,c.brass,.017)
      }
      m.pipe([.18*s,.27,-.177],[.18*s,.27,.177],.013,c.bronze)
      m.pipe([-.178,.27,.18*s],[.178,.27,.18*s],.013,c.brass)
      m.pipe([.156*s,.561,-.143],[.167*s,.778,-.193],.019,c.wenge,.016)
    }
    m.turn(0,.578,0,[[0,0],[.209,0],[.23,.011],[.236,.041],[.201,.056],[0,.056]],c.walnut,32)
    m.turn(0,.619,0,[[0,0],[.193,0],[.218,.016],[.219,.059],[.192,.074],[0,.078]],c.chestnut,32)
    ring(m,0,.669,0,.22,.003,c.umber)
    m.path([[-.222,.75,-.108],[-.171,.764,-.191],[0,.787,-.248],[.171,.764,-.191],[.222,.75,-.108]],.025,c.walnut,false,24,9)
  })
}
function citrusBowl(m,x,y,z){
  vessel(m,x,y,z,.213,.099,c.jade,2)
  const peel=['db9631','c8a533','809239','da7723'].map(rgb=>finish('porcelain',rgb,.82,.18))
  for(let i=0;i<10;i++){
    // The second layer sits in alternate gaps of the six-fruit base.
    const angle=i<6?i*PI/3:i*2*PI/3+PI/6,d=i<6?.112:i<9?.066:.005
    const u=x+Math.cos(angle)*d,v=z+Math.sin(angle)*d,h=y+(i<6?.087:i<9?.165:.24)
    m.group(u,h,v,[.23*Math.sin(i*7),1.1*i,.21*Math.cos(i)],()=>{
      m.ball(0,0,0,.053+.002*Math.sin(i),.05,.051,peel[i%4],0,22)
      m.pipe([0,.047,0],[-.006,.061,0],.003,c.green,.002,7)
      if(i%2)m.ball(.022,.056,0,.028,.004,.011,c.newLeaf,[0,.3*i,.25],12)
    })
  }
}
function island(m,lights){
  const x=18.425,z=-.255
  m.group(x,0,z,0,()=>{
    m.group(-.115,0,0,-PI*.5,()=>cabinetry(m,0,0,2.76,.945,.859,4,c.teak))
    m.box(.341,.488,0,.065,.732,2.78,c.smoked)
    for(let i=-27;i<=27;i++)m.box(.378,.49,.049*i,.024,.729,.033,c.walnut,.005)
    m.box(.39,.847,0,.014,.013,2.746,c.strip)
    m.box(0,.897,0,1.28,.072,2.927,c.oyster,.012,0,2)
    for(const sign of [-1,1]){
      m.box(0,.437,1.426*sign,1.282,.863,.07,c.oyster,.008,0,2)
      m.box(0,.016,1.425*sign,1.19,.031,.046,c.bronze)
    }
    citrusBowl(m,.061,.935,.581)
    m.box(-.104,.955,-.222,.438,.044,.674,c.elm,.02,.138,2)
    const loaf=finish('cloth','a96b35',1.9,.23)
    m.ball(-.088,1.038,-.21,.122,.081,.212,loaf,.121,24)
    for(let j=-2;j<=2;j++){
      const u=j*.053,top=.081*Math.sqrt(1-(u/.208)**2)
      m.path([[-.179,1.041+top*.536,-.18+u],[-.108,1.042+top,-.21+u],[-.027,1.04+top*.87,-.24+u]],.006,c.flax,false,12,5)
    }
    vessel(m,-.018,.934,-.944,.111,.254,c.celadon,1)
    branch(m,-.018,1.181,-.944,.498,9)
    for(const s of [-1,1]){
      const a=.216+.054*s,h=s>0?.18:.132
      m.turn(a,.934,-.827,[[0,0],[.042,0],[.039,.014],[.024,h*.6],[.04,h*.771],[.023,h*.857],[.039,h],[0,h]],s===1?c.wenge:c.elm,18)
      m.ball(a,.939+h,-.827,.007,.009,.007,c.ice)
    }
  })
  for(let i=-1;i<=1;i++){
    stool(m,19.501,z+i*.857,.5*i*.202-PI/2)
    const u=x+.113,v=z+.892*i
    mounting(m,u,2.203,v)
    m.turn(u,2.064,v,[[.231,.003],[.231,.016],[.16,.043],[.079,.108],[.053,.162],[.033,.192],[.029,.239],[0,.239]],c.ebony,42)
    m.turn(u,2.052,v,[[0,0],[.227,.006],[.237,.014],[.234,.025]],c.brass,38)
    m.ball(u,2.051,v,.167,.026,.167,c.pearl,0,24)
    // Ebony hood over an opal diffuser: a pendant downlight like the lounge trio.
    lights.push([u,2.017,v,.469*1.58,1,.18])
  }
}
function coffeeBar(m,lights){
  m.group(21.281,0,2.39,-PI*.5,()=>{
    cabinetry(m,0,0,2.374,.593,.848,4,c.wenge,1)
    m.box(0,.875,0,2.419,.052,.628,c.travertine,.008)
    m.box(0,1.837,-.252,2.396,1.861,.092,c.basalt)
    for(const s of [-1,1])m.box(s*1.18,1.837,0,.028,1.861,.539,c.walnut)
    for(const h of [1.649,2.177,2.726]){
      m.box(0,h,-.031,2.362,.047,.456,c.walnut,.004)
      m.box(0,h-.025,.117,2.311,.008,.017,c.strip)
    }
    for(let j=0;j<9;j++){
      const u=.206+j*.104
      vessel(m,u,1.673,-.037,.045,.229+m.random()*.147,j%3?c.jade:c.ink,1)
    }
    for(let i=0;i<5;i++)vessel(m,-.591+i*.259,2.201,0,.103,.236+.205*m.random(),i%2?c.celadon:c.stoneware,i%2)
    for(let i=0;i<3;i++)cup(m,-.973+i*.211,1.673,.071,c.stoneware,true)
    m.box(-.321,1.153,0,.449,.502,.386,c.ebony,.028,0,2)
    m.box(-.321,1.309,.179,.436,.162,.162,c.satin,.019)
    m.box(-.321,1.322,.264,.18,.063,.01,c.ebony,.003)
    for(let j=0;j<8;j++)m.box(-.321+(j-3.5)*.013,1.321,.271,.007,j%3?.004:.013,.001,c.strip)
    for(const x of [-.465,-.177]){
      m.pipe([x,1.32,.26],[x,1.32,.28],.025,c.bronze,.023,18)
      m.box(x,1.336,.281,.004,.009,.002,c.light)
    }
    m.box(-.321,.931,.17,.436,.047,.211,c.satin,.012)
    for(const u of [-.418,-.221]){
      m.pipe([u,1.198,.191],[u,1.263,.191],.027,c.bronze,.042)
      cup(m,u,.956,.196,c.stoneware)
    }
    m.pipe([-.304,1.401,-.037],[-.304,1.525,-.037],.082,c.smoke,.127,20)
    for(let i=0;i<3;i++)vessel(m,.114+i*.224,.902,.008,.079,.159+.047*i,c.celadon)
    vessel(m,.896,.902,.067,.138,.247,c.ink)
    branch(m,.896,1.138,.067,.369,8)
  })
  // Seated just below the lowest and highest shelf strips (mesh x=21.12).
  lights.push([21.12,1.6,2.39,.769*1.58,1,.06],[21.12,2.677,2.39,.62*1.58,1,.06])
}

export function kitchen(m,lights){
  cookWall(m,lights)
  sink(m)
  island(m,lights)
  coffeeBar(m,lights)
  alcovePrint(m,lights)
}

function alcovePrint(m,lights){
  // A pair of relief panels over the open circulation area. Their depth
  // stays within the plaster reveal and leaves clearance at the corners.
  m.group(18.287,1.559,3.611,PI,()=>{
    for(let i=0;i<2;i++){
      const x=i===0?-.787:.787
      m.box(x,0,.011,1.518,1.62,.033,c.wenge)
      m.box(x,0,.032,1.454,1.551,.013,i===0?c.calacatta:c.travertine)
      m.group(x,0,.044,[PI/2,0,0],()=>{
        m.pipe([.055,.001,.066],[.055,.009,.066],.538,i===0?c.jade:c.copper,.538,64)
        for(let j=0;j<13;j++){
          const p=.074+.032*j
          ring(m,.055,.009,.066,p,.004,i===0?c.celadon:c.brass,56)
        }
      })
      m.box(x,-.447,.064,1.054,.041,.017,c.bronze)
    }
    m.box(0,.881,.056,3.096,.029,.106,c.bronze,.003)
    m.box(0,.865,.081,2.936,.006,.019,c.strip)
  })
  // Wash from the reliefs' top strip, one per panel.
  lights.push([17.522,2.39,3.5,.47*1.58,1,.06],[19.08,2.39,3.5,.47*1.58,1,.06])
}
