import { finish } from './interiorModel.js'

export const materials={
  walnut:finish('wood',[.618,.697,.796],.83,.37),
  teak:finish('wood',[.861,.961,1.061],.81,.41),
  ash:finish('wood',[1.34,1.47,1.74],.94,.35),
  dark:finish('wood',[.334,.389,.469],.77,.39),
  rock:finish('rock',[.688,.741,.817],1.18,.27),
  basalt:finish('rock',[.873,.909,.97],.785,.28),
  limestone:finish('stone',[.894,.902,.962],.83,.43),
  marble:finish('stone',[.499,.497,.51],1.26,.57),
  moss:finish('cloth',[.368,.463,.373],2.18,.13),
  rust:finish('cloth',[.803,.441,.265],2.38,.14),
  oat:finish('cloth',[1.066,1.101,1.158],2.19,.145),
  flax:finish('cloth',[.806,.831,.871],2.43,.116),
  linen:finish('cloth',[1.232,1.271,1.316],2.14,.142),
  umber:finish('cloth',[.431,.393,.362],1.98,.127),
  leather:finish('cloth',[.699,.428,.292],2.34,.36),
  bronze:finish('metal','875f39',1,.736),
  champagne:finish('metal','a07b53',1,.62),
  pewter:finish('metal','4c3c32',1,.583),
  iron:finish('metal','2b2522',1,.281),
  shade:finish('shade','ffb771',1,.161),
  glow:finish('diffuser','ffce83',1,.16),
  filament:finish('lit','ffb767',1,0,1.12),
  curtain:finish('silk',[1.16,1.19,1.26],1,.121),
  vessel:finish('porcelain','a6947c',1,.61),
  blackware:finish('porcelain','45372e',1,.716),
  celadon:finish('porcelain','728079',1,.69),
  paper:finish('paper','cfc0a4',1,.088),
  string:finish('paper','413429',1,.11),
  branch:finish('paper','514428',1,.134)
}
const k=materials
export const strip=y=>({...k.teak,id:16,emitterY:y})

export function curtains(m,left,right,front,ceiling){
  for(const sign of [1,-1]){
    const edge=sign===1?left+.074:right-.074
    const span=sign===1?.474:.579
    m.sheet(74,15,(s,t)=>{
      const wave=s*Math.PI*9.86+.174*Math.cos(3.4*t+7.7*s)
      return [edge+sign*s*(span+.115*(1-t)),
        .024+(ceiling-.071)*t+.012*Math.sin(wave)*(1.-t),
        front-.196+.052*Math.cos(wave)+.013*Math.sin(2*wave)-.06*(1.-t)]
    },k.curtain)
    m.pipe([edge,.036,front-.286],[edge,ceiling-.04,front-.286],.014,k.pewter,.014,8)
  }
}

export function rug(m,x,z,w,d,rgb){
  const mat=finish('rug',rgb,1,.082)
  m.box(x,.012,z,w,.024,d,k.umber,.009)
  m.sheet(1,1,(s,t)=>[x+(s-.5)*(w-.014),.029,z+(t-.5)*(d-.014)],mat)
}

// The frame stands clear of the mounting board. The ink and paper share one
// plane so the print remains stable when seen across the courtyard.
export function painting(m,x,y,z,w,h,variant=0,rotation=0){
  m.group(x,y,z,rotation,()=>{
    const edge=.024
    m.box(0,0,.012,w,h,.023,k.walnut)
    for(const s of [-1,1]){
      m.box(s*(w-edge)*.5,0,.046,edge,h,.069,k.pewter,.003)
      m.box(0,s*(h-edge)*.5,.046,w-edge*2,edge,.069,k.pewter,.003)
    }
    m.sheet(1,1,(u,v)=>[(u-.5)*(w-.036),(v-.5)*(h-.036),.054],finish('art','f6eddc',1,.14,variant))
  })
}

export function fluting(m,x,y,z,width,height,step=.074){
  const count=Math.floor(width/step)
  m.box(x,y,z,width,height,.026,k.dark)
  for(let i=0;i<count;i++){
    const a=(i+.5)/count-.5
    m.box(x+a*width,y,z+.025,width/count*.706,height,.038,i%3?k.walnut:k.teak,.003)
  }
}

export function porcelain(m,x,y,z,scale,material=k.vessel,form=0){
  const shape=[
    [[0,0],[.52,0],[.65,.071],[.927,.38],[1,.76],[.97,1.024],[.868,1.27],[.526,1.55],[.47,1.65],[.457,1.88],[.388,1.88],[.411,1.57],[0,.43]],
    [[0,0],[.47,0],[.568,.065],[.722,.349],[.819,.851],[.791,1.152],[.712,1.418],[.346,1.863],[.247,1.95],[.223,2.76],[.156,2.76],[.164,2.187],[0,.51]],
    [[0,0],[.39,0],[.41,.071],[.652,.162],[.955,.425],[1,.527],[.957,.558],[.891,.429],[.614,.223],[.356,.095],[0,.084]]
  ][form]
  m.turn(x,y,z,shape.map(([r,h])=>[scale*r,scale*h]),material,28)
}

