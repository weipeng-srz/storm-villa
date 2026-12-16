import {finish} from '../Scene/interiorModel.js'
import t,{tube,drum,bolt,torus,seven,outwardSheet,pi} from './GymFinishes.js'

const skin=finish('paper','252932',1,.48)
const insert=finish('metal','757f84',1,.31)
const marking=finish('paper','cac6bc',1,.24)
const lacquer=finish('porcelain','716f65',1,.08)
const elastic=finish('cloth','4a6b5a',2.1,.17)
function dumbbell(m,kg){
  const r=.047+Math.sqrt(kg)*.0142
  const d=.036+kg*.003
  const len=.081+d*.5
  drum(m,0,0,0,.0152,.174,t.inox,18)
  drum(m,0,0,0,.0166,.107,insert,18)
  for(const s of [1,-1]){
    drum(m,0,0,.071*s,.025,.018,t.chrome,22)
    drum(m,0,0,s*len,r,d,skin,26)
    for(const side of [-1,1])torus(m,0,0,s*len+side*(d*.5-.0054),r-.002,.0058,t.tyre,0,26,4)
    drum(m,0,0,s*(len+.5*d+.001),r*.793,.0024,insert,26)
    drum(m,0,0,s*(len+.5*d+.0028),r*.718,.0017,t.rubber,22)
    // The numeral on each end follows its own turning angle.
    const angle=(m.random()-.5)*.167
    m.group(0,0,s*(len+.5*d+.00398),[0,s>0?0:pi,angle],()=>{
      seven(m,0,0,0,kg,r*.47,marking,.00074)
      m.box(0,-r*.365,.00004,r*.341,r*.023,.00053,kg>16?t.bronze:t.raw)
    })
  }
}
function rack(m){
  // Lower tier is set forward to allow a hand behind the upper rail.
  m.group(17.79,.014,19.258,0,()=>{
    for(const x of [-1.311,.038,1.311]){
      m.box(x,.026,.02,.081,.052,.616,t.black,.008)
      m.box(x,.46,-.053,.062,.866,.067,lacquer,.012,[-.224,0,0])
      for(const z of [-.211,.247])m.box(x,.008,z,.088,.016,.108,t.tyre,.005)
      for(const [y,z] of [[.364,.114],[.808,-.107]]){
        m.box(x,y-.037,z,.057,.049,.385,t.black,.005)
        tube(m,[x,y-.183,z-.059],[x,y-.047,z+.097],.018,insert)
      }
    }
    const paired=[2,2,4,4,6,6,8,8,10,10]
    for(const [y,z,weights] of [[.364,.114,[12,12,14,14,16,16,18,18,20,20]],[.808,-.107,paired]]){
      for(const side of [-1,1]){
        m.box(0,y-.01,z+side*.114,2.739,.066,.046,t.powder,.009)
        m.box(0,y+.019,z+side*.114,2.655,.016,.056,t.tyre,.006)
        if(side===1){
          m.box(0,y-.018,z+.137,2.673,.012,.003,t.bronze)
          for(const x of [-1.311,.038,1.311])bolt(m,x,y-.008,z+.139)
        }
      }
      for(let j=0;j<weights.length;j++){
        const kg=weights[j]
        const x=(j-4.5)*.25+(j%2?-.012:.012)
        for(const side of [-1,1]){
          m.box(x,y+.028,z+side*.114,.157,.026,.069,t.rubber,.008)
          for(const sign of [-1,1])
            m.box(x+sign*.082,y+.036,z+side*.114,.037,.035,.058,t.black,.005,[0,0,.429*sign])
        }
        let pitch=(m.random()-.5)*.07
        if(j===3&&kg===4)continue
        if(j===4&&kg===16)continue
        const r=.047+Math.sqrt(kg)*.0142
        m.group(x,y+.042+r,z,pitch,()=>dumbbell(m,kg))
      }
    }
  })
  m.group(19.878,.014+.047+Math.sqrt(16)*.0142,20.95,.2,()=>dumbbell(m,16))
  m.group(20.081,.014+.047+Math.sqrt(4)*.0142,20.806,.07,()=>dumbbell(m,4))
}
function adjustableBench(m){
  m.group(18.512,.014,20.676,-.143,()=>{
    const pad=(len,w)=>{
      m.box(0,-.025,0,len-.055,.046,w-.08,t.black,.016)
      m.box(0,.031,0,len,.084,w,t.leather,.038,0,3)
      for(const s of [1,-1]){
        m.path([[-len*.5+.012,.049,s*(w*.5-.016)],[-len*.5+.062,.061,s*(w*.5-.013)],
          [0,.062,s*(w*.5-.014)],[len*.5-.062,.061,s*(w*.5-.013)],[len*.5-.012,.049,s*(w*.5-.016)]],
          .00151,t.welt,false,19)
      }
    }
    for(const x of [-.673,.723]){
      m.box(x,.048,0,.133,.084,.506,t.black,.014)
      for(const s of [1,-1]){
        m.box(x,.026,s*.211,.147,.052,.102,t.tyre,.009)
        if(x<0){
          drum(m,x-.067,.063,s*.161,.049,.038,t.tyre,23)
          bolt(m,x-.067,.063,s*.181,s,.012)
        }
      }
    }
    m.box(-.002,.11,0,1.493,.084,.095,lacquer,.016)
    m.box(-.011,.155,0,1.114,.015,.118,t.black,.004)
    m.box(.736,.117,0,.361,.054,.067,t.black,.017,[0,0,.175])
    m.box(.858,.151,0,.074,.053,.256,t.grip,.019)
    m.box(.229,.234,0,.105,.244,.116,t.powder,.016,[0,0,-.12])
    m.box(.571,.25,0,.101,.257,.094,t.powder,.015,[0,0,-.38])
    for(const s of [1,-1]){
      for(let k=0;k<8;k++){
        const x=-.613+k*.093
        m.box(x,.164,.052*s,.038,.043,.024,t.inox,.004,[0,0,-.211])
        bolt(m,x,.163,.064*s,s,.005)
      }
      tube(m,[-.406,.178,s*.063],[-.169,.56,s*.063],.021,lacquer)
      bolt(m,-.406,.178,s*.085,s,.014)
      bolt(m,-.169,.56,s*.085,s,.014)
      m.box(.219,.343,s*.093,.198,.067,.024,t.black,.012,[0,0,-.337])
      bolt(m,.236,.342,.109*s,s,.018)
    }
    drum(m,.233,.339,0,.032,.237,t.inox)
    m.group(.214,.35,0,[0,0,-.543],()=>{
      m.box(-.503,-.022,0,1.022,.067,.118,t.powder,.015)
      m.group(-.557,.032,0,0,()=>pad(1.05,.327))
    })
    m.group(.496,.375,0,[0,0,.067],()=>pad(.447,.327))
    drum(m,.218,.264,.084,.014,.096,t.chrome)
    drum(m,.218,.264,.134,.023,.022,t.sprint)
  })
}

