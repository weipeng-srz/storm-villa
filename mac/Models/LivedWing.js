import * as T from 'three'
import { finish } from '../Scene/interiorModel.js'
import { c } from '../Scene/socialWingObjects.js'
import { sin,cos,tau,PI,abs,max,min,paper,glaze,fabric,flax,cream,rust,petrol,ink,within,disk,dish,drape,trace,leather } from './LivedObjects.js'

function espresso(m){
  const cork=paper('a97d53'),celadon=glaze('93aea1')
  m.pipe([0,0,0],[0,.005,0],.067,cork,.067,30)
  m.turn(0,.005,0,[[.028,0],[.034,.002],[.039,.017],[.046,.064],[.048,.083],
    [.046,.087],[.042,.087],[.038,.046],[.035,.023]],celadon,28)
  m.path([[.043,.073,0],[.07,.075,0],[.077,.054,0],[.056,.027,0],[.039,.026,0]],.0057,celadon,false,15,8)
  disk(m,0,.052,0,.038,c.espresso,26)
  m.turn(0,.052,0,[[.034,0],[.038,.0008],[.038,.002]],paper('bc8252'),26)
  for(const [a,b] of [[.4,1.7],[1.87,3.12],[3.92,5.65]]){
    m.sheet(12,1,(s,t)=>{
      const a1=a+(b-a)*s,r=.0397+.0004*t
      return [sin(a1)*r,.074+.002*t+.0008*cos(11*a1),cos(a1)*r]
    },paper('a66f42'))
  }
}

function notebook(m){
  m.box(-.009,.0007,.002,.172,.0014,.21,c.pulp,0,-.056)
  m.box(0,.0021,0,.168,.0014,.213,cream)
  for(let j=0;j<10;j++){
    const length=.061+.077*m.random(),z=-.077+.015*j
    m.sheet(27,1,(s,t)=>[-.065+s*length,.0032,z+.0021*t+.0013*sin(s*47+j*12)+.0007*sin(s*165)],ink)
  }
  m.box(.048,.0035,.071,.055,.0009,.044,paper('d7b46a'),0,.186)
  // The reader left the near corner of the page curled up beside the note;
  // the pen rests on the page instead of hovering over it.
  m.sheet(6,6,(s,t)=>{
    const ex=(1-s)*.05,ez=(1-t)*.046
    return [.084-ex,.0029+.0042*s*s*t*t,.1065-ez]
  },cream)
  m.group(-.027,.0084,0,-.34,()=>{
    m.pipe([0,0,-.082],[0,0,.05],.0056,c.cedar,.0056,6)
    m.pipe([0,0,.05],[0,0,.067],.0056,c.elm,.0014,6)
    m.pipe([0,0,.066],[0,0,.071],.0017,ink,.0005,6)
    m.pipe([0,0,-.09],[0,0,-.079],.006,c.brass,.006,10)
    m.pipe([0,0,-.096],[0,0,-.09],.0052,rust,.0052,8)
  })
}

export function library(m,move){
  // Pull individual spines forward, with the page block and foiling.
  // Coordinates are local to the long bookcase on the desk side.
  for(const [l,r,y,d] of [[20.7305,20.75487,.552,.038],[20.24221,20.27921,1.364,.042],
    [20.29694,20.35129,2.176,.068],[19.76162,19.81593,.958,.047],[19.3655,19.39808,1.364,.049],
    [18.59718,18.63449,.958,.052],[18.38474,18.41615,1.77,.041],[17.95536,17.99236,2.176,.044]]){
    const mid=(l+r)/2
    move([mid,y,3.411],[mid,y,3.411-d],0,(x,h,z,k)=>k!==0&&abs(x)<(r-l)/2+.0003&&h>-.0001&&h<.36&&abs(z)<.157)
  }
  move([19.496,.779,2.636],[19.483,.7785,2.63],-.177,within(.143,.118,.106))
  move([20.111,0,1.956],[20.119,0,1.923],-.158,within(.382,1.07,.366))
  m.group(19.075,.783,1.751,-.933,()=>espresso(m))
  trace(m,19.121,.7785,1.559,.035,'633c2d')
  m.group(19.432,.783,2.146,PI*.5-.112,()=>notebook(m))
  // The throw follows the round seat instead of hanging from a straight edge.
  m.group(17.127,0,1.193,PI-.401,()=>{
    drape(m,0,.449,.348,.377,.21,.207,.088,fabric('8b654d'),flax,.112,.395)
  })
}

