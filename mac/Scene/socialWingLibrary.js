import { finish } from './interiorModel.js'
import { pillow } from './salonSeating.js'
import { PI,c,branch,curtains,cup,mounting,ring,rug,stack,vessel } from './socialWingObjects.js'

const spineColors=['514e46','37423e','9b664e','bbaa8e','4d2920','ba8e5c','242b2e','697062','e8dcc4','596273','84462c']
  .map(color=>finish('paper',color,1,.17))
const paper=finish('paper','c8bea7',1,.12), print=finish('paper','5c5b50',1,.14)

function libraryShelf(m,x,z,yaw,width,depth,bays){
  m.group(x,0,z,yaw,()=>{
    const n=5,delta=(width-.051)/bays,d=.406
    m.box(0,.274,-.011,width,.527,depth-.066,c.smoked)
    m.box(0,1.608,-depth*.5+.021,width,2.349,.038,c.wenge)
    for(let i=0;i<=bays;i++){
      // Dividers sit 2 mm inside the shelf front/back so they never share
      // the top box's end planes.
      m.box((i-bays/2)*delta,1.43,0,.045,2.78,depth-.004,c.walnut,.003)
      if(i===bays)continue
      const px=(i-(bays-1)/2)*delta
      m.box(px,.264,depth*.5-.012,delta-.055,.436,.026,c.walnut,.005)
      m.box(px,.433,depth*.5+.009,.176,.011,.038,c.brass,.003)
      for(let j=0;j<n;j++){
        const y=.552+j*d
        const mode=(j*2+i*3+Math.round(width))%9
        const w=delta-.086
        if(mode===0){
          vessel(m,px,y,.042,.121,.281,i%2?c.celadon:c.stoneware)
          continue
        }
        const pile=mode===1||mode===8
        const start=px-w*.5
        const stop=px+w*.5-(pile?.368:mode===3?.235:.018)
        let at=start
        const series=m.random()>.72,seriesColor=Math.floor(m.random()*spineColors.length)
        const seriesHeight=.205+.112*m.random()
        while(at<stop-.032){
          const dx=series?.039:Math.min(stop-at,.025+.052*m.random())
          const h=series?seriesHeight:.168+.17*m.random()
          const size=series?.205:.171+.069*m.random()
          const u=at+dx*.5,v=depth*.5-.029-.038*m.random()
          const k=series?seriesColor:Math.floor(m.random()*spineColors.length)
          const tint=spineColors[k],title=k===8||k===3?print:paper
          m.box(u,y+h*.5,v-size*.5,dx-.002,h,size,tint)
          // Page block top 1 mm below the cover top: no coplanar paper faces.
          m.box(u,y+h-.004,v-size*.5-.006,dx-.008,.006,size-.017,paper)
          if(h>.221){
            m.box(u,y+h*.815,v+.001,dx*.625,.006,.0018,title)
            if(series||m.random()>.62)m.box(u,y+h*.742,v+.001,dx*.474,.003,.0018,title)
          }
          if(k%3)m.box(u,y+.021,v+.001,dx*.76,.004,.0018,k%2?c.brass:title)
          at+=dx
        }
        if(pile){
          const z0=.015,xb=px+delta*.5-.218
          const top=stack(m,xb,y,z0,3+i%2,.302)
          if(mode===1)vessel(m,xb,top,z0,.072,.115,c.ink)
        }else if(mode===3)vessel(m,px+delta*.5-.158,y,.03,.081,.223,c.jade,1)
      }
    }
    for(let j=0;j<=n;j++){
      const y=.535+j*d
      m.box(0,y,0,width,.034,depth+.002,c.teak,.004)
      if(j===n||j===2)m.box(0,y-.02,depth*.5-.041,width-.076,.006,.009,c.strip)
    }
    m.box(0,2.69,0,width,.199,depth,c.smoked)
    for(let j=0;j<2;j++)m.box(0,2.612+.166*j,depth*.5,width,.011,.012,c.bronze)
  })
}

