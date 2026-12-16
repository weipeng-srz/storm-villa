import {finish} from '../Scene/interiorModel.js'
import t,{tube,torus,drum,outwardSheet,outwardTurn,pi,tau} from './GymFinishes.js'
const chalk=finish('porcelain','dedace',.73,.29)
const cork=finish('rock','a87f57',.67,.016)
const moss=finish('cloth','425244',1.87,.13)
const dusty=finish('cloth','927267',1.47,.17)
const faded=finish('cloth','63787a',2.2,.15)
const spruce=finish('metal','354844',1,.26)
const canvas=finish('cloth','bcad97',1.41,.16)
// Rubber exercise ball: keep it out of the leather branch (cloth gloss>.315).
const ballFinish=finish('paper','737f75',2.18,.36)
const blackened=finish('metal','342c2b',1,.42)
const {sin,cos}=Math

function flask(m,x,y,z,rot,mat){
  m.group(x,y,z,rot,()=>{
    const surface=[[.032,0],[.035,.002],[.036,.006],[.036,.012],[.035,.014],[.035,.153],
      [.035,.164],[.033,.172],[.028,.178],[.021,.182],[.019,.183],[.019,.192]]
    m.turn(0,0,0,surface,mat,28)
    m.turn(0,.188,0,[[.02,0],[.021,.003],[.022,.009],[.022,.013],[.02,.015]],t.inox,24)
    m.turn(0,.195,0,[[.022,.004],[.023,.009],[.023,.029],[.02,.031],[0,.033]],t.black,24)
    for(let k=0;k<28;k++){
      const a=k*tau/28
      m.box(.023*sin(a),.214,.023*cos(a),.0026,.014,.001,t.rubber,0,a)
    }
    m.path([[-.014,.213,.018],[-.024,.228,.028],[0,.254,.035],[.023,.228,.028],[.015,.214,.018]],.0026,t.rubber)
    for(const y of [.047,.052,.056])m.box(0,y,.035,.007,.00087,.001,t.raw)
  })
}

function rolledTowel(m,x,y,z,rot,mat,tint){
  m.group(x,y,z,rot,()=>{
    // Soft elliptical roll and an irregular trace of its inner winding.
    const outer=(q,v)=>{
      const a=tau*q
      const r=.064+.0017*sin(18*v+2.8*a)+.0019*sin(3*a+v)
      return [r*sin(a),r*cos(a)*.882,.293*(v-.5)+.004*sin(4*a+v)+.003*sin(13*a+2*v)]
    }
    outwardSheet(m,29,16,outer,mat,(s,t)=>[.396*s,.293*t])
    for(const s of [-1,1]){
      drum(m,0,0,s*.143,.054,.003,mat,21)
      const spiral=(u,v)=>{
        const a=tau*4.28*u,r=.011+.048*u+.0118*(v-.5)
        return [r*sin(a),r*cos(a)*.884,s*(.147+.0025*sin(a*2.47)+.0021*sin(a*.47)+.003*sin(pi*v))]
      }
      // Each end spiral faces out of its own end of the roll.
      if(s<0)outwardSheet(m,98,4,spiral,mat)
      else m.sheet(98,4,spiral,mat)
      const band=(q,v)=>{
        const [x,y,z]=outer(q,.5+s*(.39+v*.013))
        return [x*1.018,y*1.019,z]
      }
      // The stripe's z slope flips with s, so only the far end is inside-out.
      if(s>0)outwardSheet(m,32,2,band,tint)
      else m.sheet(32,2,band,tint)
    }
  })
}

