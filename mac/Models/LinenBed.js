import {finish} from '../Scene/interiorModel.js'
import {k,pi,book} from '../Scene/privateWingCraft.js'

const {abs,cos,sin,exp,sqrt,min,max,hypot}=Math
// Joinery passes the unused cloth intensity slot as fx.x. House.metal
// uses it to distinguish sheeting, piping, wool and upholstery.
const cloth=(hex,freq=1.98,fine=.18)=>finish('cloth',hex,freq,.13,fine)
const linen=cloth('fffdf9',1.98,.92),bone=cloth('efe8db',1.88,.71),welt=cloth('e1d4be',1.73,.49)
const peat=cloth('505c4b',2.65,.04),lichen=cloth('859385',1.96,.34),rust=cloth('be7850',2.38,.31)
const bell=x=>exp(-x*x)
const ramp=x=>{const t=min(1,max(0,x));return t*t*(3-2*t)}
const samples=(n,fn)=>Array.from({length:n+1},(_,j)=>fn(j/n))
const line=(m,n,fn,mat,r=.0028)=>m.path(samples(n,fn),r,mat,false,n*2,5)

// Roll the binding from one face to the other. The two rims share their
// positions with the cut panels, even where the fill is under pressure.
// The roll's attachment rings are tucked one tenth of the fill thickness
// inside the pillow (h=.08..0.92) instead of lying tangent on the faces:
// tangent rings z-fought the shell along the seam and showed up as a dotted
// dark stitch line on the sunlit edge. The roll keeps a little width at the
// corners so the four welts overlap there instead of pinching to a point.
function binding(m,cols,rows,p,trim,w,d,radius,pillowcase=false){
  for(const side of [0,1]){
    for(const lengthwise of [true,false]){
      const edge=lengthwise?(a,b,h)=>p(a,b,h):(a,b,h)=>p(b,a,h)
      const n=lengthwise?cols:rows,inset=side+(1-2*side)/(lengthwise?rows:cols)
      const forward=(lengthwise===Boolean(side))!==pillowcase
      const tangent=(s,face)=>{
        const e=.5/n,a=max(0,s-e),b=min(1,s+e)
        const p0=edge(a,side,face),p1=edge(b,side,face)
        return p1.map((v,j)=>v-p0[j])
      }
      m.sheet(n,6,(s,t)=>{
        const h=.5-.5*cos(pi*(forward?t:1-t))
        const q=edge(s,side,.08+.84*h)
        if(!t||t===1)return q
        // Roll along the in-plane outward bisector of the two faces, not the
        // one-cell mid-plane slope: that chord is contaminated by the rolled
        // shoulder (and the corner ears), which tilted the welt into the
        // pillow in places and let its outer arc sink behind the face edge.
        // Both face chords are tangent to their own face, and the component
        // along the seam is removed so the welt bulges straight outward.
        const a0=edge(s,side,0),b0=edge(s,inset,0)
        const a1=edge(s,side,1),b1=edge(s,inset,1)
        let out=[0,1,2].map(j=>(a0[j]-b0[j])+(a1[j]-b1[j]))
        const T=tangent(s,0).map((v,j)=>v+tangent(s,1)[j])
        const tt=T[0]*T[0]+T[1]*T[1]+T[2]*T[2]
        if(tt>1e-12){const d=(out[0]*T[0]+out[1]*T[1]+out[2]*T[2])/tt;out=out.map((v,j)=>v-T[j]*d)}
        // Keep the welt full size even where the seam rests on the mattress.
        // Shrinking it with the bed height left the bottom seam uncovered;
        // the lower half of the roll is simply pressed into the bed.
        const roll=radius*sin(pi*t)*(.42+.58*ramp(n*min(s,1-s)))/max(.0001,hypot(...out))
        return q.map((a,j)=>a+out[j]*roll)
      },trim,(s,t)=>[s*(lengthwise?w:d),t*radius*pi])
    }
  }
}