function book(m,x,y,z,rotation){
  m.group(x,y,z,rotation,()=>{
    for(const sign of [-1,1]){
      m.box(.083*sign,.005,0,.168,.009,.237,c.pine,.002)
      const page=(u,v,dy=0)=>[(.002+.155*u)*sign,.021+.022*Math.sin(PI*u)+.002*v+dy,(v-.5)*.22]
      m.sheet(18,4,page,c.pulp)
      for(const t of [0,1]){
        m.sheet(18,1,(u,v)=>[sign*(.002+.155*u),.01+v*(page(u,t)[1]-.01),(t-.5)*.22],paper)
      }
      m.box(.155*sign,.015,0,.005,.012,.22,paper)
      for(let line=0;line<16;line++){
        const length=.55+.264*m.random()
        m.sheet(12,1,(u,v)=>page(.089+length*u,.103+line*.048+v*.007,.0006),print)
      }
    }
    m.box(.058,.023,-.078,.016,.006,.269,c.umber,.002)
  })
}
function clubChair(m,x,z,angle,shade){
  m.group(x,.019,z,angle,()=>{
    const shell=(s,t,offset=0)=>{
      const a=(s-.5)*4.115
      const r=.398+t*.043+offset
      const h=.572+.302*Math.sin(PI*s)**1.37
      return [r*Math.sin(a),.215+t*(h-.215),-.013-r*Math.cos(a)]
    }
    m.turn(0,0,0,[[0,0],[.297,0],[.309,.026],[.27,.071],[.29,.138],[.363,.192],[.402,.239],[.398,.268],[0,.269]],c.wenge,32)
    ring(m,0,.037,0,.302,.007,c.brass)
    m.turn(0,.247,.042,[[0,0],[.342,0],[.386,.038],[.393,.091],[.372,.152],[.301,.176],[0,.183]],shade,40)
    m.sheet(36,8,(s,t)=>shell(s,t,.028),shade,(s,t)=>[1.72*s,.693*t])
    m.sheet(36,8,(s,t)=>shell(s,t,-.041),shade,(s,t)=>[1.72*s,.693*t])
    m.sheet(36,5,(s,t)=>{
      const p=shell(s,1,-.041+t*.069)
      p[1]+=.017*Math.sin(t*PI)
      return p
    },shade)
    for(const q of [0,1])m.sheet(6,5,(s,t)=>shell(q,t,-.041+s*.069),shade)
    m.path(Array.from({length:31},(_,i)=>shell(i/30,.976,.024)),.005,c.flax,false,42,6)
    ring(m,0,.329,.042,.392,.004,c.flax,34)
    for(let i=1;i<12;i++){
      const s=i/12
      m.pipe(shell(s,0,.029),shell(s,.95,.029),.004,c.umber,.003,5)
    }
    pillow(m,0,.579,-.145,.45,.344,c.flax,.065,-.296,.04,.089)
  })
}
function readingBay(m,lights){
  curtains(m,-1,3.452,.657,c.linen)
  curtains(m,1,3.489,.582,c.linen)
  rug(m,17.181,-.352,2.481,4.918,finish('rug','928775',1.51,.14))
  clubChair(m,17.089,-1.896,.431,c.moss)
  clubChair(m,17.127,1.193,PI-.401,c.chestnut)
  const x=17.183,z=-.354
  m.turn(x,.018,z,[[0,0],[.238,0],[.248,.027],[.211,.046],[.071,.099],[.047,.189],[.056,.373],[.172,.458],[0,.458]],c.walnut,32)
  m.turn(x,.473,z,[[0,0],[.308,0],[.316,.015],[.315,.037],[.306,.043],[0,.043]],c.oyster,48)
  book(m,x-.053,.517,z+.031,.283)
  cup(m,x+.138,.517,z-.111,c.celadon,true)
  // Hand-blown opal orbs over the side table. Cables are offset from
  // the ceiling spots and remain centered in the non-walkable footprint.
  for(const [u,v,h,r] of [[16.972,-.551,1.977,.107],[17.296,-.402,2.178,.18],[17.13,-.115,1.797,.142]]){
    mounting(m,u,h+r-.028,v)
    m.ball(u,h,v,r,r,r,c.pearl,0,24)
    m.pipe([u,h+r-.011,v],[u,h+r+.056,v],.026,c.brass,.026)
    // Hand-blown opal orb: the source sits at the centre of its pearl shade.
    lights.push([u,h,v,.318*1.58,0,.148])
  }
}

