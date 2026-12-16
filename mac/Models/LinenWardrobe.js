import {finish} from '../Scene/interiorModel.js'
import {k,pi,tau} from '../Scene/privateWingCraft.js'

const {abs,cos,sin,min,max}=Math
const wool=hex=>finish('cloth',hex,1.86,.11)
const suede=hex=>finish('cloth',hex,2.31,.37)
const camel=wool('bd8966'),cream=wool('eee3cd'),rose=wool('ba8175'),linen=wool('d7d1c4')
const coal=wool('373539'),ink=wool('344551'),grey=wool('858786'),moss=wool('627362')
const pearl=finish('porcelain','d6c3a6',1,.428)
const horn=finish('porcelain','4a342a',1,.48)
const saddle=suede('82533c'),cord=wool('c2a47c')

// Positions along each individual rod, lengths from the nape, then colour.
// Longer coats hang in the two bays with just a single drawer beneath.
const rails=[
  [[-.443,'blazer',.694,moss],[-.296,'shirt',.722,linen],[-.195,'shirt',.655,cream],
    [-.086,'shirt',.674,grey],[.045,'trousers',.502,ink],[.279,'empty'],[.423,'blazer',.786,camel]],
  [[-.36,'coat',1.134,ink],[-.199,'dress',1.303,grey],[-.068,'dress',1.167,moss],
    [.112,'dress',1.284,rose],[.228,'empty'],[.407,'coat',1.047,cream]],
  [[-.431,'trousers',.464,grey],[-.327,'trousers',.56,coal],[-.228,'shirt',.642,linen],
    [.019,'empty'],[.163,'shirt',.733,cream],[.32,'blazer',.763,ink]],
  [[-.432,'shirt',.717,rose],[-.318,'shirt',.633,linen],[-.207,'shirt',.745,cream],
    [.014,'empty'],[.185,'trousers',.552,camel],[.399,'blazer',.781,coal]],
  [[-.414,'coat',1.21,camel],[-.246,'coat',.982,moss],[-.034,'empty'],
    [.085,'dress',1.179,cream],[.231,'dress',1.28,ink],[.408,'coat',1.092,coal]],
  [[-.381,'blazer',.724,grey],[-.236,'shirt',.713,ink],[-.101,'shirt',.665,linen],
    [.056,'blazer',.685,cream],[.204,'trousers',.537,moss],[.322,'trousers',.497,coal],[.426,'empty']]
]

function hanger(m,bar){
  // The 30 mm brass rail is centred at 2.101 m. The hook rests on its crown.
  m.path([[0,1.987,0],[0,2.058,0],[0,2.085,-.021],[0,2.109,-.02],
    [0,2.119,0],[0,2.109,.022],[0,2.094,.025]],.0035,k.brass,false,17,5)
  const edge=bar?.208:.176
  m.path([[0,1.884,-edge],[0,1.923,-.126],[0,1.991,0],[0,1.923,.126],[0,1.884,edge]],
    bar?.014:.011,k.teak,false,14,6)
  if(bar)m.pipe([0,1.884,-.21],[0,1.884,.21],.009,k.teak,.009,8)
}

function slacks(m,length,mat,phase){
  // Two folded legs go up and over the lower rail, with staggered cuffs.
  for(const sign of [-1,1]){
    const shape=(s,t)=>{
      const z=(s-.5)*(.295-t*.053)+.023*sin(2.2*t+phase)
      const d=t*(length+.028*sign),a=min(.5*pi,d/.019)
      const x=.019*sin(a)+.006*sin(17*s+t)+.006*cos(7*s+phase)
      return [sign*x,1.902-.019*(1-cos(a))-max(0,d-.019*pi*.5)+.019*s*t,z]
    }
    m.sheet(12,14,shape,mat,(s,t)=>[s*.3,t*length])
    m.sheet(12,2,(s,t)=>{
      const p=shape(s,.921+t*.078);p[0]+=.002*sign;return p
    },mat,(s,t)=>[s*.3,t*.042])
  }
}