// Narrow woven bands follow the actual panel facets between two rows.
// Their width and thread height stay constant when the panel gathers.
function band(m,cols,rows,p,start,span,thread,w,d){
  m.sheet(cols*2,1,(s,v)=>{
    // Even vertices sit on the warp. Odd vertices follow the diagonal
    // across each quad so a sharp crease cannot poke through the thread.
    const t=rows*(start+span*(1-v)),i=Math.floor(t),k=Math.round(s*cols*2)
    const left=Math.floor(k/2)/cols,right=Math.ceil(k/2)/cols
    const a=p(right,i/rows,1),b=p(left,(i+1)/rows,1)
    const dir=p(right,i/rows,0).map((x,j)=>a[j]-x)
    const rise=.00075/max(.0001,hypot(...dir))
    return a.map((x,j)=>x+(t-i)*(b[j]-x)+rise*dir[j])
  },thread,(s,t)=>[s*w,t*span*d])
}

function padded(m,cols,rows,p,upper,under,trim,w,d){
  m.sheet(cols,rows,(s,t)=>p(s,1-t,1),upper,(s,t)=>[w*s,d*(1-t)])
  // Transpose the lower panel to reverse its winding without changing
  // which diagonal joins the corners of a sharply bent cell.
  m.sheet(rows,cols,(s,t)=>p(t,1-s,0),under,(s,t)=>[w*t,d*(1-s)])
  binding(m,cols,rows,p,trim,w,d,.0033)
}

// A tension ridge has a shallow valley next to it and trails off at both ends.
// These run in from places someone has lifted or pulled on the duvet.
function crease(x,z,x0,z0,angle,length,width){
  const u=x-x0,v=z-z0,a=(u*cos(angle)+v*sin(angle))/length
  const b=(v*cos(angle)-u*sin(angle))/width+.74*a*a
  return bell(a)*(bell(b)-.42*bell(b*1.26-1.57))
}