function wallBars(m) {
  m.group(20.855,.014,19.051,0,()=>{
    for(const s of [-1,1]){
      m.box(s*.368,1.231,0,.061,2.452,.119,t.oak,.011)
      for(const y of [.276,1.193,2.215]){
        m.box(s*.368,y,-.138,.043,.074,.229,t.powder,.006)
        m.box(s*.368,y,-.215,.089,.124,.019,t.black,.004)
        bolt(m,s*.368,y,.058,1,.012)
      }
      m.box(s*.368,2.413,.11,.061,.111,.323,t.oak,.018)
    }
    for(let i=0;i<12;i++){
      const y=.164+.184*i
      tube(m,[-.362,y,.036],[.362,y,.036],.0195,t.oak,20)
    }
    tube(m,[-.368,2.415,.243],[.368,2.415,.243],.023,t.oak,20)
    for(const [x,y,len,mat] of [[-.24,1.451,.704,t.accent],[-.124,1.453,.56,t.grip],[.204,1.82,.917,elastic]]){
      const band=(u,v)=>{
        const a=2*pi*u
        return [x-.071*(1-Math.cos(a))*.5+.029*Math.sin(a)+.018*Math.sin(a*.52),
          y+Math.cos(a)*len*.5-len*.5+.027+.016*Math.sin(.84*a),.039+.042*Math.sin(a)+.029*v+.004*Math.cos(a*3.79)]
      }
      outwardSheet(m,61,3,band,mat)
      outwardSheet(m,61,3,(u,v)=>{let p=band(u,v);p[0]+=.004;return p},mat)
    }
  })
}

