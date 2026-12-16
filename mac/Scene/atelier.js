import { finish } from './interiorModel.js'
import { c,curtains,rug,cabinetry,vessel,cup,stack,branch,mounting } from './socialWingObjects.js'
import { picture,printUV } from './guest.js'

const pigment=['704137','d2944d','b8a574','435542','345961','2e3a4f','504250','e3decc']
  .map(rgb=>finish('porcelain',rgb,1,.29))
const burlap=finish('cloth','b69b71',1.68,.13)
const walnut=c.walnut,brass=c.brass
const PI=Math.PI
function brushes(m,x,y,z,r){
  m.pipe([x,y,z],[x,y+.144,z],r*.93,c.celadon,r,20)
  m.pipe([x,y+.144,z],[x,y+.1445,z],r*.88,c.espresso,r*.88,20)
  for(let j=0;j<11;j++){
    const a=j*2.3999,tilt=.024+.049*m.random()
    m.group(x,y+.138,z,a,()=>{
      const h=.092+m.random()*.12,r=.0035+m.random()*.0039
      const at=(t)=>[.0,t*h,.034+t*tilt]
      m.pipe(at(-.42),at(.67),r, j%3===0?c.ebony:c.elm,r*.86,7)
      m.pipe(at(.67),at(.859),r*1.31,c.satin,r*1.12,7)
      m.pipe(at(.859),at(1),r*1.23,j%3?walnut:pigment[j%7],.002,7)
    })
  }
}
function easel(m,x,z,yaw,variant){
  m.group(x,0,z,yaw,()=>{
    for(const sign of [-1,1]){
      m.pipe([sign*.32,.024,.191],[sign*.108,1.769,-.107],.026,sign>0?c.elm:c.cedar,.023,6)
      m.box(.32*sign,.023,.191,.076,.046,.085,c.matte,.009)
    }
    m.pipe([.0,.01,-.362],[0,1.701,-.11],.029,c.teak,.021,7)
    m.box(0,1.255,-.032,.068,1.976,.071,c.cedar,.012,[-.128,0,0])
    m.box(0,.453,.126,.56,.084,.028,c.walnut,.006)
    m.box(0,.874,.114,.945,.058,.184,c.teak,.006)
    m.box(0,.904,.205,.937,.034,.021,brass,.003)
    m.group(0,1.476,.034,[-.121,0,0],()=>{
      m.box(0,.0,.0,.845,1.157,.043,c.linen,.009)
      m.sheet(1,1,(u,v)=>[(u-.5)*.833,(v-.5)*1.143,.024],{...c.pulp,id:7,intensity:variant},
        printUV(variant,.833,1.143))
      m.box(0,.603,0,.197,.053,.082,c.walnut,.006)
      m.pipe([0,.607,.041],[0,.607,.061],.012,c.brass)
    })
    for(let i=0;i<4;i++){
      m.pipe([-.372+i*.164,.915,.177],[-.174+i*.164,.915,.177],.0065,pigment[i],.004,6)
    }
  })
}
function stool(m,x,z){
  for(let j=0;j<4;j++)m.group(x,0,z,Math.PI*.5*j+.21,()=>{
    m.pipe([.0,.014,.234],[0,.566,.149],.024,c.wenge,.02,10)
    m.box(0,.027,.234,.062,.054,.069,brass,.008)
  })
  m.turn(x,.159,z,[[.208,0],[.216,0],[.219,.006],[.216,.014],[.208,.014],[.208,0]],brass,42)
  m.turn(x,.517,z,[[0,0],[.221,0],[.252,.016],[.248,.052],[.194,.071],[0,.071]],c.cedar,48)
  m.turn(x,.583,z,[[0,0],[.203,0],[.211,.015],[.205,.031],[.18,.038],[0,.041]],c.moss,48)
}
function pigmentTray(m,x,y,z){
  m.box(x,y+.018,z,.393,.038,.214,c.walnut,.013)
  m.box(x,y+.037,z,.38,.009,.191,burlap,.004)
  for(let i=0;i<8;i++){
    const px=x+(i%4-1.5)*.09,pz=z+(i<4?-.045:.045)
    const a=.017+m.random()*.053
    m.pipe([px,y+.038,pz],[px,y+.043+a,pz],.035,pigment[i],.032,12)
    m.pipe([px,y+.043+a,pz],[px,y+.058+a,pz],.033,c.wenge,.036,12)
  }
}
// Cross-section through the wound paper, a recessed cardboard core and
// binding tape. Each roll lies on its side at the actual shelf elevation.
function paperRoll(m,i){
  const radius=[.041,.049,.036,.044][i]
  const paper=finish('paper',['e8dfcf','ddd1ba','f1e6ce','e2dacf'][i],1,.13)
  const start=-.521+i*.03,end=[.357,.475,.261,.413][i]
  const sleeve=radius*.39,r=radius-.0015
  m.group(0,.196+radius,(i-1.5)*.136,[0,0,-PI/2],()=>{
    m.turn(0,0,0,[[sleeve,start],[r,start],[r,start+.002],[r,end-.002],
      [r-.001,end],[sleeve,end],[sleeve,start]],paper,32)
    m.turn(0,0,0,[[sleeve,start-.001],[sleeve-.002,start-.001],[sleeve-.002,end+.001],
      [sleeve,end+.001],[sleeve,start-.001]],c.smoked,28)
    for(const x of [start+.149,end-.144]){
      m.turn(0,0,0,[[r-.001,x-.016],[radius,x-.015],[radius,x+.015],[r-.001,x+.016]],i%2?c.umber:burlap,32)
    }
    for(const a of [.54,.76,.91]){
      m.turn(0,0,0,[[a*r,end],[a*r+.0005,end+.0007],[a*r+.001,end]],burlap,32)
    }
  })
}
function island(m){
  m.group(20.106,0,1.596,-.07,()=>{
    for(const sx of [-1,1])for(const sz of [-1,1]){
      const x=.52*sx,z=.321*sz
      m.box(x,.428,z,.072,.826,.074,c.wenge,.011)
      m.box(x,.04,z,.079,.08,.079,brass,.009)
    }
    m.box(0,.819,0,1.251,.062,.827,c.walnut,.011)
    m.box(0,.858,0,1.259,.029,.833,c.oyster,.008)
    m.box(0,.172,0,1.168,.048,.721,c.cedar,.009)
    for(let i=0;i<4;i++)paperRoll(m,i)
    pigmentTray(m,-.311,.873,.193)
    brushes(m,-.399,.873,-.176,.057)
    m.box(.18,.8765,-.099,.522,.008,.369,c.pulp,.003,.164)
    m.ball(.211,.887,-.047,.202,.011,.127,c.flax,.2)
    for(let i=0;i<8;i++){
      const x=.211+.144*Math.cos(i*.827),z=-.044+.083*Math.sin(i*.827)
      m.ball(x,.896,z,.027+.006*Math.sin(i),.006,.019,pigment[i],i*.68,16)
      m.ball(x+.006,.899,z-.005,.013,.006,.011,pigment[i],i*.64,12)
    }
    for(let i=0;i<3;i++){
      const z=.229+.034*i
      m.pipe([.068,.88,z],[.428,.876,z+.078],.006,i?c.cedar:c.wenge,.004,10)
      m.pipe([.011,.88,z-.012],[.071,.88,z],.008,c.satin,.007,10)
      m.pipe([-.026,.88,z-.021],[.011,.88,z-.012],.001,pigment[i],.007,10)
    }
  })
}
export function atelier(m,lights){
  for(const s of [-1,1])curtains(m,s,3.557,.594,c.flax)
  rug(m,17.365,-1.118,2.892,3.435,finish('rug','766c56',2,.09))
  easel(m,16.803,-1.372,1.191,4)
  // Use the long, by-window stand for a second study and rolled papers.
  m.group(16.824,0,-2.283,Math.PI/2,()=>{
    cabinetry(m,0,0,.721,.493,.602,2,c.cedar,3)
    pigmentTray(m,0,.61,.115)
    brushes(m,-.218,.61,-.096,.048)
    vessel(m,.184,.61,-.093,.084,.194,c.celadon)
  })
  stool(m,17.723,-1.473)
  stool(m,18.476,.796)
  island(m)
  cabinetry(m,18.801,-3.406,5.379,.425,.838,8,c.walnut,4)
  m.box(18.801,.869,-3.406,5.439,.052,.45,c.travertine,.009)
  m.box(18.801,2.706,-3.626,5.266,.048,.074,c.smoked,.004)
  m.box(18.801,2.706,-3.493,5.351,.061,.198,c.wenge,.01)
  m.box(18.801,2.669,-3.418,5.255,.013,.027,c.strip)
  for(let i=0;i<4;i++){
    picture(m,16.887+1.252*i,1.835,-3.594,1.033,1.147,i<2?1.45:3.74,.056,{index:i%2,count:2,pitch:1.252})
  }
  vessel(m,16.545,.897,-3.391,.115,.303,c.ink)
  branch(m,16.545,1.198,-3.391,.472,7,true)
  for(let i=0;i<3;i++)stack(m,17.412+.385*i,.899,-3.36,2+i,.312)
  brushes(m,19.201,.898,-3.324,.061)
  pigmentTray(m,19.64,.896,-3.37)
  for(let i=0;i<4;i++)vessel(m,20.126+.248*i,.897,-3.392,.107,.127+i*.043,i%2?c.celadon:c.jade,i%3)
  m.group(17.62,0,3.331,Math.PI,()=>{
    cabinetry(m,0,0,2.981,.55,.802,5,c.teak,2)
    m.box(0,.829,0,3.012,.054,.598,c.oyster,.008)
    picture(m,.403,1.725,-.288,1.612,1.194,3.85,.031)
    for(let k=0;k<8;k++){
      const x=-1.165+.058*k
      m.pipe([x,.865,.032],[x,1.52+.043*k,-.129],.027,c.pulp,.027,14)
    }
    m.box(-.938,1.015,.027,.54,.312,.312,burlap,.034)
    vessel(m,.264,.86,.021,.114,.43,c.stoneware)
    cup(m,.953,.859,.094,c.ink,true)
  })
  m.group(21.245,0,-2.286,-PI/2,()=>{
    cabinetry(m,0,0,1.262,.53,1.761,2,c.teak,8)
    for(const x of [-.35,0,.35])vessel(m,x,1.772,.042,.121,.304,c.celadon,1)
  })
  // Suspended atelier light with a continuous opal diffuser.
  for(const [x,z] of [[17.082,-1.82],[20.046,1.578]]){
    for(const a of [-.443,.443])mounting(m,x+a,2.189,z)
    m.box(x,2.224,z,1.29,.096,.131,c.wenge,.015)
    m.box(x,2.167,z,1.237,.024,.104,c.light,.009)
    for(const a of [-.349,.349])lights.push([x+a,2.127,z,.73*1.58,1,.08])
  }
  // Grazing wash from the top strip above the study wall (strip at y=2.669,
  // z=-3.418); one source per picture pair.
  for(const u of [17.1,18.89,20.69])lights.push([u,2.64,-3.38,.63*1.58,1,.06])
}