function eiderdown(m,guest){
  const half=guest?1.009:1.1985,foot=guest?1.053:1.13
  const w=half+(guest?.315:.339),end=foot+(guest?.239:.277)
  const start=x=>guest?-.344+.026*cos(5*x)+.059*x+.116*bell((x+.437)/.308):
    -.447+.292*bell((x+.624)/.506)+.255*ramp((x+.38)/1.24)
      +.138*bell((x-.226)/.302)+.163*bell((x-.712)/.364)+.02*sin(8*x)
  const spread=z=>w+(guest?.018:-.054)+.036*sin(3.34*z+2.794)
  const width=(s,z)=>(2*s-1)*w+spread(z)-w
  const bottom=x=>end+.036*sin(6*x)+.018*cos(10*x+1)+(guest?-.025:.061)*x

  // Bend along the shortest path to the top of the mattress. At a corner
  // the overhang is a fan, with the excess length gathered into two pleats.
  function wrap(x,z,lift,cover=0){
    // Tuck some of the extra corner material up underneath. This gives
    // each hanging corner a rounded lower edge instead of a pointed tail.
    const a=max(0,abs(x)-half+(guest?.09:.083)),b=max(0,z-foot+.083)
    const d=hypot(a,b),u=a/(d||1),v=b/(d||1)
    const radius=guest?.125:.112,theta=min(.5*pi,d/radius),hang=sin(theta)
    const depth=radius*(1-cos(theta))+max(0,d-radius*pi*.5)
    const tail=ramp(d/.36),fan=2*u*v
    const gather=fan*(.012+.018*sin(15*u+2*v)+.013*sin(22*v-2*u))
    const flutter=(.012*sin(18*z+8*x)+.006*sin(35*x-11*z)+.006*cos(31*z-5*x))*tail
    // Compression of the filling is strongest on the vertical return.
    const limit=guest?.035:.067
    const slack=.023*tail+gather+flutter
    const side=limit*Math.tanh((lift+slack)/limit)
    // A folded hem retains its own thickness around the turn, where the
    // duvet below has already compressed against the side of the mattress.
    const layer=cover*(1-.48*hang*hang)
    // The sea suite's upholstered base projects 72 mm past the mattress
    // at the sides and 44.5 mm at the foot. Ease the drape out to meet
    // its rounded corners before the bottom third of the side panel.
    const flare=guest?0:ramp((depth-.122)/.216)*max(0,.106+.062*u+.0345*v-radius-.6*slack)
    const r=(radius+side+layer+flare)*hang
    const tuck=.146*ramp(a/.529)*ramp(b/.465)
    return [x+Math.sign(x)*u*(r-d),(lift+(side-lift)*hang*hang+layer)*cos(theta)-depth+tuck+.018*tail*sin(6*x+z),z+v*(r-d)]
  }
  function down(x,z){
    const edge=min(spread(z)-x,x+2*w-spread(z),bottom(x)-z,z-start(x))
    const fall=ramp(max(abs(x)-half+.082,z-foot+.073)/.21)
    const crease1=crease(x,z,.673,.268,2.69,.69,.069)
    const crease2=crease(x,z,-.619,.342,.52,.54,.058)
    const slump=guest?.057*crease(x,z,-.84,.096,-.51,.48,.068)
      +.051*crease(x,z,.427,.257,-.66,.647,.073)-.026*bell((x+.355)/.357)*bell((z-.179)/.43)
      +.033*crease(x,z,.768,.287,-.97,.335,.059)+.028*crease(x,z,-.125,.139,.43,.397,.061):
      .07*crease1+.034*crease2+.036*crease(x,z,.506,.164,2.45,.54,.054)
      +.048*crease(x,z,-.129,-.092,-.21,.373,.069)+.029*crease(x,z,-.772,.181,.74,.32,.05)
    const ribs=.009*sin(12*x+3*z+1.36*cos(4*z))+.008*sin(7*z-4*x)
      +.004*cos(30*z-6*x)+.004*sin(35*x+19*z)
    const puff=max(.013,(guest?.058:.077)+ribs+slump)
    return (.008+(puff-.008)*ramp(edge/.071))*(1-.74*fall)
  }
  function quilt(s,t,h){
    const x0=width(s,0),z0=start(x0)*(1-t)+bottom(x0)*t
    const x=width(s,z0),z=start(x)*(1-t)+bottom(x)*t
    return wrap(x,z,.00065+h*down(x,z))
  }
  const face=guest?cloth('e4dbcb',1.76,.6):linen
  padded(m,104,78,quilt,face,bone,welt,2*w,2.07)

  // Rolled-back facing starts at the head seam and doubles back over
  // itself. One corner is turned much further down on the occupied side.
  function turn(s,t,h){
    const x0=width(s,0),fold=guest?.184+.038*sin(3*x0)+.142*bell((x0+.572)/.262)+.054*bell((x0-.715)/.205):
      .179+.205*bell((x0-.844)/.558)+.035*sin(x0*5)
    const x=width(s,start(x0)+t*fold),z=start(x)+t*fold
    const roll=.059*bell((t-.17)/.224)+.039*sqrt(max(0,4*t*(1-t)))
    const edge=ramp(min(s,1-s)*64)*ramp((1-t)*13)
    const bunch=guest?.032*bell((x+.638)/.263):.052*bell((x-.933)/.334)+.018*bell((x+.627)/.273)
    const pinch=.022*crease(x,t,guest?.54:-.66,.63,1.23,.42,.084)
    const loft=(roll+.008*cos(14*x+3*t)+bunch+pinch)*(1-.53*ramp((abs(x)-half)/.141))
    const gap=.005+.006*bell((x-.611)/.33)
    return wrap(x,z,down(x,z),gap+h*(.009+loft*edge))
  }
  padded(m,104,16,turn,guest?linen:bone,bone,welt,2*w,.261)
  band(m,104,16,turn,.863,.011,guest?lichen:welt,2*w,.261)

  // The sea suite has a loosely gathered moss throw on one side. The guest
  // room uses a shorter washed linen cover, with the fold over the foot.
  function throwOver(s,t,h){
    const x=guest?width(.013+s*.977,.88):-.473+s*(w+.36)+.092*t+.027*cos(7*t+2*s)
    const z=guest?.571+.024*sin(5*x)+.056*x+(.093*bell((x-.615)/.236)-.059*bell((x+.33)/.261))*(1-t)+t*.657:
      .355-.134*x+.066*sin(3*x-.55)+.099*bell((x-.914)/.283)*(1-t)+t*(.7+.12*x+.051*cos(7*x))
    const rib=.5+.5*sin(26*t+2.66*x+1.4*sin(5*x-3*t))
    const pleat=guest?.009+.012*rib+.031*crease(x,z,-.335,.702,2.53,.44,.072)+.028*crease(x,z,.886,.91,-.54,.331,.058):
      .011+.033*rib*rib+.032*bell((x+.372-t*.458)/.162)+.043*crease(x,z,.669,.461,.355,.589,.06)
    const pinch=ramp(28*min(s,1-s))*ramp(12*min(t,1-t))
    const loft=(.007+max(0,pleat)*pinch)*(1-.45*ramp((abs(x)-half)/.143))
    const gap=.006+.009*ramp((z-foot+.127)/.179)*ramp((abs(x)-half+.119)/.192)
    return wrap(x,z,down(x,z),gap+h*loft)
  }
  const cover=guest?cloth('658782',2.28):peat
  const border=guest?cloth('a7bcb0'):cloth('999e79')
  padded(m,90,30,throwOver,cover,cover,cover,guest?2*w:1.932,.673)
  for(const [start,span] of (guest?[[.109,.021],[.174,.009]]:[[.814,.007],[.838,.027]])){
    band(m,90,30,throwOver,start,span,border,guest?2*w:1.932,.673)
  }
  if(!guest)for(let j=0;j<38;j++){
    const t=(j+.5)/38,pt=throwOver(1,t,.67)
    const [x,y,z]=pt,dy=.031+.042*m.random()
    const dx=.012+.006*sin(21*t),dz=.018*cos(t*18+.71)
    m.path([pt,[x+.008,y-dy*.22,z+.004],[x+dx,y-dy,z+dz]],.0022,border,false,5,4)
  }
}

