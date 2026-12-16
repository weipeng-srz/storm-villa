import {finish} from './interiorModel.js'
import {pi,tau,k,band,trim,candle,folded,rolled,atomizer,grasses,pendant,fabric} from './privateWingCraft.js'

function soakingPool(m,lights){
  // The gently lifted ends, bevelled rim and curved inside of the bowl
  // come from one continuous cross section. Angles follow the oval wall.
  const profile=[[.01,.035],[.64,.035],[.687,.044],[.725,.058],[.772,.085],[.829,.136],
    [.885,.212],[.94,.314],[.971,.409],[.991,.503],[1.,.57],[.999,.59],
    [.996,.602],[.986,.606],[.969,.607],[.957,.601],[.953,.589],[.946,.517],
    [.924,.432],[.892,.353],[.86,.292],[.8,.209],[.74,.156],[.646,.111],[.5,.105],[.02,.105]]
  const X=17.05
  m.pipe([X,0,0],[X,.058,0],.267,k.titanium,.285,28)
  m.sheet(100,profile.length-1,(u,v)=>{
    const [r,y]=profile[Math.round(v*(profile.length-1))]
    const a=tau*u,cs=Math.cos(a),sn=Math.sin(a)
    return [X+.477*r*cs,y+.059*sn*sn*y/.607,.968*r*sn]
  },k.white)
  m.turn(X,.47,0,[[0,0],[1.,0]],k.water,96,.448,.902)
  // Narrow stone strip and recessed centre drain beyond the removable mat.
  m.box(17.766,.003,-.156,.047,.005,1.577,k.titanium,.002)
  for(let i=-2;i<=2;i++)m.box(17.766+.009*i,.006,-.156,.004,.002,1.547,k.nickel)
  m.box(18.113,.008,-.197,.574,.016,1.286,finish('rug','b9b3a8',1,.052),.008)
  for(const dx of [-.261,.261])m.box(18.113+dx,.016,-.197,.006,.0017,1.252,k.ecru)
  // A floor-fed brass mixer. Both the open spout and separate hand
  // shower hose have a true cross section when seen from the tray.
  const fx=17.558,fz=.438
  m.turn(fx,0,fz,[[0,0],[.063,0],[.066,.009],[.066,.016],[.03,.026],[.022,.037],[.022,.745],[.017,.76]],k.brass,28)
  m.path([[fx,.744,fz],[fx,.814,fz],[fx-.026,.857,fz],[fx-.074,.874,fz],[fx-.244,.874,fz],[fx-.285,.852,fz],[fx-.293,.812,fz]],.0156,k.brass,false,30,12)
  m.pipe([fx-.293,.808,fz],[fx-.293,.835,fz],.018,k.nickel,.018,20)
  m.pipe([fx-.293,.807,fz],[fx-.293,.808,fz],.014,k.iron,.014,20)
  m.pipe([fx,.682,fz-.087],[fx,.682,fz+.066],.029,k.brass,.029,20)
  m.pipe([fx,.676,fz+.059],[fx,.768,fz+.059],.008,k.nickel)
  m.pipe([fx+.026,.614,fz-.081],[fx+.026,.831,fz-.081],.016,k.brass,.02,16)
  m.path([[fx+.026,.614,fz-.081],[fx+.071,.414,fz-.085],[fx+.106,.115,fz-.11],
       [fx+.129,.087,fz-.132],[fx+.114,.159,fz-.172],[fx+.089,.482,fz-.145],[fx,.677,fz-.085]],.006,k.nickel,false,26,6)
  // Caddy, hand towel, an oil flask and candle.
  for(const dz of [-.097,.097])m.box(X,.643,-.473+dz,.944,.063,.026,k.teak,.006)
  for(let j=0;j<16;j++)m.box(X-.412+j*.055,.683,-.473,.048,.019,.226,k.teak,.004)
  candle(m,X+.27,.693,-.476,.041,.089)
  atomizer(m,X+.103,.693,-.482,.029,.088)
  folded(m,X-.184,.693,-.48,.219,.165,.054,k.linen)
  // Candle flame: a bare warm source, not a fabric shade.
  lights.push([X+.27,.815,-.476,.107*1.58,0,.06])
  // Low stool carrying two bath towels.
  const x=18.4,z=.84
  for(let i=0;i<3;i++){
    const a=i*tau/3
    m.pipe([x+.17*Math.cos(a),.002,z+.17*Math.sin(a)],[x+.123*Math.cos(a),.415,z+.123*Math.sin(a)],.016,k.umber,.026)
  }
  m.turn(x,.38,z,[[0,0],[.18,0],[.202,.016],[.202,.052],[.19,.057],[0,.057]],k.teak,32)
  folded(m,x,.438,z,.293,.239,.087,k.linen,.164)
  folded(m,x,.526,z,.281,.214,.067,k.ecru,.017)
  for(const [y,z,r] of [[2.148,-.943,.094],[2.479,-.594,.07],[2.317,-1.28,.063]])pendant(m,lights,16.342,y,z,r)
}

