import {finish} from '../Scene/interiorModel.js'
import t,{tube,drum,bolt,torus,seven,outwardSheet,pi,tau} from './GymFinishes.js'

const cinder=finish('porcelain','595f63',1,.073)
const slate=finish('porcelain','252b30',1,.32)
const dull=finish('paper','515356',1,.17)
const tan=finish('cloth','73513b',2.26,.37)

// Seat, running belt and handles are all offset from true axes. In
// particular the flywheel has a common hub, spokes and a separate rim.
function cycle(m) {
  m.group(17.235,.014,21.875,-.126,()=>{
    for(const x of [-.518,.546]){
      m.box(x,.054,0,.096,.071,.588,t.powder,.014)
      for(const s of [1,-1]){
        m.turn(x,0,.262*s,[[.043,.001],[.044,.021],[.037,.031],[.032,.035]],t.tyre,20)
        m.turn(x,.081,.262*s,[[.016,0],[.016,.015],[.012,.019],[0,.02]],t.black,16)
        m.box(x,.054,.285*s,.066,.022,.026,t.bronze,.004)
      }
      m.box(x,.091,0,.128,.041,.115,cinder,.011)
    }
    for(const s of [-1,1]){
      m.group(-.538,.076,.184*s,0,()=>{
        drum(m,-.047,.008,0,.05,.03,t.tyre)
        drum(m,-.047,.008,0,.035,.039,t.raw)
        bolt(m,-.047,.008,s*.02,s)
      })
    }
    const axle=[-.377,.409,0]
    m.group(...axle,0,()=>{
      drum(m,0,0,0,.092,.141,t.bronze)
      drum(m,0,0,0,.269,.027,t.black,54)
      torus(m,0,0,0,.264,.026,cinder,0,60,10)
      for(const s of [-1,1]){
        torus(m,0,0,s*.022,.255,.006,t.inox,0,60)
        torus(m,0,0,.018*s,.213,.0037,t.bronze,0,50)
        drum(m,0,0,.022*s,.057,.015,t.powder)
        for(let i=0;i<6;i++){
          const a=i*pi/3
          tube(m,[.042*Math.sin(a),.042*Math.cos(a),s*.018],
            [.225*Math.sin(a+.158),.225*Math.cos(a+.158),s*.019],.011,t.raw)
        }
      }
    })
    for(const s of [-1,1]){
      // Braced twin fork, BB shell and rear triangle.
      tube(m,[-.514,.079,s*.054],[-.394,.427,.061*s],.026,t.powder)
      tube(m,[-.382,.395,.067*s],[-.318,.759,.055*s],.027,t.black)
      tube(m,[-.327,.733,.057*s],[.086,.327,.047*s],.036,cinder)
      tube(m,[-.518,.083,s*.041],[.126,.274,s*.045],.025,t.black)
      tube(m,[.091,.331,.039*s],[.542,.094,.026*s],.026,t.powder)
      tube(m,[.546,.092,.029*s],[.314,.735,.032*s],.023,t.black)
      drum(m,-.377,.409,.085*s,.026,.022,t.black,16)
      bolt(m,-.377,.409,.096*s,s,.014)
    }
    tube(m,[-.299,.757,0],[.29,.658,0],.041,t.powder)
    tube(m,[-.069,.714,0],[-.053,.805,0],.014,t.inox)
    drum(m,-.067,.718,0,.028,.111,t.black)
    m.turn(-.053,.791,0,[[.025,0],[.035,.009],[.037,.043],[.033,.049],[0,.05]],t.accent,28)
    for(let i=0;i<12;i++){
      const angle=i*pi/6
      tube(m,[-.053+.035*Math.cos(angle),.803,.035*Math.sin(angle)],[-.053+.036*Math.cos(angle),.829,.036*Math.sin(angle)],.0018,cinder,6)
    }
    // Drive-side case encloses the actual crank.
    drum(m,.092,.318,.098,.132,.04,t.black)
    for(const s of [-1,1]){
      drum(m,.092,.318,.097*s,.088,.052,t.powder)
      bolt(m,.092,.318,s*.124,s,.017)
      const x=.092+s*.073,y=.318+s*.144
      tube(m,[.092,.318,.128*s],[x,y,s*.128],.017,cinder)
      drum(m,x,y,.191*s,.012,.137,t.inox)
      m.box(x,y,s*.209,.146,.024,.102,t.black,.006)
      m.box(x-.056,y+.015,s*.209,.031,.008,.098,t.rubber,.003)
      m.path([[x-.046,y+.011,s*.163],[x-.07,y+.064,s*.174],
        [x-.026,y+.091,s*.211],[x-.047,y+.079,s*.246],[x-.05,y+.009,s*.253]],.006,t.saddle,false,16)
      bolt(m,x,y,s*.257,s,.009)
    }
    m.box(-.131,.389,.086,.534,.119,.045,t.black,.021,[0,0,-.19])
    m.box(-.107,.401,.11,.309,.014,.003,t.bronze,.001,[0,0,-.19])
    // Telescoping saddle column with clamp, detent holes and twin rails.
    tube(m,[.092,.312,0],[.306,.751,0],.044,t.powder)
    tube(m,[.106,.32,0],[.404,.965,0],.031,t.inox)
    for(let k=0;k<6;k++)drum(m,.314+k*.0121,.769+.0261*k,.026,.004,.01,t.shadow,10)
    m.box(.29,.736,0,.097,.061,.106,cinder,.011,[0,0,-.44])
    drum(m,.312,.738,.065,.02,.053,t.black,16)
    m.box(.374,.943,0,.247,.037,.071,t.raw,.009)
    for(const s of [-1,1]){
      m.path([[.249,.996,.019*s],[.31,.958,.028*s],[.421,.964,.031*s],[.47,1.008,.052*s]],.005,t.chrome,false,14)
    }
    // A continuous saddle narrows at the nose and curves around both
    // sit bones. The piped seam follows the lower edge of the cover.
    const saddle=(u,a)=>{
      const cap=Math.sqrt(Math.max(.00001,1-(2*u-1)**8))
      const bloom=Math.min(1,Math.max(0,(u-.199)*1.434))
      const back=bloom*bloom*(3-2*bloom)
      const width=(.026+.063*back)*cap
      const groove=.012*Math.exp(-14*Math.sin(a)**2)*Math.max(0,Math.cos(a))
      const top=.012*(1-u)**4+.021*back*back+.003*Math.sin(6*u)
      const y=1.009+top+(.021+.011*back)*Math.cos(a)*cap-groove
      return [.174+.329*u,y,width*Math.sin(a)]
    }
    outwardSheet(m,37,32,(u,v)=>saddle(u,v*tau),tan)
    for(const s of [-1,1]){
      m.path(Array.from({length:29},(_,k)=>saddle(.006+.988*k/28,s*2.025)),.00192,t.welt,false,37)
    }
    tube(m,[-.314,.756,0],[-.378,.951,0],.049,t.powder)
    tube(m,[-.38,.933,0],[-.436,1.141,0],.034,t.inox)
    m.box(-.38,.947,0,.106,.044,.113,cinder,.011,[0,0,.268])
    tube(m,[-.442,1.128,-.212],[-.442,1.128,.212],.023,t.black)
    for(const s of [-1,1]){
      m.path([[-.25,1.167,.176*s],[-.316,1.149,.209*s],[-.449,1.127,.207*s],
        [-.557,1.179,.192*s],[-.594,1.239,.166*s],[-.599,1.279,.11*s]],.021,t.grip,false,30,10)
      m.ball(-.25,1.167,.176*s,.021,.021,.021,t.raw)
      m.ball(-.599,1.279,.11*s,.021,.021,.021,t.raw)
      m.path([[-.441,1.121,.042*s],[-.451,1.164,.038*s],[-.528,1.234,.046*s]],.012,t.black)
    }
    m.group(-.551,1.25,0,[-.481,pi*.5,0],()=>{
      m.box(0,0,0,.204,.137,.033,t.black,.011,0,2)
      m.box(0,0,.017,.175,.106,.004,t.screen,.002)
      seven(m,-.007,.006,.02,'0.0',.023,t.sky)
      m.box(.003,-.024,.0204,.072,.002,.001,dull)
    })
  })
}