function garment(m,type,length,mat,phase,front){
  const dress=type==='dress',coat=type==='coat',jacket=coat||type==='blazer'
  const size=jacket?.046:.034,hem=dress?.265:jacket?.233:.222
  const seam=finish('cloth',mat.rgb.map(c=>c*.81),1.72,.118)
  const notch=(s,t,extra=0)=>{
    const angle=s*tau,drop=t*length
    const flare=sin(min(1,drop/.081)*pi*.5)
    const waist=Math.exp(-((drop-.377)**2)/.017)
    const z=.065+(.208-.065)*flare+(hem-.208)*t-(dress?.061:coat?.04:.012)*waist
    const rib=.008*sin(11*angle+phase+2*t)+.006*cos(6*angle+phase*.76+3*t)
    const fold=rib*(.36+sin(t*2.3))
    const x=(size+fold+extra)*(1-waist*.16)*(.662+.338*flare)
    const wave=t*(.012*cos(3*angle+phase)+.017*sin(angle-.27))
    return [front*x*cos(angle)+.006*sin(4*t+phase),
      1.993-drop+wave-.019*cos(angle)**2*(1-t),sin(angle)*(z+fold+extra)]
  }
  m.sheet(24,18,notch,mat,(s,t)=>[s*.925,t*length])
  for(const [start,span] of [[0,.041],[1-.026/length,.025/length]]){
    m.sheet(24,2,(s,t)=>notch(s,start+span*t,.0025),seam,(s,t)=>[s*.93,t*length*span])
  }
  if(!dress)for(const side of [-1,1]){
    const reach=(jacket?.598:.477)+.061*sin(phase+.24*side)
    const sleeve=(s,t,bias=0)=>{
      const a=s*tau
      const r=(.059-.024*t+.005*sin(6*a+phase+4*t)+bias)*(.35+.65*sin(min(1,t*6)*pi*.5))
      const elbow=.016*sin(t*3.76)+.012*cos(phase+side*t)
      const centre=.164+.014*min(1,t*6)+.05*sin(1.94*t)+.009*sin(phase+t*3)
      return [front*(.68*r*cos(a)+elbow),1.958-t*reach+.016*sin(a+.345)*t-.026*sin(a)*(1-t)**4,
        side*(centre+r*sin(a))]
    }
    m.sheet(12,14,sleeve,mat,(s,t)=>[s*.28,t*reach])
    m.sheet(12,2,(s,t)=>sleeve(s,.901+.099*t,.0029),seam,(s,t)=>[s*.21,t*.05])
    m.ball(...sleeve(.052,.956,.006),.004,.006,.006,jacket?horn:pearl,0,6)

    // Turn the collar or lapel back from the centre opening.
    const panel=(s,t)=>{
      const w=side*((jacket?.172:.146)*(1-t)+.044*t)*(.128+.872*s)
      const p=notch(w,t*(jacket?.315:.129)/length,.006)
      p[0]+=front*.012*sin(s*pi)
      p[1]-=.046*s*(1-t)
      return p
    }
    m.sheet(5,7,panel,mat,(s,t)=>[s*.105,t*.226])
    m.path([0,.178,.54,.84,1].map(t=>panel(1,t)),.0017,seam,false,9,4)
  }
  if(!dress){
    const start=jacket?.297:.121
    m.sheet(2,12,(s,t)=>notch((s-.5)*.014,start+(1-start)*t,.003),seam)
    for(let i=0;i<(jacket?3:5);i++){
      const p=notch(0,start+.044+.099*i/length,.006)
      m.ball(...p,.004,.008,.008,jacket?horn:pearl,0,6)
    }
  }
  if(coat || dress){
    m.sheet(24,2,(s,t)=>notch(s,(.35+.044*t)/length,.007),coat?saddle:seam,(s,t)=>[s*.748,t*.041])
    const p=notch(.035,.371/length,.009)
    m.box(...p,.012,.043,.054,coat?k.brass:mat,.004)
    if(dress)for(const sign of [1,-1]){
      m.sheet(3,9,(s,t)=>{
        const q=notch(.035+sign*(.024*s+.052*t),(.388+.22*t)/length,.013)
        q[0]+=.011*front*sin(pi*t)
        return q
      },seam)
    }
  }
}

function rack(m,row,front){
  for(const [x,type,length,mat] of rails[row]){
    const phase=m.random()*tau
    const yaw=(type==='empty'?.374:.125)*sin(phase)
    m.group(x,0,0,yaw,()=>{
      hanger(m,type==='empty'||type==='trousers')
      if(type==='trousers')slacks(m,length,mat,phase)
      else if(type!=='empty')garment(m,type,length,mat,phase,front)
    })
  }
}