function terry(m){
  const stripe=fabric('c8c1a2'),mat=fabric('788c88')
  // The oval rim rises at both ends of the bath. The short wet end hangs
  // inside the vessel, while the longer hem points down outside the bowl.
  function panel(s,t,lift=0){
    const z=-.072+(s-.5)*.389+.018*sin(4*t+s*3)
    const line=.477*Math.sqrt(1-(z/.968)**2)
    const rim=.607+.059*(z/.968)**2
    const a=min(1,max(0,(t-.164)/.225))*PI
    const r=.0345+.008*(1+sin(5.81*PI*s+t*1.32))+.002*cos(33*s-1.4*t)+lift
    const hem=max(0,t-.389)*(.481+.048*cos(PI*s)+.021*sin(7*s))
    const x=17.05+line-.014-r*cos(a)+.002*sin(t*8+s)*t
    return [x,rim-.022+r*sin(a)-hem-max(.164-t,0)*.423,z]
  }
  m.sheet(46,40,(s,t)=>panel(s,t),mat,(s,t)=>[s*.389,t*.512])
  for(const [start,w] of [[.89,.022],[.932,.007],[.954,.007]])
    m.sheet(46,1,(s,t)=>panel(s,start+w*t,.0017),stripe,(s,t)=>[.39*s,w*.5*t])
  for(const side of [0,1]){
    m.path(Array.from({length:35},(_,i)=>panel(side,i/34)),.0027,mat,false,38,6)
    m.path(Array.from({length:35},(_,i)=>panel(i/34,side)),.0023,stripe,false,40,5)
  }
}

export function bath(m,move,{position,detail,tint}){
  // Brushed bronze slots in the drain catch the light off the bath.
  for(let i=0;i<position.count;i++){
    if(detail.getX(i)===4&&abs(position.getX(i)-17.766)<.025&&position.getY(i)<.008&&abs(position.getZ(i)+.156)<.79){
      tint.setXYZ(i,.647,.549,.401)
      detail.setY(i,.249)
    }
  }
  terry(m)
  move([18.4,.4375,.84],[18.413,.4369,.821],-.361,within(.18,.165,.16))
  move([16.563,.531,-3.373],[16.631,.531,-3.251],-1.364,within(.057,.243,.051))
  move([18.377,.778,3.18],[18.414,.7775,3.135],.872,within(.046,.124,.047))
  const y=.7775,glass=glaze('875138')
  m.group(19.223,y,3.16,.462,()=>{
    m.turn(0,0,0,[[.03,0],[.045,.006],[.045,.076],[.041,.089],[.019,.1],[.018,.117]],glass,24)
    m.turn(0,.024,0,[[.0454,0],[.0454,.042]],cream,24)
    m.pipe([0,.112,0],[0,.135,0],.021,c.brass,.021,16)
    m.pipe([0,.131,0],[0,.166,0],.011,c.matte,.009,16)
    m.ball(0,.165,0,.009,.008,.009,c.matte,0,12)
  })
  dish(m,19.454,y,3.088,.093,c.jade)
  m.ball(19.457,y+.03,3.088,.06,.0202,.033,c.stoneware,.21,24)
  // Flecks only on the brushed stone counter, outside the basin's foot.
    for(let j=0;j<14;j++){
      const x=19.114+.067*m.random(),z=3.096-.099*m.random(),r=.002+.006*m.random()
      m.ball(x,y+.00129,z,r,.0013,r*.8,finish('tea','a39280',1,.79),j,8)
    }
}