function taskLight(m,x,y,z,lights){
  m.group(x,y,z,-.64,()=>{
    m.turn(0,0,0,[[0,0],[.094,0],[.102,.012],[.094,.025],[0,.029]],c.bronze,28)
    for(const s of [-1,1]){
      m.pipe([.017*s,.021,0],[.017*s,.305,-.065],.006,c.brass)
      m.pipe([.017*s,.305,-.065],[.017*s,.461,.195],.006,c.brass)
    }
    for(const [h,v] of [[.036,0],[.305,-.065],[.461,.195]])m.pipe([-.031,h,v],[.031,h,v],.017,c.ebony,.017)
    m.group(0,.412,.207,[-.228,0,0],()=>{
      m.turn(0,0,0,[[.119,0],[.116,.033],[.064,.092],[.021,.103],[0,.103]],c.jade,28)
      m.pipe([0,0,0],[0,.004,0],.115,c.light,.115,24)
    })
  })
  // Opal disc under the jade dome throws downward onto the desk.
  lights.push([x-.124,y+.354,z+.171,.281*1.58,1,.08])
}
function laptop(m,x,y,z){
  m.group(x,y,z,PI/2,()=>{
    m.box(0,.007,0,.365,.014,.244,c.satin,.004)
    m.box(0,.014,.069,.124,.002,.069,c.lacquer,.001)
    for(let i=-6;i<=6;i++)for(let j=-2;j<=2;j++){
      m.box(i*.024,.016,-.047+j*.022,.022,.002,.019,c.ebony)
    }
    m.group(0,.016,-.114,[-.265,0,0],()=>{
      m.box(0,.119,0,.369,.232,.011,c.ebony,.005)
      // A dim, geometric coastal-night desktop with a narrow dock.
      m.box(0,.1184,.006,.351,.211,.001,finish('lit','2a465c'))
      for(let j=0;j<3;j++){
        m.sheet(55,1,(u,v)=>[(u-.5)*.35,.013+v*(.087-.024*j+.027*Math.sin(u*5.1+j*2.13)+.004*Math.cos(17*u+j)+.003*Math.sin(u*67)),.007+.0006*j],
          finish('lit',['1e3544','1b2a32','162028'][j]))
      }
      m.group(.075,.16,.008,[PI*.5,0,0],()=>m.turn(0,0,0,[[0,0],[.019,0]],finish('lit','d6c099'),22))
      for(let j=0;j<8;j++)m.box((j-3.5)*.013,.024,.01,.009,.009,.001,finish('lit',['db9564','7cacb8','cadbd9'][j%3]),.0004)
      m.ball(0,.231,.006,.002,.002,.001,c.ice,0,8)
    })
  })
}