function consolePanel(m){
  // Recessed capacitive panel, soft keys and metric indicators.
  m.group(-.782,1.307,0,[-.327,pi*.5,0],()=>{
    m.box(0,0,-.026,.669,.387,.082,t.powder,.034,0,3)
    m.box(0,0,.008,.646,.351,.049,t.black,.017,0,2)
    m.box(0,.017,.033,.574,.272,.006,t.screen,.002)
    const labels=[[-.193,'00:00',t.display],[.013,'0.00',t.sky],[.205,'00',t.ember]]
    for(const [x,value,mat] of labels){
      seven(m,x,.065,.03673,value,.029,mat)
    }
    // Timer, distance and pulse icons are solid strokes on the glass.
    torus(m,-.193,.108,.03687,.008,.00089,t.display,0,17,5)
    m.box(-.193,.118,.03687,.006,.002,.0012,t.display)
    m.path([[-.193,.113,.03687],[-.193,.108,.03687],[-.189,.106,.03687]],.00085,t.display,false,5,5)
    for(const sign of [-1,1]){
      m.path([[.013+.004*sign,.116,.03687],[.013+.008*sign,.099,.03687]],.00079,t.sky,false,3,5)
    }
    for(let j=0;j<3;j++)m.box(.013,.114-.006*j,.03687,.0014,.003,.001,t.sky)
    const pulse=[[-.015,0],[-.006,0],[-.002,.009],[.001,-.008],[.005,.004],[.008,0],[.015,0]]
    m.path(pulse.map(([x,y])=>[.205+x,.108+y,.03687]),.00086,t.ember,false,14,5)
    for(let k=0;k<29;k++){
      const level=.0045+.031*Math.pow(Math.sin(.105*k*pi),2)+.004*Math.sin(k*2.21)
      m.box(-.24+k*.0171,-.06+level*.5,.03691,.012,level,.001,k===0?t.ember:dull)
    }
    for(let i=0;i<5;i++)m.box(-.172+i*.086,-.085,.03694,.052,.0018,.0007,cinder)
    for(const s of [-1,1]){
      for(let i=0;i<5;i++)m.box(s*.307,.073-.036*i,.0334,.013,.004,.002,t.raw)
      for(let i=0;i<3;i++){
        const x=s*(.113+.056*i)
        m.box(x,-.138,.036,.046,.026,.009,t.rubber,.004)
        m.box(x,-.138,.041,.011,.0014,.001,t.inox)
        if(i===2)m.box(x,-.138,.041,.0015,.011,.001,t.inox)
      }
      for(const y of [-.163,.162])drum(m,s*.303,y,.0314,.004,.003,cinder,9)
    }
    m.box(.0,-.138,.04,.069,.026,.016,t.accent,.005)
    m.box(0,-.138,.049,.013,.012,.002,t.towel,.0007)
  })
}