function windowSeat(m,lights){
  m.group(18.305,0,25.619,0,()=>{
    for(const x of [-1.064,.832]){
      m.box(x,.162,0,.119,.321,.41,t.trim,.013)
      m.box(x,.011,0,.124,.022,.432,t.bronze,.005)
      m.box(x,.285,0,.229,.059,.457,t.oak,.009)
    }
    m.box(0,.279,0,2.305,.088,.193,t.smoked,.012)
    m.box(0,.356,0,2.583,.078,.522,t.oak,.017,0,2)
    m.box(-.257,.416,0,1.961,.058,.495,t.canvas,.023)
    m.box(-.267,.461,0,1.945,.072,.487,canvas,.029,0,2)
    m.box(-.273,.472,-.242,1.881,.003,.0028,t.towelStripe,.001)
    m.box(.052,.298,-.19,1.377,.012,.008,t.diode,.003)
    lights.push([18.34,.235,25.386,.186*1.58,0,.12])
    // Slipped terry cloth. The upper face falls into two folds over the
    // front corner of the cushion. A turned hem traces the outer edge.
    const cloth=(u,v,offset=0)=>{
      const out=Math.max(0,v-.55),x=.213+.517*u+.093*v+.021*sin(u*11+v*2)*out
      const wave=.014*sin(16*u+1.1*v)+.006*sin(26*u+1.8*v)+.004*sin(43*u+3*v)
      const arc=Math.min(1,out/.132)*pi*.5
      const drop=(1-cos(arc))*.055+Math.max(0,v-.682)*(.739+.127*cos(11*u))
      const y=.529+wave*(1.-.79*sin(arc))+.004*sin(v*10+u*2)-drop+offset*cos(arc)
      const z=.144-.619*Math.min(.55,v)-.061*sin(arc)-(.024+.98*wave)*sin(arc)-offset*sin(arc)
      return [x,y,z]
    }
    m.sheet(52,31,(u,v)=>cloth(u,v),t.towel,(u,v)=>[u*.45,v*.69])
    for(const h of [.892,.922,.961]){
      m.sheet(50,2,(u,v)=>cloth(u,h+.008*v,.0021),t.towelStripe)
    }
    for(const sign of [0,1]){
      m.path(Array.from({length:34},(_,j)=>cloth(sign,j/33)),.0031,t.towel,false,38)
      m.path(Array.from({length:53},(_,j)=>cloth(j/52,sign)),.0032,t.towel,false,55)
    }
    flask(m,1.079,.395,-.117,-.6,spruce)
    m.box(.976,.401,.085,.145,.011,.078,t.black,.004,.427)
    m.box(.976,.407,.085,.132,.002,.067,t.screen,.0009,.427)
    m.ball(1.022,.409,.064,.003,.0005,.003,t.inox)
    rolledTowel(m,-.984,.553,.019,-.286,t.towel,t.towelStripe)
    rolledTowel(m,-.852,.553,.049,-.25,dusty,t.towel)
  })
}

function mobility(m){
  m.group(20.911,0,23.185,-.168,()=>{
    const body=(u,v,d=0)=>{
      const edge=v**6+.7*(1-v)**7
      return [(u-.5)*.725,.0073+.00112*sin(33*v+u*.54)+.019*edge*(.5+.44*sin(6*u+.1))+d,
        (v-.5)*1.959+.0029*sin(u*7.74)]
    }
    outwardSheet(m,16,78,body,moss,(u,v)=>[u*.721,v*1.954])
    for(const j of [0,1]){
      // The short drop skirt at each edge faces away from the mat; on the
      // far edges the parameter order makes the winding point inward.
      const end=(u,v)=>body(u,j,-.006*v),side=(u,v)=>body(j,u,-.006*v)
      if(j)outwardSheet(m,13,2,end,t.grip)
      else m.sheet(13,2,end,t.grip)
      if(j) m.sheet(77,2,side,t.grip)
      else outwardSheet(m,77,2,side,t.grip)
      m.sheet(50,1,(v,u)=>body(.5+.46*(j*2-1)+.004*u,v,.0011),faded)
    }
    m.sheet(49,1,(u,v)=>body(.5+.003*v,.133+.756*u,.001),t.canvas)
    for(const y of [.121,.22,.789,.879]){
      outwardSheet(m,8,1,(u,v)=>body(.271+.458*u,y+.001*v,.0012),t.canvas)
    }
    for(const j of [-1,1]){
      const mark=(u,h)=>body(.5+(u-.5)*.344,.512+j*.061*sin(pi*u)+h,.0017)
      outwardSheet(m,32,2,(u,v)=>mark(u,v*.0013),t.canvas)
    }
    // A worn cork block and a second block left on its side.
    m.box(-.217,.052,.747,.133,.082,.214,cork,.015,.257,2)
    m.box(-.211,.133,.739,.134,.082,.214,cork,.015,.142,2)
    m.box(-.167,.052,.643,.044,.013,.013,t.trim,.003,.257)
    m.group(.127,.014,.726,-.274,()=>{
      for(const s of [0,1]){
        outwardSheet(m,49,3,(u,v)=>{
          const a=u*tau,r=.091+.01*sin(4*a)+.003*s
          return [r*cos(a),v*.026+.007+.003*cos(3*a),r*sin(a)*1.11]
        },dusty)
      }
    })
  })
  // Hollow rings around the ball follow its changing latitude and stop
  // at the valve. The underside is slightly flattened where it rests.
  m.group(21.84,.372,25.352,[.144,.39,-.196],()=>{
    m.ball(0,0,0,.372,.37,.372,ballFinish,0,58)
    for(let j=-14;j<=14;j++){
      const angle=j*.091
      torus(m,0,0,.372*sin(angle),.372*cos(angle),.00129,t.towelStripe,0,58,4)
    }
    drum(m,0,0,.371,.027,.0033,moss)
    drum(m,0,0,.375,.006,.004,t.inox,16)
  })
  m.group(16.012,.014,19.303,.117,()=>{
    m.turn(0,0,0,[[0,0],[.185,0],[.198,.016],[.206,.342],[.209,.365],[.195,.366],[.19,.057],[0,.043]],t.trim,28)
    for(let i=0;i<19;i++)m.box(.201*sin(i*tau/19),.19,.201*cos(i*tau/19),.008,.327,.004,t.bronze,0,i*tau/19)
    for(const [x,z,h,mat] of [[-.092,.046,.769,faded],[.085,.047,.734,dusty],[.031,-.096,.648,t.grip]]){
      m.group(x,.046,z,[z*.955,0,-x*.796],()=>{
        m.turn(0,0,0,[[.071,0],[.071,h],[.064,h],[.063,.014]],mat,22)
        for(let j=0;j<4;j++){
          const q=.068-.012*j
          m.turn(0,0,0,[[q,h-.045],[q,h+.005-j*.001],[q-.007,h+.005-j*.001],[q-.007,h-.045]],mat,20)
        }
        m.turn(0,h*.72,0,[[.073,0],[.073,.022],[.07,.023]],t.rubber,22)
      })
    }
  })
}