function cableTrainer(m){
  m.group(23.27,0,22.426,-pi*.5,()=>{
    // Pair of separate weighted stacks. Guides pass through the slightly
    // chamfered plates; pulley sheaves and cables both run in the same plane.
    m.box(0,.061,.106,1.866,.11,.281,t.black,.018)
    m.box(0,2.21,.106,1.866,.114,.263,t.powder,.013)
    m.box(0,2.19,.247,1.697,.03,.017,t.bronze,.005)
    for(const s of [-1,1]){
      const x=.727*s
      m.box(x,.053,.266,.348,.106,.661,t.black,.026)
      // Sink the rubber foot 3mm into the floor; at y=4.44 its underside
      // would be coplanar with the weight-stack base above it.
      m.box(x,.024,.523,.364,.054,.121,t.tyre,.015)
      m.box(x+s*.144,1.127,.13,.059,2.142,.192,lacquer,.013)
      for(const y of [.5,1.764,2.128]){
        m.box(x+s*.113,y,.004,.062,.072,.242,lacquer,.007)
      }
      for(const dx of [-.072,.072])tube(m,[x+dx,.078,.095],[x+dx,2.183,.095],.012,t.inox)
      const count=16
      for(let j=0;j<count;j++){
        const y=.157+j*.044
        m.box(x,y,.103,.239,.041,.147,skin,.007)
        m.box(x+.067*s,y,.177,.053,.019,.002,t.powder)
        drum(m,x,y,.178,.008,.004,t.black,12)
        if(j%3===0)seven(m,x+.067*s,y,.179,5*(count-j),.011,marking)
      }
      const pin=.157+(s===1?11:13)*.044
      drum(m,x,pin,.193,.007,.033,t.inox)
      drum(m,x,pin,.214,.016,.013,t.sprint)
      m.path([[x,pin,.219],[x+.031*s,pin-.152,.228],[x+.062*s,pin-.21,.218],
        [x+.108*s,pin-.073,.212],[x+.109*s,.839,.168]],.002,t.black,false,25)
      // Height indexed post and captive orange adjustment pin.
      m.box(x-.185*s,1.107,.306,.065,2.128,.068,t.raw,.011)
      for(let j=0;j<31;j++){
        const y=.163+.062*j
        drum(m,x-.185*s,y,.34,.007,.0018,t.shadow,10)
        if(j%4===0)m.box(x-.204*s,y,.34,.012,.002,.001,t.inox)
      }
      const cy=s>0?1.313:1.067
      m.box(x-.185*s,cy,.305,.124,.192,.162,t.black,.012)
      drum(m,x-.185*s,cy+.048,.407,.019,.052,t.bronze)
      drum(m,x-.185*s,cy+.048,.433,.02,.022,t.sprint)
      function sheave(u,y,z,size){
        drum(m,u,y,z,size,.048,t.black)
        for(const j of [-1,1])drum(m,u,y,z+.024*j,size*.84,.007,t.raw)
        bolt(m,u,y,z+.028,1,.011,t.chrome)
      }
      const cx=x-.287*s
      sheave(x,2.041,.143,.076)
      sheave(cx,2.041,.143,.067)
      sheave(cx,cy,.382,.055)
      m.box(x-.217*s,cy,.36,.206,.043,.039,t.powder,.005)
      m.path([[x+.074*s,.839,.143],[x+.074*s,2.041,.143],[x+.054*s,2.095,.143],[x,2.115,.143],
        [cx,2.107,.143],[cx-.058*s,2.082,.143],[cx-.069*s,2.042,.143]],.0045,t.tyre,false,25)
      tube(m,[cx-.069*s,2.042,.143],[cx-.055*s,cy,.382],.0045,t.tyre,8)
      m.path([[cx-.055*s,cy,.382],[cx-.037*s,cy-.036,.384],[cx,cy-.057,.391],[cx,cy-.064,.462]],
        .0045,t.tyre,false,12)
      m.ball(cx,cy-.07,.468,.026,.026,.026,t.rubber)
      torus(m,cx,cy-.111,.477,.023,.004,t.chrome)
      m.path([[cx,cy-.124,.478],[cx-.106,cy-.204,.498],[cx-.092,cy-.24,.492],
           [cx+.094,cy-.239,.498],[cx+.1,cy-.21,.491],[cx,cy-.124,.478]],.008,t.inox,false,23)
      tube(m,[cx-.084,cy-.24,.495],[cx+.084,cy-.24,.495],.019,t.grip)
      tube(m,[x,2.176,.099],[x*.84,2.31,.408],.026,t.black)
    }
    tube(m,[-.632,2.306,.4],[.632,2.306,.4],.024,t.inox)
    for(const x of [-.451,-.193,.193,.451])
      tube(m,[x-.085,2.306,.4],[x+.085,2.306,.4],.027,t.grip)
  })
}
export function strength(m){
  rack(m)
  adjustableBench(m)
  wallBars(m)
  cableTrainer(m)
}