// Pillow fronts and backs meet at a puckered seam. Compute the low point
// after leaning each pillow, then squash its lower corners on the mattress.
function pillow(m,[x,z,width,height,fill,lean,yaw,roll,mat,piping,phase]){
  const flat=lean<-.77,cols=32,rows=22
  // Put a little more of the grid into the rolled shoulders of the pillow.
  const cut=t=>t+.23*t*(1-t*t)
  const point=(s,t,face)=>{
    const u=cut(2*s-1),v=cut(2*t-1)
    const sides=(1-u*u)*(1-v*v)
    const crown=max(0,sides)**.353
    // Two short gathers run in from compressed corners. The long axis of
    // the depression is angled relative to the cut of the pillowcase.
    const pleat=.013*cos(19*u+4*v+phase)*v**6+.011*sin(16*v-3*u+phase)*u**6
    const pressure=u-.212*cos(phase)+.195*v*sin(phase)
    const dip=bell(pressure/.453)*bell((v-.22)/.693)
    const gather=.025*crease(u,v,.633,.68,.69+.18*sin(phase),.41,.121)
      -.022*crease(u,v,-.539,-.626,.78+.27*cos(phase),.43,.127)
      -.023*crease(u,v,-.61,.737,2.31+.58*cos(phase),.398,.107)
      +.018*crease(u,v,.779,-.36+.29*cos(phase),-.53,.288,.112)
    const loft=.0026+crown*(fill*(1-(flat?.59:.327)*dip)+pleat+gather)
    const a=u*width*.5*(.955+.026*v*v-.036*u**6*v**6)+.014*sin(phase+4*v)*u*u
    const tuck=(.043+.015*sin(phase))*bell((u-.53*cos(phase))/.29)*max(0,v)
    const b=v*height*.5*(.938+.049*u*u-.057*u**6*v**6)+.011*sin(5*u+phase)*v*v-tuck
    const ear=.013*u*v+.016*cos(6*u+phase)*v*v+.006*sin(8*v+phase+3*u)*u**6
    const c=face*loft+ear+.006*sin(15*u-3*v+phase)*v**6
    const py=b*cos(roll)+a*sin(roll),pz=py*sin(lean)+c*cos(lean)
    const px=a*cos(roll)-b*sin(roll)
    return [x+px*cos(yaw)+pz*sin(yaw),py*cos(lean)-c*sin(lean),z+pz*cos(yaw)-px*sin(yaw)]
  }
  let low=1
  for(let i=0;i<=cols;i++)for(let j=0;j<=rows;j++)low=min(low,point(i/cols,j/rows,-1)[1])
  // The underside presses into the mattress while the top shell keeps its
  // loft. Both shells are moved by the same offset, so the fill keeps its
  // thickness at the contact (the previous per-shell clamp folded both
  // faces into the same plane and overlapped them). The compressed band is
  // narrower and its knee wider, so the contact silhouette is a soft curve
  // instead of a square flat edge.
  const band=flat?.036:.032, knee=flat?.018:.020, floor=-.0017
  const shell=(s,t,f)=>{
    const p=point(s,t,f)
    const bottom=point(s,t,-1)[1]
    // Gravity also pulls the loose front lip of the spent pillow down.
    const front=flat?.032*(1-t)**3*bell((s-.717)/.346)+.048*(2*s-1)**4:0
    const above=bottom-low-band-front
    const settle=floor+.5*(above+hypot(above,knee))
    p[1]+=settle-bottom
    return p
  }
  for(const f of [-1,1]){
    m.sheet(cols,rows,(s,t)=>shell(f<0?1-s:s,t,f),mat,(s,t)=>[cut(2*s-1)*width*.5,cut(2*t-1)*height*.5])
  }
  binding(m,cols,rows,(s,t,h)=>shell(s,t,2*h-1),piping,width,height,.0036,true)
}