function shelfPlants(m){
  const sage=finish('leaf','5f8749',1,.29)
  const yellow=finish('leaf','89a753',1,.227)
  const young=finish('leaf','71a869',1,.19)
  const aged=finish('leaf','3d7148',1,.21)
  const pot=finish('stone','948274',.539,.19)
  const ceramic=finish('porcelain','556351',1,.62)
  // A trailing pothos cascades over one end of the shelf.
  m.group(-.711,2.123,.125,.037,()=>{
    m.turn(0,0,0,[[0,0],[.081,0],[.098,.125],[.098,.132],[.087,.138],[.085,.102],[0,.104]],pot,28)
    outwardTurn(m,0,.126,0,[[0,0],[.087,0],[.087,-.009]],t.smoked,24)
    for(let i=0;i<5;i++){
      const side=i%2?1:-1,d=.136+.16*m.random()
      const stem=u=>{
        const x=side*(.014+u*d+.028*sin(6*u+i*3))
        const h=.137+.084*sin(3.22*u)+.027*i*sin(pi*u)
        const drop=i>2?0:.221*(1-i*.19)*Math.max(0,(u-.427)/.573)**1.25
        return [x,h-drop,.218*u+.036*sin(i+.78*u)]
      }
      m.path(Array.from({length:13},(_,j)=>stem(j/12)),.0025,aged,false,15)
      for(let j=1;j<=6;j++){
        const [x,y,z]=stem(j/6)
        const sense=j%2===1?1:-1,w=.035+.013*m.random(),h=.067+.044*m.random()
        outwardSheet(m,8,12,(u,v)=>{
          const k=2*u-1,sw=w*k*sin(pi*v)**.61*(1.15-.58*v)
          return [x+sense*h*v*.529+sw,y+.018*sin(pi*v)+.009*k*k-h*v*(i>2?.271:.823),
            z+h*v*.495-sw*sense*.373+.012*sin(pi*v)]
        },j===6?young:(j+i)%3===0?aged:sage)
      }
    }
  })
  // Low glazed bowl with a small succulent rosette opening toward the
  // room. The outer leaves are thicker and begin to droop.
  m.group(.572,2.123,.109,-.184,()=>{
    m.turn(0,0,0,[[0,0],[.083,0],[.11,.021],[.122,.064],[.116,.081],[.104,.081],[.104,.04],[0,.026]],ceramic,36)
    outwardTurn(m,0,.068,0,[[0,0],[.112,0],[.11,-.014]],t.smoked,24)
    for(let i=0;i<29;i++){
      const a=i*2.399+.228*m.random(),q=1-i/29
      const r=.119*q+.029,h=.136-.07*q+.026*m.random(),w=.012+.018*q
      // The closed leaf tube is built with its upper half facing down; flip.
      outwardSheet(m,10,14,(u,v)=>{
        const ridge=sin(pi*v)**.713,span=w*ridge*cos(u*tau)
        const bend=r*v+.018*sin(pi*v)
        const y=.069+h*v+.044*sin(pi*v)+.009*ridge*sin(u*tau)
        return [cos(a)*bend-sin(a)*span,y,sin(a)*bend+cos(a)*span]
      },i>24?yellow:i%3===1?young:aged)
    }
  })
}
function drinks(m,lights){
  m.group(23.417,0,24.889,-pi*.5,()=>{
    m.box(0,.068,.154,1.792,.136,.388,t.smoked,.011)
    m.box(0,.47,.211,1.898,.715,.517,t.oak,.013)
    for(let j=0;j<4;j++){
      m.box((j-1.5)*.469,.459,.478,.464,.66,.031,j===3?t.trim:t.ash,.006)
      m.box((j-1.5)*.469,.759,.497,.413,.007,.009,t.bronze,.002)
      m.box((j-1.5)*.469,.805,.49,.464,.027,.01,t.black,.003)
    }
    m.box(0,.845,.228,1.927,.063,.594,t.stone,.012,0,2)
    m.box(0,1.119,-.014,1.888,.493,.05,t.stone,.009)
    m.box(0,1.646,.118,1.861,.046,.391,t.trim,.009)
    m.box(.034,1.615,.253,1.62,.009,.018,t.diode,.004)
    m.box(.037,2.104,.086,1.813,.038,.323,t.oak,.007)
    // Filtered-water tap and slotted stainless drip tray.
    m.turn(-.473,.877,.141,[[.049,0],[.048,.009],[.018,.016],[.018,.247],[.017,.258]],t.raw,24)
    m.path([[-.473,1.103,.141],[-.473,1.213,.163],[-.473,1.241,.219],[-.473,1.222,.294],
      [-.473,1.166,.314]],.016,t.inox,false,28,12)
    m.turn(-.473,1.147,.314,[[.016,0],[.019,.001],[.019,.021],[.016,.022]],blackened,18)
    m.box(-.473,.882,.328,.284,.01,.234,t.raw,.004)
    for(let j=0;j<24;j++){
      m.box(-.473+.0108*(j-11.5),.8872,.328,.0068,.0018,.199,t.black)
    }
    m.turn(-.333,.878,.162,[[.021,0],[.022,.069],[.019,.076],[0,.076]],t.inox,16)
    tube(m,[-.334,.947,.165],[-.314,.954,.233],.004,t.bronze)
    for(const [x,y,z] of [[-.183,.877,.397],[-.658,.877,.23],[-.048,1.669,.187],[.156,1.669,.074],[.23,1.669,.218]]){
      m.turn(x,y,z,[[.035,0],[.035,.008],[.041,.093],[.039,.094],[.035,.091],[.031,.014],[0,.014]],chalk,26)
    }
    for(const [x,y,z,mat] of [[.107,.877,.181,spruce],[.247,.877,.266,t.inox],[.772,.877,.127,t.black],
      [-.624,1.671,.142,t.raw],[-.458,1.671,.124,t.black],[-.314,1.671,.091,spruce]]){
      flask(m,x,y,z,m.random()*tau,mat)
    }
    for(const [x,y,z,a,mat] of [[.46,.935,.245,.063,t.towel],[.596,.935,.224,-.01,t.towel],
      [.532,1.038,.229,.017,dusty],[.546,1.729,.116,.027,t.towel],[.683,1.73,.108,-.012,t.towel]]){
      rolledTowel(m,x,y,z,a,mat,t.towelStripe)
    }
    shelfPlants(m)
    // Under-cabinet strip sits 21.5cm above the counter: the source radius
    // must clear that surface (stop = 1.45 * .16 = .232 > .225).
    lights.push([22.952,1.544,24.927,.383*1.58,0,.16])
  })
}
export function recovery(m,lights){
  windowSeat(m,lights)
  mobility(m)
  drinks(m,lights)
}