export function books(m,x,y,z,n=3,w=.315){
  const covers=[k.moss,k.umber,k.rust,k.flax,k.walnut]
  let stack=y
  for(let i=0;i<n;i++){
    const width=w*(1.-i*.052),d=width*.744,h=.028+m.random()*.013
    m.group(x,stack+h*.5,z,(m.random()-.5)*.225,()=>{
      m.box(0,0,0,width-.008,h-.005,d-.012,k.paper)
      for(const s of [-1,1])m.box(0,s*(h-.003)*.5,0,width,.003,d,covers[i%5])
      m.box(0,0,d*.5-.002,width,h,.007,covers[i%5])
    })
    stack+=h
  }
  return stack
}
function bindings(m,left,y,z,space){
  const palettes=[k.rust,k.moss,k.flax,k.dark,k.umber,k.walnut,k.paper,k.ash]
  let cursor=left
  while(cursor<left+space-.066){
    const w=.022+.039*m.random(),h=.179+.134*m.random(),d=.159+.066*m.random()
    const cover=palettes[Math.floor(m.random()*palettes.length)]
    m.box(cursor+.5*w,y+h*.5,z,w,h,d,cover)
    m.box(cursor+.5*w,y+h*.811,z+.5*d+.002,w*.762,.008,.006,k.paper)
    if(m.random()>.536)m.box(cursor+.5*w,y+h*.132,z+.5*d+.002,w*.687,.005,.006,k.champagne)
    cursor+=w+.004
  }
}

export function leafSpray(m,x,y,z,size,count,species=2,clearance=null){
  for(let i=0;i<count;i++){
    const seed=i*2.397+m.random()*.393
    const length=size*(.694+m.random()*.406)
    let up=.534+m.random()*.454
    let fan=length*(1.35-up)
    const width=length*(.194+m.random()*.104)
    if(clearance){
      // Leaves pointing towards the corner grow more upright before reaching
      // the wall. Preserve their full blade width and the curved tip.
      const dx=Math.sin(seed),dz=Math.cos(seed),extra=width*.5+.03*length
      const spanX=(dx<0?clearance[0]:clearance[1])-Math.abs(dz)*extra
      const spanZ=clearance[2]-Math.abs(dx)*extra
      fan=Math.min(fan,spanX/(.001+1.07*Math.abs(dx)),spanZ/(.001+1.07*Math.max(0,dz)))
      up=Math.min(.993,Math.max(up,1.29-fan/length))
    }
    const leaf=finish('leaf',[.594+m.random()*.31,.645+m.random()*.387,.546],1,.264)
    m.group(x,y,z,seed,()=>{
      m.pipe([0,0,0],[0,length*.439,fan*.247],length*.0046,k.branch,length*.0024,5)
      m.sheet(5,8,(s,t)=>[
        (s-.5)*width+.029*length*Math.sin(2.91*t),
        length*(.37+.776*t-.93*(1.-up)*t*t)-Math.abs(s-.5)*length*.047,
        fan*(.19+.873*t)
      ],leaf,(s,t)=>[(species+.018+.964*s)*.25,.016+.965*t])
    })
  }
}

export function palm(m,x,z,size,clearance){
  const earth=finish('paper','352c21')
  m.turn(x,0,z,[[0,0],[.203,0],[.254,.05],[.297,.399],[.301,.48],[.289,.498],[.262,.498],[.257,.401],[0,.399]],k.marble,36)
  m.turn(x,.419,z,[[0,0],[.257,0]],earth,26)
  leafSpray(m,x,.414,z,size,16,1,clearance)
}

export function flowers(m,x,y,z,scale=1){
  const petal=finish('paper','edd4a6',1,.13)
  for(let i=0;i<8;i++){
    const h=(.311+.267*m.random())*scale
    const reach=(.105+.203*m.random())*scale
    m.group(x,y,z,i*2.351,()=>{
      m.path([[0,-.069,0],[0,h*.407,reach*.165],[.021,h*.69,reach*.541],[0,h,reach]],.003,k.branch,false,8,5)
      for(let j=0;j<4;j++){
        const q=m.random()*.28
        const end=[(j%2-.5)*.12*scale,h*(1.05-q),reach*(1.036-q*1.4)]
        m.pipe([0,end[1]-.056,end[2]-.027],end,.0021,k.branch,.0012,4)
        m.ball(...end,.016*scale,.011*scale,.018*scale,petal,[.27,i,.32],6)
      }
    })
  }
}