function vanity(m,lights){
  const center=19.415
  m.box(center,.493,3.305,2.581,.43,.543,k.ebony,.018)
  for(let i=0;i<4;i++){
    const x=center+(i-1.5)*.643
    m.box(x,.493,3.043,.635,.398,.039,k.walnut,.005)
    m.box(x,.642,3.013,.46,.014,.025,k.brass,.006)
  }
  m.box(center,.736,3.263,2.665,.083,.646,k.soap,.012)
  m.box(center,.266,3.152,2.44,.012,.028,k.glow)
  m.box(center,1.628,3.601,2.666,2.248,.065,k.slate,.017)
  for(const x of [18.789,20.041]){
    m.turn(x,.778,3.215,[[0,0],[.123,0],[.154,.018],[.211,.084],[.229,.131],[.231,.148],[.219,.15],[.204,.098],[.154,.053],[.044,.029],[0,.029]],k.white,42,1.248,.875)
    m.pipe([x,.806,3.215],[x,.811,3.215],.023,k.brass,.023,20)
    m.pipe([x,1.073,3.577],[x,1.073,3.298],.019,k.nickel,.019,18)
    m.pipe([x,1.054,3.308],[x,1.091,3.308],.018,k.nickel,.018,18)
    for(const dx of [-.119,.119])m.pipe([x+dx,1.073,3.578],[x+dx,1.073,3.497],.026,k.brass,.026,18)
    // Halo riser behind a silvered disc and a thin extruded brass frame.
    m.group(x,1.743,3.513,[pi/2,0,0],()=>{
      m.turn(0,0,0,[[0,-.013],[.468,-.013],[.468,.01],[.45,.01],[.45,-.004]],k.brass,72)
      band(m,0,.025,0,.472,.009,k.glow,72)
      m.turn(0,-.015,0,[[0,0],[.454,0]],k.mirror,72)
    })
    // Halo source at the top of the mirror's glow ring, plus the toe-kick strip.
    lights.push([x,2.2,3.48,.576*1.58,0,.06],[x,.247,3.119,.209*1.58,1,.06])
  }
  atomizer(m,18.277,.778,3.221,.036,.14)
  atomizer(m,18.377,.778,3.18,.031,.102,'839283')
  grasses(m,19.415,.776,3.331,.456)
  folded(m,20.502,.778,3.136,.26,.19,.055,k.linen,-.23)
  m.box(21.324,1.44,1.97,.547,2.846,1.331,k.ebony,.012)
  m.box(21.041,1.413,1.97,.057,2.617,1.21,k.teak,.01)
  for(let i=0;i<5;i++)m.box(20.988,.298+i*.489,1.97,.243,.037,1.256,k.walnut,.006)
  for(let i=0;i<4;i++){
    const y=.317+i*.489
    for(const dz of [-.42,-.207,.007,.221,.435]){
      if(i%2===0)rolled(m,20.945,y+.073,1.97+dz,-pi/2,.071,.125)
      else atomizer(m,20.95,y,1.97+dz,.036,.131+m.random()*.078,i===3?'91a39a':'6b472e')
    }
  }
}