// The longer machine faces the rain on the west windows. The belt extends
// around two rollers, each framed by its own polished axle and bearings.
function runningDeck(m){
  m.group(17.514,.014,23.701,.106,()=>{
    for(const x of [-.731,.791]){
      for(const s of [-1,1]){
        m.box(x,.027,s*.328,.193,.054,.083,t.tyre,.013)
        drum(m,x,.097,s*.355,.044,.069,t.powder)
        bolt(m,x,.097,s*.389,s)
      }
      m.box(x,.083,0,.124,.061,.729,t.black,.006)
    }
    m.box(.011,.124,0,2.062,.109,.757,t.black,.038,0,2)
    for(const x of [-.681,.911]){
      drum(m,x,.157,0,.071,.617,t.raw,32)
      m.sheet(24,4,(u,v)=>{
        const a=(x<0?pi:0)+(u-.5)*pi
        return [x+.074*Math.cos(a),.157+.074*Math.sin(a),.568*(v-.5)]
      },t.runner,(u,v)=>[.298*u,.568*v])
    }
    m.box(.115,.217,0,1.601,.028,.568,t.runner,.004)
    m.box(.118,.084,0,1.59,.003,.57,t.tyre)
    // Transverse lap seam and twin narrow belt-tracking marks.
    m.box(.591,.23145,0,.005,.0008,.565,t.rubber,0,-.023)
    for(const s of [-1,1]){
      const z=s*.357
      m.box(.002,.184,z,2.097,.113,.136,t.powder,.037,0,2)
      m.box(.08,.228,s*.353,1.742,.034,.118,t.rubber,.011)
      m.box(.116,.232,.264*s,1.578,.0014,.0038,dull)
      m.box(.089,.217,.424*s,1.728,.006,.0048,t.bronze,.0015)
      for(let k=0;k<7;k++){
        m.box(.107,.2455,z+(k-3)*.013,1.478,.0027,.0068,t.tyre,.0011)
      }
      // End caps, exposed belt tension screw and guide decal.
      m.box(.946,.185,z,.217,.134,.135,slate,.045,0,3)
      drum(m,.919,.163,.422*s,.031,.009,t.black)
      bolt(m,.919,.163,.427*s,s,.014)
      m.box(.916,.251,z,.047,.002,.021,t.sprint,.0007)
      for(const x of [-.533,.753])bolt(m,x,.161,s*.424,s)
    }
    // Rounded ventilated motor cover.
    m.box(-.865,.208,0,.411,.224,.701,cinder,.071,[0,0,-.119],3)
    m.box(-.852,.317,0,.296,.029,.617,t.powder,.014,[0,0,-.119],2)
    for(let i=0;i<8;i++){
      m.box(-.943+.022*i,.3443-.00262*i,0,.009,.0027,.377,t.shadow,.001,[0,0,-.119])
    }
    for(const s of [-1,1]){
      m.box(-.906,.230,s*.364,.255,.255,.128,t.powder,.035)
      m.box(-.743,.617,s*.38,.128,1.062,.091,cinder,.027,[0,0,-.266],2)
      m.box(-.732,.617,s*.424,.057,.841,.004,t.black,.0015,[0,0,-.266])
      m.box(-.794,.431,s*.428,.011,.125,.005,t.bronze,.001,[0,0,-.266])
      m.path([[-.674,1.051,.28*s],[-.623,1.023,.357*s],[-.507,1.026,.375*s],
        [-.213,1.007,.375*s],[-.081,.966,.37*s]],.036,t.black,false,24,14)
      m.pipe([-.495,1.026,s*.375],[-.137,1.0,s*.375],.0375,t.grip,.038,20)
      m.ball(-.08,.966,s*.37,.0364,.0364,.0364,t.black,0,28)
      for(const x of [-.452,-.266]){
        m.pipe([x,1.026+(x+.495)*(-.07),s*.375],[x+.048,1.026+(x+.447)*(-.07),s*.375],.0392,t.inox,.0392,22)
      }
      m.path([[-.701,1.07,.249*s],[-.729,1.122,.245*s],[-.807,1.244,.215*s]],.031,t.powder)
      m.turn(-.613,1.049,.223*s,[[0,0],[.057,0],[.068,.009],[.069,.019],[.057,.026],[.047,.014],[.047,.011],[0,.01]],t.black,24)
    }
    m.box(-.651,1.011,0,.26,.091,.692,t.powder,.032,0,2)
    m.box(-.587,1.06,0,.115,.021,.327,t.tyre,.008)
    m.box(-.55,1.073,0,.04,.017,.25,t.black,.008)
    m.box(-.556,1.083,0,.021,.009,.058,t.accent,.003)
    m.path([[-.547,1.083,0],[-.528,1.076,0],[-.469,1.063,.055],[-.469,.932,.115],[-.477,.847,.073],[-.505,.854,.083]],.002,t.accent)
    m.box(-.512,.867,.082,.016,.053,.022,t.black,.005,[.11,.28,-.125])
    for(const s of [-1,1])m.path([[-.885,.318,.389*s],[-.913,.405,.392*s],[-.861,.462,.402*s]],.008,t.tyre)
    // Flexible lead terminates in a low protected outlet at the glazing.
    m.box(-1.731,.044,.043,.076,.115,.111,t.black,.011)
    m.box(-1.689,.057,.043,.013,.079,.074,slate,.005)
    tube(m,[-1.69,.057,.043],[-1.646,.057,.043],.021,t.tyre)
    m.path([[-1.034,.121,.113],[-1.127,.034,.143],[-1.246,.008,.112],[-1.527,.009,.002],
      [-1.607,.03,.024],[-1.629,.055,.042],[-1.651,.057,.043]],.0068,t.tyre,false,32)
    consolePanel(m)
  })
}
export function cardio(m){
  cycle(m)
  runningDeck(m)
}