function remote(m){
  m.box(0,.007,0,.048,.014,.182,c.ebony,.006,0,2)
  m.box(0,.014,.012,.043,.002,.148,c.matte,.0008)
  m.pipe([0,.015,-.029],[0,.017,-.029],.019,c.satin,.019,22)
  m.pipe([0,.017,-.029],[0,.018,-.029],.012,c.matte,.012,18)
  m.box(-.012,.016,-.072,.009,.003,.009,rust,.0012)
  for(let j=0;j<3;j++)for(const d of [-1,0,1]){
    m.box(.012*d,.016,.009+j*.014,.009,.003,.008,j===1?c.satin:c.ink,.0013)
  }
  for(const d of [-1,1])m.box(.011*d,.016,.064,.009,.003,.026,c.satin,.0012)
}

function popcorn(m){
  const glaze1=glaze('984c39'),butter=paper('f1ca7c')
  m.turn(0,0,0,[[.048,0],[.064,.004],[.082,.017],[.111,.073],[.119,.113],
    [.115,.118],[.109,.113],[.101,.078],[.092,.063]],glaze1,32)
  m.turn(0,.113,0,[[.119,0],[.118,.005],[.11,.006],[.109,0]],cream,32)
  disk(m,0,.093,0,.104,butter,28)
  for(let i=0;i<56;i++){
    const t=(i+.5)/56,r=.092*Math.sqrt(t),a=i*2.4
    const x=r*cos(a),z=r*sin(a),y=.128-.035*t+.006*m.random()
    const tint=i%6?cream:butter
    m.ball(x,y-.009,z,.014,.017,.014,tint,0,8)
    for(let j=0;j<2;j++){
      m.ball(x+.01*cos(a+j*3),y+.004*m.random(),z+.008*sin(a+j*3),.011,.012,.009,tint,a+j,7)
    }
  }
}

export function cinema(m,move){
  for(const [oldX,oldZ,x,z,yaw] of [[17.633,.262,17.636,.245,.021],[18.351,.374,18.351,.321,-.035],[19.069,.262,19.065,.291,-.013]]){
    move([oldX,.01,oldZ],[x,.01,z],yaw,within(.34,.392,.552))
  }
  m.group(18.351,0,.321,-.035,()=>{
    drape(m,0,.3845,.4745,.444,.737,.167,.072,fabric('b6744f'),flax,.193)
  })
  m.group(19.106,.3845,.429,.131,()=>popcorn(m))
  m.group(19.8075,.732,-.915,.135,()=>remote(m))
  // A lidded tumbler stands on the black disk inside one brass cup ring.
  m.group(18.8365,.737,-.658,-.42,()=>{
    m.turn(0,0,0,[[.029,0],[.035,.003],[.044,.136],[.042,.162],[.04,.164]],c.jade,26)
    m.turn(0,.156,0,[[.042,0],[.046,.004],[.046,.012],[.043,.016],[.036,.016]],c.brass,26)
    disk(m,0,.172,0,.036,c.ink,26)
    m.path([[.003,.172,0],[.009,.223,0],[.014,.236,.002],[.029,.249,.014]],.0034,c.satin,false,9,6)
  })
}

function palette(m){
  // Real thumb hole and bevel around the palette, just above the round stool.
  const shape=new T.Shape()
  shape.moveTo(.198,.004)
  shape.bezierCurveTo(.214,.131,.081,.176,-.047,.138)
  shape.bezierCurveTo(-.217,.117,-.26,-.033,-.172,-.089)
  shape.bezierCurveTo(-.08,-.149,-.033,-.059,.031,-.105)
  shape.bezierCurveTo(.148,-.18,.191,-.099,.198,.004)
  const hole=new T.Path()
  hole.absellipse(.112,-.061,.032,.022,0,tau,true,.31)
  shape.holes.push(hole)
  const base=new T.ExtrudeGeometry(shape,{curveSegments:16,depth:.008,bevelEnabled:true,bevelSegments:2,bevelSize:.002,bevelThickness:.002})
  m.part(base,new T.Matrix4().makeRotationX(-PI/2).setPosition(0,.002,0),c.elm)
  const oils=['b55239','d48b35','e4cb8a','efead3','4a775c','25616c','38456c','583537'].map(glaze)
  for(let i=0;i<8;i++){
    const a=-.014+i*.456,x=.158*cos(a),z=-.101*sin(a)
    m.ball(x,.015,z,.021,.009,.016,oils[i],a,12)
    m.ball(x+.005,.021,z-.004,.011,.006,.009,oils[i],2*a,8)
    m.sheet(12,3,(s,t)=>{
      const r=.04*s
      return [x-r*cos(a)+.011*sin(t*3)*sin(a),.0125+.0008*sin(t*9),z+r*sin(a)+.011*t*cos(a)]
    },oils[i])
  }
  for(let i=0;i<4;i++){
    m.ball(.012+.015*i,.0129,-.024+.006*i,.026,.0018,.011,oils[4+i%2],.613-i*.48,10)
  }
  m.group(-.05,.0187,.072,.069,()=>{
    m.pipe([-.189,0,0],[.034,0,0],.004,c.wenge,.006,9)
    m.pipe([.034,0,0],[.071,0,0],.0068,c.satin,.0068,9)
    m.pipe([.071,0,0],[.109,0,0],.007,oils[4],.001,9)
  })
}