function shower(m,lights){
  // Recessed shower bench, fluted wall, rain head and hand-set.
  const x=17.275
  m.box(x,1.474,-3.579,2.13,2.948,.101,k.slate,.007)
  for(let i=-12;i<=12;i++)m.box(x+i*.084,1.474,-3.523,.044,2.935,.037,k.ash,.005)
  m.box(x,.028,-2.897,2.128,.056,1.349,k.ash,.018)
  m.box(x,.279,-3.316,2.047,.419,.347,k.ash,.012)
  m.box(x,.496,-3.316,2.083,.07,.398,k.soap,.011)
  m.pipe([x,2.95,-2.822],[x,2.458,-2.822],.019,k.brass,.019,20)
  m.pipe([x,2.426,-2.822],[x,2.458,-2.822],.226,k.nickel,.226,42)
  for(let i=0;i<72;i++){
    const r=.203*Math.sqrt(i/72),u=x+r*Math.cos(i*2.39996),z=-2.822+r*Math.sin(i*2.39996)
    m.pipe([u,2.42,z],[u,2.429,z],.004,k.iron,.004,5)
  }
  m.box(x,1.071,-3.475,.478,.139,.054,k.nickel,.014)
  for(const dx of [-.149,0,.149])m.pipe([x+dx,1.071,-3.456],[x+dx,1.071,-3.418],.042,k.brass,.042,20)
  m.pipe([x+.564,.932,-3.417],[x+.564,2.143,-3.417],.014,k.brass)
  for(const y of [.948,2.113])m.pipe([x+.564,y,-3.524],[x+.564,y,-3.416],.018,k.brass)
  m.path([[x+.237,1.061,-3.466],[x+.344,.826,-3.293],[x+.531,.777,-3.197],[x+.583,1.038,-3.268],[x+.594,1.59,-3.325]],.007,k.nickel,false,23,6)
  m.pipe([x+.594,1.573,-3.325],[x+.594,1.94,-3.28],.017,k.nickel,.027,16)
  m.pipe([x+.594,1.935,-3.301],[x+.594,1.935,-3.264],.063,k.brass,.063,22)
  atomizer(m,x-.831,.531,-3.331,.04,.18)
  atomizer(m,x-.712,.531,-3.373,.044,.209,'98a18c')
  m.box(x,2.765,-3.46,2.076,.017,.033,k.glow)
  // Under the shower's ceiling glow strip.
  lights.push([x,2.74,-3.42,.692*1.58,0,.06])

  const cx=19.615
  m.box(cx,.381,-3.273,1.423,.078,.515,k.teak,.015)
  for(const dx of [-.583,.583]){
    m.box(cx+dx,.183,-3.273,.073,.366,.437,k.umber,.011)
    m.pipe([cx+dx,1.004,-3.491],[cx+dx,2.319,-3.491],.018,k.nickel)
    for(const y of [1.07,2.27])m.pipe([cx+dx,y,-3.624],[cx+dx,y,-3.491],.013,k.nickel)
  }
  for(let j=0;j<7;j++)m.pipe([cx-.583,1.066+.195*j,-3.487],[cx+.583,1.066+.195*j,-3.487],.013,k.nickel)
  for(const [dx,y,width,length,mat] of [[-.27,2.244,.506,.814,k.ecru],[.284,1.852,.365,.571,fabric('788982')]]){
    m.sheet(32,28,(s,t)=>{
      const fold=.014*Math.sin(tau*(s*4+.041*Math.cos(t*6)))*Math.sin(pi*t)
      const bend=Math.min(1,t/.103)*pi
      return [cx+dx+(s-.5)*width,y+.022*Math.sin(bend)-Math.max(.0,t-.103)*length+.011*Math.sin(11*s)*t,-3.438-.046*(1.-Math.cos(bend))+fold]
    },mat)
  }
  for(const [dx,h] of [[-.44,.503],[-.28,.503],[-.36,.64]])rolled(m,cx+dx,h,-3.267,0,.08,.31)
  candle(m,cx+.471,.42,-3.212,.056,.146)
}
export function bath(m,lights){
  soakingPool(m,lights)
  vanity(m,lights)
  shower(m,lights)
}