export function dressing(m){
  scarf(m)
  for(const sign of [1,-1]){
    m.group(18.785,0,-3.287*sign,sign===1?0:pi,()=>{
      for(const i of [-1,0,1])m.group(i*2.2164,0,0,0,()=>rack(m,(sign===1?1:4)+i,sign))
    })
  }
}

// A silk twill scarf draped diagonally across the two folded garments. It
// comes to rest on the stone, short of the front edge of the dressing island.
function scarf(m){
  const silk=finish('silk','914c36',2.84,.235)
  const profile=[
    [18.298,1.029],[18.542,1.03],[18.681,1.029],[18.706,1.023],
    [18.718,1.003],[18.727,.982],[18.748,.977],[18.762,.969],
    [18.769,.935],[18.781,.919],[18.803,.915],[18.947,.915]
  ]
  function fabric(s,t,lift=0){
    const i=min(profile.length-2,Math.floor(t*(profile.length-1)))
    const v=t*(profile.length-1)-i
    const x=profile[i][0]*(1-v)+profile[i+1][0]*v
    const y=profile[i][1]*(1-v)+profile[i+1][1]*v
    const wave=sin(16.3*s-4.1*t+1.74*sin(5*s+t))
    const fold=.005+.013*(1+wave)+.005*cos(28*s-3*t)+lift
    const drape=sin(pi*max(0,min(1,(t-.207)/.69)))
    return [x+fold*drape+.026*s*(1-drape),y+fold*(1-drape),-1.176+.167*s+.072*t+.016*sin(9*t+2*s)]
  }
  m.sheet(31,44,fabric,silk,(s,t)=>[s*.184,t*.763])
  for(const s0 of [.052,.106,.891,.924]){
    m.sheet(1,44,(s,t)=>fabric(s0+.017*s,t,.0012),cord,(s,t)=>[s*.006,t*.823])
  }
}

// All shelving and shoes remain on their original supports. Give the soft
// piles a little shear and the pairs different wear, without moving the rails.
export function looselyArrange(g){
  const a=g.attributes,p=a.position,n=a.normal
  for(let i=0;i<p.count;i++){
    const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
    let cx,cz,angle,scale=1,base=0
    if(x>18.36&&x<18.76&&z>.731&&z<1.173&&y>.913&&y<1.3){
      cx=18.561;cz=.951;angle=.97
    }else{
      if(abs(abs(z)-3.287)>.313)continue
      const sign=Math.sign(z),bay=Math.round((x-18.785)/1.1082)
      const centre=18.785+bay*1.1082,side=Math.sign(x-centre)
      const offset=abs(x-centre)
      if(offset>.468 || offset<.023)continue
      const section=sign+bay*3.472+side*2.063
      if(y>.161&&y<.285){
        cx=centre+side*(abs(bay)===1?.241:.223)
        cx+=Math.sign(x-cx)*.072
        cz=sign*(3.287-(abs(bay)===1?.061:.073))
        base=.168
        angle=.163*sin(section+cx*3.47)
        scale=1.084+.175*cos(section)
      }else if(abs(bay)===1&&a.detail.getX(i)===2&&y>.677&&y<2.095){
        const row=Math.floor((y-.155)/.514)
        if(row<1||row>3)continue
        const phase=section+row*2.183
        cx=centre+side*.241;cz=sign*(3.287-.077)
        base=.169+.514*row
        scale=.994+.159*cos(phase)
        angle=.113*sin(phase)+.037*sin(phase+37*y)
      }else continue
    }
    const c=cos(angle),s=sin(angle)
    p.setXYZ(i,cx+(x-cx)*c+(z-cz)*s,base+(y-base)*scale,cz+(z-cz)*c-(x-cx)*s)
    const u=n.getX(i),v=n.getY(i)/scale,w=n.getZ(i)
    const length=Math.hypot(u,v,w)||1
    n.setXYZ(i,(u*c+w*s)/length,v/length,(w*c-u*s)/length)
  }
  g.computeBoundingBox()
  g.computeBoundingSphere()
}