export function bookcase(m,x,z,w,yaw=0,variant=0){
  m.group(x,0,z,yaw,()=>{
    const h=2.71,divisions=Math.max(2,Math.round(w/.88))
    m.box(0,h*.5,-.142,w,h,.071,k.dark,.004)
    m.box(0,.308,.019,w,.514,.365,k.walnut,.011)
    for(let i=0;i<=divisions;i++){
      const px=(i/divisions-.5)*(w-.041)
      m.box(px,h*.5,0,.042,h,.393,k.walnut,.006)
      if(i===divisions)break
      const slot=(w-.041)/divisions,cx=px+.5*slot
      m.box(cx,.31,.212,slot-.047,.454,.027,k.teak,.004)
      m.box(cx,.501,.231,.132,.013,.022,k.champagne,.003)
      for(let j=0;j<4;j++){
        const floor=.593+j*.511
        const layout=(i*7+j*3+variant)%8
        if(layout===0||layout===2||layout===5){
          bindings(m,px+.048,floor,.036,slot*(layout===2?.79:.56))
          if(layout===0&&slot>.7)porcelain(m,cx+.214,floor,.043,.091,k.celadon,1)
        }else if(layout===1||layout===6){
          const top=books(m,cx-.094,floor,.041,layout===6?2:4,.289)
          if(layout===6)porcelain(m,cx-.095,top,.052,.097,k.vessel,2)
        }else if(layout===4){
          porcelain(m,cx+.075,floor,.015,.108,k.blackware)
          leafSpray(m,cx+.075,floor+.174,.017,.263,7,3)
        }else{
          porcelain(m,cx-.119,floor,.025,.132,layout===3?k.marble:k.vessel,layout===3?2:1)
          porcelain(m,cx+.126,floor,.037,.087,k.blackware,layout===3?1:0)
        }
      }
    }
    for(let i=0;i<5;i++){
      const y=.573+i*.511
      m.box(0,y,.021,w,.04,.376,i%2?k.teak:strip(y-.007),.004)
    }
    m.box(0,h-.048,0,w,.096,.4,k.dark,.008)
  })
}

export function lamp(m,x,z,base,light,style=0){
  const stem=light-base
  if(style===3){
    // A slim cantilevered reading light leaves room for a book and pen.
    m.turn(x+.121,base,z,[[0,0],[.098,0],[.108,.019],[.091,.034],[0,.034]],k.pewter,26)
    m.path([[x+.121,base+.027,z],[x+.121,light+.089,z],[x+.097,light+.114,z],[x,light+.114,z],[x,light+.072,z]],.008,k.champagne,false,24,8)
    m.turn(x,light,z,[[.144,-.024],[.14,.014],[.119,.038],[.071,.066],[.02,.067],[.016,.09],[0,.09]],k.iron,30)
    m.turn(x,light,z,[[0,-.044],[.104,-.04],[.138,-.021]],k.glow,30)
    return
  }
  m.turn(x,base,z,[[0,0],[.119,0],[.131,.012],[.116,.031],[.015,.032],[.015,stem+.032]],k.pewter,28)
  if(style===1){
    m.turn(x,base+.022,z,[[.066,0],[.119,.043],[.131,stem*.46],[.108,stem*.55],[.049,stem*.672],[.021,stem*.683]],k.limestone,28)
    m.turn(x,light,z,[[.241,-.036],[.233,.022],[.211,.074],[.165,.126],[.081,.157],[0,.166]],k.pewter,40)
    m.turn(x,light,z,[[0,-.099],[.149,-.088],[.198,-.066],[.231,-.036]],k.glow,36)
    m.turn(x,light,z,[[.234,-.039],[.242,-.037],[.242,-.032]],k.champagne,36)
  }else{
    if(style===0){
      m.turn(x,base+.025,z,[[.069,0],[.101,.026],[.102,stem*.371],[.088,stem*.577],[.041,stem*.687],[0,stem*.704]],k.marble,28)
    }
    m.turn(x,light,z,[[.213,-.146],[.191,.147]],k.shade,42)
    m.turn(x,light,z,[[0,-.14],[.206,-.14]],k.glow,32)
    m.turn(x,light,z,[[.19,.144],[0,.144]],k.glow,32)
    for(const s of [-1,1]){
      const r=s<0?.214:.192
      m.turn(x,light+s*.147,z,[[r-.005,-.003],[r+.003,-.003],[r+.003,.004],[r-.005,.004]],k.champagne,36)
    }
  }
}

export function lantern(m,x,y,z,r,ceiling=3.01,metal=false){
  m.pipe([x,ceiling-.011,z],[x,y+r*.194,z],.006,k.string,.006,8)
  m.turn(x,ceiling-.036,z,[[0,0],[.052,0],[.052,.035],[0,.035]],k.pewter,20)
  if(metal){
    const curve=[[1,0],[.978,.166],[.849,.388],[.64,.554],[.352,.664],[.106,.687],[.074,.892],[0,.906]]
    m.turn(x,y,z,curve.map(([a,b])=>[a*r,b*r]),k.bronze,40)
    m.turn(x,y,z,[[0,-.023],[r*.71,-.018],[r*.931,-.009],[r*.988,.001]],k.glow,40)
  }else{
    const profile=[]
    for(let i=0;i<=16;i++){
      const a=(i/16-.5)*2.98
      profile.push([r*Math.cos(a),.671*r*Math.sin(a)])
    }
    m.turn(x,y,z,profile,{...k.shade,intensity:2},48)
    m.turn(x,y+.665*r,z,[[.06,0],[.054,.043],[0,.043]],k.bronze,18)
    m.turn(x,y-.673*r,z,[[0,0],[.079,0],[.067,.012]],k.glow,20)
  }
}