export function bed(m,guest){
  eiderdown(m,guest)
  const pillows=guest?[
    [-.477,-.8,.91,.579,.133,-.337,.055,.078,linen,welt,2],
    [.444,-.766,.923,.512,.135,-.548,-.089,-.089,linen,welt,4.1],
    [-.207,-.494,.753,.287,.107,-.412,-.094,.038,lichen,bone,1.37]
  ]:[
    [-.548,-.883,1.033,.602,.127,-.337,.016,.047,bone,welt,4],
    [.503,-.866,.963,.573,.136,-.354,-.047,-.063,linen,welt,2.13],
    [-.412,-.6,.937,.453,.105,-.495,-.072,-.066,linen,welt,1.23],
    [.55,-.399,.836,.502,.126,-1.324,-.139,-.087,bone,welt,5.83],
    [-.637,-.374,.533,.359,.091,-.37,.082,.095,rust,bone,3.51]
  ]
  for(const shape of pillows)pillow(m,shape)
}

export function nightstand(m,guest){
  if(guest)return weekender(m)
  m.group(11.268,.547,-19.228,-.167,()=>{
    book(m,0,0,0,.178,.242,.032,'595f48')
    // Fine bronze reading frames folded over the travel journal.
    const acetate=finish('porcelain','52352a',1,.57)
    m.group(.001,.034,.018,-.182,()=>{
      for(const sign of [-1,1]){
        const centre=.034*sign
        m.path(samples(22,t=>{
          const a=2*pi*t
          return [centre+.028*cos(a),.009+.001*cos(a)*sign,.021*sin(a)]
        }).slice(0,-1),.0022,acetate,true,30,6)
        m.path([[.062*sign,.009,-.009],[.067*sign,.003,-.007],
          [.056*sign,0,-.006],[-.026*sign,0,.004],[-.056*sign,.002,.011]],
          .0018,k.brass,false,17,5)
        m.box(.062*sign,.008,-.009,.007,.005,.005,k.brass,.001)
      }
      m.path([[-.008,.009,-.006],[0,.009,-.011],[.008,.009,-.006]],.0016,k.brass,false,9,5)
    })
    m.sheet(3,12,(s,t)=>[.019+.012*s+.018*t,.017-.016*t*t,.114+.045*t],rust)
  })
}

