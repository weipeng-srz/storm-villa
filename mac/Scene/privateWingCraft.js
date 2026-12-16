import {finish} from './interiorModel.js'

export const pi=Math.PI, tau=2*pi
export const fabric=hex=>finish('cloth',hex,2.18,.078)
export const grain=hex=>finish('wood',hex,.894,.29)
export const paint=hex=>finish('porcelain',hex,1,.21)
export const metal=hex=>finish('metal',hex,1,.683)
export const special=(id,hex)=>({...finish('paper',hex,1,.294),id})
export const k={
  brass:metal('977248'),nickel:metal('887f69'),titanium:metal('2b2b29'),
  iron:finish('paper','191a1b'),linen:fabric('e6dbc7'),ecru:fabric('f5edda'),
  cream:paint('dbd9d2'),white:finish('porcelain','f3f2eb',1,.397),
  umber:grain('69432e'),teak:grain('987254'),ebony:grain('362921'),
  walnut:grain('764830'),soap:finish('stone','c3b9a7',.934,.29),
  slate:finish('rock','4d4742',1.26,.19),ash:finish('stone','494441',.856,.247),
  glow:finish('lit','ffcd88',1,0,1.139),halo:finish('shade','ffe4ac'),
  mirror:special(19,'83959a'),water:special(17,'549e9f'),film:special(18,'ded3bd')
}
export function band(m,x,y,z,r,wire,mat,segments=24){
  m.turn(x,y,z,[[r-wire,-wire],[r+wire,-wire],[r+wire,wire],[r-wire,wire],[r-wire,-wire]],mat,segments)
}
export function trim(m,x,y,z,w,d,corner,wire,mat){
  const a=w*.5-corner,b=d*.5-corner
  const pts=[]
  for(const [cx,cz,phase] of [[a,b,0],[-a,b,1],[-a,-b,2],[a,-b,3]]){
    for(let i=0;i<=5;i++){
      const angle=(phase+i/5)*pi*.5
      pts.push([x+cx+corner*Math.cos(angle),y,z+cz+corner*Math.sin(angle)])
    }
  }
  m.path(pts,wire,mat,true,64,6)
}
export function candle(m,x,y,z,r=.044,h=.097){
  m.turn(x,y,z,[[0,.001],[r-.006,.001],[r,.004],[r,h],[r-.003,h],[r-.003,h-.018],[0,h-.018]],k.cream,24)
  band(m,x,y+h-.006,z,r,.0014,k.brass,20)
  m.pipe([x,y+h-.02,z],[x,y+h-.001,z],.0016,k.iron)
  m.ball(x+.002,y+h+.004,z,.0048,.015,.005,k.glow,[0,0,-.25],10)
}
export function pendant(m,lights,x,y,z,r=.071){
  m.pipe([x,2.953,z],[x,2.937,z],.057,k.titanium,.057,16)
  m.pipe([x,y+.135,z],[x,2.94,z],.0035,k.iron,.0035,6)
  m.pipe([x,y+.051,z],[x,y+.144,z],r*.335,k.brass,r*.304,18)
  m.turn(x,y,z,[[0,-.102],[r*.57,-.095],[r*.96,-.066],[r,.01],[r*.92,.063],[r*.724,.092],[r*.345,.104],[0,.105]],k.halo,24)
  band(m,x,y+.072,z,r*.884,.003,k.brass)
  // Halo shade around the bulb: a fabric-style shaded source.
  lights.push([x,y,z,.319*(y>2.82?1.72:1.58),0,.148])
}
export function folded(m,x,y,z,w,d,h,mat=k.linen,angle=0){
  m.group(x,y,z,angle,()=>{
    for(let j=0;j<2;j++){
      m.box(0,h*(.25+.499*j),0,w,h*.507,d,mat,h*.229,0,2)
      m.box(0,h*(.249+.499*j),d*.495,w-.044,.006,.011,mat,.002)
    }
    m.box(-w*.36,h+.0003,0,.017,.001,d-.032,mat===k.linen?k.ecru:k.linen)
    m.box(-w*.421,h+.0003,0,.004,.001,d-.032,mat===k.linen?k.ecru:k.linen)
  })
}
export function rolled(m,x,y,z,angle=0,r=.067,d=.313){
  m.group(x,y,z,angle,()=>{
    m.pipe([0,0,-d*.5],[0,0,d*.5],r,k.linen,r,22)
    m.pipe([0,0,d*.5],[0,0,d*.5+.001],r*.91,k.ecru,r*.91,20)
    const swirl=[]
    for(let a=0;a<54;a++)swirl.push([Math.cos(a*.317)*r*a/57,Math.sin(a*.317)*r*a/57,d*.5+.002])
    m.path(swirl,.00195,k.linen,false,54,5)
  })
}
export function book(m,x,y,z,w,d,h,tint,angle=0){
  m.group(x,y,z,angle,()=>{
    m.box(.001,h*.5,0,w-.013,h-.004,d-.013,k.cream)
    const cover=fabric(tint)
    for(const a of [.002,h-.002])m.box(0,a,0,w,.004,d,cover)
    m.box(0,h*.5,d*.5-.004,w,h,.01,cover,.004)
    m.box(w*.22,h*.5,d*.5+.0015,w*.124,.002,.002,k.brass)
  })
}
export function atomizer(m,x,y,z,r=.038,h=.126,tint='553426'){
  m.turn(x,y,z,[[0,0],[r*.84,0],[r,.007],[r,h*.74],[r*.951,h*.826],[r*.39,h*.893],[r*.377,h]],paint(tint),16)
  m.turn(x,y,z,[[r*1.009,h*.198],[r*1.009,h*.647]],k.cream,16)
  m.pipe([x,y+h*.913,z],[x,y+h*1.059,z],r*.493,k.brass,r*.493,16)
  m.pipe([x,y+h*1.036,z],[x,y+h*1.122,z],r*.18,k.iron)
  m.box(x+r*.362,y+h*1.13,z,r*1.379,.006,r*.409,k.titanium,.001)
}
export function grasses(m,x,y,z,height=.56){
  const matte=finish('stone','978371',1.21,.16)
  const slip=finish('leaf','778064',1,.17)
  const plume=finish('silk','c5ac89',1,.19)
  m.turn(x,y,z,[[0,0],[.089,0],[.114,.055],[.117,.145],[.094,.203],[.038,.223],[.032,.278],[.026,.278],[.026,.232]],matte,26)
  for(let i=0;i<17;i++){
    const angle=2.397*i
    const dx=Math.cos(angle),dz=Math.sin(angle)
    const len=height*(.691+.32*m.random()),r=.112+m.random()*.123
    const bend=t=>[x+dx*(.012+r*t*t),y+.26+len*(t-.312*t*t),z+dz*(.012+r*t*t)]
    m.path([bend(0),bend(.391),bend(.739),bend(1)],.0021,slip,false,8,4)
    const [a,b,c]=bend(.964)
    if(i%3===0)m.ball(a,b,c,.011,.088,.012,plume,[.85,angle,.08],8)
    else m.sheet(2,7,(s,t)=>{
      const [x1,y1,z1]=bend(.519+t*.493)
      const d=(s-.5)*Math.sin(pi*t)*.031
      return [x1-d*dz,y1+(1-Math.abs(s-.5)*2)*.006,z1+d*dx]
    },slip)
  }
}