export function studio(m,move){
  move([19.64,.895,-3.37],[19.668,.895,-3.373],-.24,(x,y,z,k)=>k!==3&&abs(x)<.208&&abs(z)<.113&&y>-.0001&&y<.175)
  // All four feet clear the rug fringe, keeping the palette level.
  move([18.476,0,.796],[18.466,0,.914],.039,(x,y,z,k)=>
    abs(x)<.289&&abs(z)<.288&&y>-.0001&&y<.634&&k!==13&&(k!==2||y>.039))
  m.group(18.466,.624,.914,.714,()=>palette(m))
  m.group(20.106,0,1.596,-.07,()=>{
    // A brush rag over the front lip, well clear of the pigment tray.
    m.group(-.454,.8725,.4085,0,()=>{
      drape(m,0,0,0,.218,.065,.125,.008,fabric('c0b19a'),petrol,.015)
    })
    for(const [x,z,r] of [[-.116,-.099,.013],[-.169,-.143,.008],[-.157,-.185,.005],[-.198,-.19,.009],[-.104,-.121,.004]]){
      m.ball(x,.8731,z,r,.0013,r*.67,glaze('426369'),.728,8)
    }
  })
}

export function landing(m){
  // A folded umbrella hangs by its handle just inside the wall clearance.
  // No floor prop or stand projects into the stair landing.
  const fabric1=fabric('394d55'),fabric2=fabric('46545b')
  // The crook is the only part the hand holds: it takes the wear, while the
  // folded canopy and shaft keep their clean finish.
  const grip=leather('5c3e29',1.25,.44),collar=leather('4a3020',1.25,.36)
  m.group(23.51,0,-15.32,-PI*.5,()=>{
    m.box(0,1.612,.014,.855,.087,.028,c.walnut,.009)
    for(const x of [-.32,-.114,.112,.316]){
      m.pipe([x,1.612,.028],[x,1.612,.126],.013,c.brass,.012,12)
      m.pipe([x,1.612,.119],[x,1.612,.139],.023,c.brass,.023,14)
    }
    m.group(-.05,1.605,.087,0,()=>{
      m.path([[-.122,-.053,0],[-.122,-.016,0],[-.102,.016,0],[-.065,.035,0],
        [-.027,.026,0],[-.001,-.011,0],[0,-.181,0]],.015,grip,false,25,9)
      m.pipe([0,-.161,0],[0,-.978,0],.007,c.satin,.006,12)
      m.pipe([0,-.948,0],[0,-1.013,0],.01,c.matte,.006,10)
      for(let i=0;i<8;i++){
        const surface=(s,t)=>{
          const a=(s+i)*PI/4+.41*t
          const r=(.011*t+.052*(1-t))*(1+.206*sin(s*tau)+.106*cos(a*3+5*t))
          return [r*cos(a),-.17-.029*sin(PI*s)*(1-t)-.781*t,r*sin(a)]
        }
        m.sheet(7,16,surface,i%3?fabric1:fabric2)
        m.path(Array.from({length:9},(_,q)=>surface(0,q/8)),.0017,fabric2,false,11,5)
      }
      m.turn(0,-.398,0,[[.052,0],[.053,.028]],collar,22)
      m.ball(0,-.384,.053,.006,.006,.003,c.brass,0,10)
    })
  })
}