// Soft canvas holdall, resting on the bench pad. The zip follows the sag in
// the gusset, so the webbing and the leather end tabs meet the bag exactly.
function weekender(m){
  const canvas=cloth('b89a77',2.48),leather=finish('cloth','784632',1.85,.412)
  const thread=cloth('cfaa7e'),sole=finish('cloth','513629',2,.366)
  m.group(18.289,.491,-.604,.155,()=>{
    const round=(x,n)=>Math.sign(x)*abs(x)**n
    function body(s,t,ext=0){
      const a=2*pi*s,u=round(cos(a),.61),v=round(sin(a),.71)
      const pinch=ramp((t-.574)/.426),bump=sin(pi*t)
      const x=.263*u*(.928+.105*bump-.119*pinch)+.011*t+.004*sin(17*t)*u*bump+ext*u
      const y=t*(.285+.026*u*u-.012*cos(5*u+.42))+.006*bump*cos(7*a+3*t)
      const z=(.127+.027*bump-.113*pinch+.006*bump*sin(7*a-8*t)+ext)*v+.015*t
      return [x,y,z]
    }
    m.box(0,.014,0,.397,.028,.192,sole,.013,0,2)
    m.sheet(52,19,body,canvas,(s,t)=>[s*1.424,t*.35])
    // Match the row spacing of the canvas. Rounded leather straps and
    // the end welts follow the sag of the bag through the shoulder.
    const attach=15/19
    m.sheet(52,3,(s,t)=>body(s,3*t/19,.0022),leather,(s,t)=>[s*1.424,t*.047])
    for(const side of [-1,1]){
      for(const dir of [-1,1]){
        const anchor=.25+.109*side
        const s=dir===1?anchor:1-anchor
        const panel=(u,v,h=0)=>body(s+.019*(u-.5),(1+14*v)/19,.003+.0015*sin(pi*u)+h)
        m.sheet(4,14,panel,leather,(u,v)=>[u*.029,v*.255])
        const tip=panel(.5,1,.001)
        m.ball(...tip,.007,.007,.005,k.brass,0,8)
        for(const j of [.16,.84]){
          m.sheet(1,14,(u,v)=>panel(j+.045*(u-.5),v,.00046),thread,(u,v)=>[u*.001,v*.255])
        }
        const seam=(dir===1?.25:.75)+side*.025
        m.sheet(4,16,(u,v)=>body(seam+(u-.5)*.0027,(3+16*v)/19,.001+.0017*sin(pi*u)),leather,
          (u,v)=>[u*.005,v*.26])
      }
    }
    for(const sign of [-1,1]){
      const centre=sign===1?.25:.75
      const a=body(centre-.109,attach,.005),b=body(centre+.109,attach,.005)
      const r=.057*sign
      m.path([a,[a[0],.312,r],[.087*sign,.389,r+.011],[.007,.413,r+.018],
        [-.079*sign,.391,r+.02],[b[0],.323,r+.012],b],.009,leather,false,28,8)
      for(const p of [a,b])m.pipe([p[0],p[1]-.014,p[2]],[p[0],p[1]+.015,p[2]],.011,leather,.01)
    }
    m.sheet(26,2,(s,t)=>{
      const a=body(.5*s,1),b=body(1-.5*s,1)
      return [a[0],a[1]+.003*sin(pi*t),a[2]*(1-t)+b[2]*t]
    },sole,(s,t)=>[s*.467,t*.035])
    const zip=s=>{
      const p=body(.5*s,1)
      return [p[0],p[1]+.004,.015]
    }
    line(m,24,zip,k.brass,.0021)
    const a=zip(.247)
    m.box(...a,.027,.008,.014,k.brass,.002)
    m.path([a,[a[0]+.012,a[1]+.005,.025],[a[0]+.034,a[1]-.014,.04]],.004,leather,false,9,5)
  })
}