function bureau(m,lights){
  m.group(19.272,0,2.046,PI*.5,()=>{
    m.box(0,.742,0,1.608,.073,.809,c.walnut,.018,0,2)
    for(const s of [-1,1]){
      // Leg starts 10 mm inside the bronze foot so the two bottoms are not
      // coplanar at floor level.
      m.box(s*.69,.36,0,.067,.70,.681,c.wenge,.019)
      m.box(s*.69,.027,0,.082,.054,.709,c.bronze,.013)
      m.box(s*.445,.642,0,.348,.159,.549,c.smoked,.014)
      m.box(s*.445,.652,.283,.334,.141,.031,c.teak,.006)
      m.box(s*.445,.659,.301,.122,.012,.024,c.brass)
    }
    m.box(0,.781,.003,.768,.004,.564,c.pine,.002)
  })
  laptop(m,19.167,.784,2.106)
  book(m,19.409,.79,1.67,PI*.34)
  stack(m,19.496,.779,2.636,3,.247)
  taskLight(m,19.146,.779,2.489,lights)
  vessel(m,19.042,.78,1.435,.063,.107,c.ink)
  for(let j=0;j<5;j++){
    const u=19.042+Math.sin(j*2.43)*.034,v=1.435+.033*Math.cos(j*2.43)
    m.pipe([u,.792,v],[u+.049*Math.sin(j),.998-.007*j,v+.044*Math.cos(j*3)],.006,j%2?c.brass:c.cedar,.005,6)
  }
  // Swivel chair with five radial feet and an upholstered wraparound back.
  m.group(20.111,0,1.956,-PI/2+.089,()=>{
    for(let j=0;j<5;j++)m.group(0,0,0,j*PI*2/5,()=>{
      m.pipe([0,.131,0],[0,.067,.253],.023,c.ebony,.019)
      m.ball(0,.041,.253,.024,.041,.041,c.matte,0,10)
    })
    m.pipe([0,.074,0],[0,.418,0],.038,c.bronze,.031)
    m.box(0,.442,.007,.551,.122,.494,c.chestnut,.061,0,3)
    m.box(0,.71,-.201,.559,.59,.128,c.chestnut,.063,[-.169,0,0],3)
    m.box(0,.627,-.126,.433,.172,.093,c.umber,.041,[-.11,0,0],2)
    for(const s of [-1,1]){
      m.path([[.25*s,.441,.151],[.25*s,.611,.122],[.25*s,.657,.076],[.25*s,.687,-.199]],.017,c.bronze,false,13,7)
      m.box(.249*s,.686,-.029,.065,.038,.285,c.wenge,.019,[.083,0,0])
    }
  })
}
function recordCabinet(m,lights){
  m.group(21.272,0,-2.262,-PI*.5,()=>{
    m.box(0,.03,0,1.471,.06,.467,c.matte)
    m.box(0,.423,0,1.562,.758,.55,c.wenge,.013)
    m.box(0,.82,0,1.625,.049,.6,c.oyster,.01)
    for(let j=-1;j<=1;j++){
      m.box(j*.519,.421,.287,.506,.618,.033,c.teak,.005)
      m.box(j*.519,.54,.308,.131,.015,.018,c.brass,.005)
    }
    m.box(-.179,.885,.06,.529,.081,.402,c.smoked,.013)
    m.pipe([-.219,.923,.057],[-.219,.941,.057],.161,c.ebony,.161,40)
    for(let j=0;j<4;j++)ring(m,-.219,.942,.057,.085+j*.02,.0016,c.satin,36)
    m.pipe([-.219,.94,.057],[-.219,.952,.057],.044,c.pulp,.043,24)
    m.path([[.031,.926,-.103],[.031,1.011,-.103],[.019,1.013,-.003],[-.08,.959,.09]],.008,c.satin,false,10,6)
    m.box(-.083,.964,.091,.023,.024,.043,c.ebony,.004)
    vessel(m,.467,.846,.038,.142,.258,c.jade)
    branch(m,.467,1.095,.038,.443,12,true)
    // A vinyl record in a bronze shadow box, with concentric etched
    // grooves and a smaller inset brass label.
    m.box(0,1.939,-.281,1.102,1.102,.046,c.brass,.006)
    m.box(0,1.939,-.251,1.049,1.049,.021,c.flax)
    m.group(0,1.939,-.232,[PI/2,0,0],()=>{
      m.pipe([0,0,0],[0,.021,0],.437,c.ebony,.437,76)
      for(let j=0;j<15;j++)ring(m,0,.02,0,.155+j*.019,.0015,j%4?c.lacquer:c.bronze,76)
      m.pipe([0,.021,0],[0,.026,0],.145,c.copper,.145,40)
      ring(m,0,.026,0,.118,.003,c.brass,48)
      m.pipe([0,.026,0],[0,.037,0],.014,c.ebony,.014,12)
    })
    // Slim brass picture light over the framed record.
    for(const u of [-.46,.46])m.pipe([u,2.5,-.25],[u,2.6,-.125],.011,c.brass)
    m.box(0,2.607,-.125,1.34,.046,.075,c.bronze,.006)
    m.box(0,2.578,-.125,1.26,.012,.048,c.light,.003)
  })
  // Just below the picture light lens, in front of the record face.
  lights.push([21.362,2.55,-2.262,.52*1.58,1,.06])
}

export function library(m,lights){
  libraryShelf(m,18.697,3.437,PI,5.478,.382,7)
  libraryShelf(m,19.549,-3.381,0,3.642,.429,5)
  // Under-shelf strip sources, seated just in front of the top LED lines.
  for(const u of [16.735,18.58,20.55])lights.push([u,2.52,3.255,.579*1.58,1,.06])
  for(const u of [18.564,20.536])lights.push([u,2.52,-3.178,.524*1.58,1,.06])
  readingBay(m,lights)
  bureau(m,lights)
  recordCabinet(m,lights)
}
