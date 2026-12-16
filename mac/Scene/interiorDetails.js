import { finish } from './interiorModel.js'

function lantern(m,k,x,z,base,height){
  m.turn(x,base,z,[[0,0],[.17,0],[.18,.024],[.15,.043],[.034,.044],[.018,height-.114]],k.bronze,36)
  m.turn(x,base+height,z,[[.247,-.161],[.21,.169]],k.shade,44)
  m.turn(x,base+height,z,[[0,-.148],[.237,-.148]],k.lamp,40)
  m.turn(x,base+height,z,[[.208,.168],[0,.168]],k.lamp,40)
  m.turn(x,base+height,z,[[.234,-.163],[.252,-.163],[.252,-.156],[.242,-.156]],k.bronze,44)
  m.turn(x,base+height,z,[[.204,.165],[.215,.165],[.215,.173],[.204,.173]],k.bronze,44)
}
function books(m,k,x,y,z,amount){
  const pages=finish('paper','c8bb9f',1,.081)
  const jacket=[k.russet,k.moss,k.sand,k.smoked,k.flax,k.clay]
  for(let i=0;i<amount;i++){
    const w=.355-.024*i,h=.033
    m.group(x,y+h*(i+.5),z,(m.random()-.5)*.239,()=>{
      m.box(0,0,0,w,h-.004,.238,pages,.002)
      for(const s of [-1,1])m.box(0,s*(h-.003)*.5,0,w+.003,.003,.248,jacket[(i+1)%6])
      m.box(0,0,-.123,w,h,.006,jacket[(i+1)%6])
      m.box(-w*.363,0,-.128,.007,.024,.006,k.bronze)
    })
  }
}
function editions(m,k,x,y,z,count){
  const covers=[k.umber,k.sand,k.moss,k.smoked,k.russet,k.matte,finish('paper','c0b59e',1,.14)]
  for(let i=0;i<count;i++){
    const w=.022+.042*m.random()
    const h=.207+.13*m.random()
    const d=.163+.079*m.random()
    const color=covers[Math.floor(m.random()*covers.length)]
    m.box(x+w*.5,y+h/2,z,w,h,d,color)
    m.box(x+w*.5,y+h*.812,z-d*.5-.002,w*.84,.008,.006,k.sand)
    m.box(x+w*.5,y+h*.116,z-d*.5-.002,w*.76,.004,.006,k.bronze)
    x+=w+.005
  }
}
function vessel(m,x,y,z,mat,scale=1,narrow=false){
  const r=.116*scale
  // Denser profile samples remove the kinks that read as vertical facets in
  // the highlight; tall bottles also get 48 radial segments for close views.
  const profile=narrow
    ? [[0,0],[.63,0],[.702,.11],[.74,.34],[.75,.72],[.75,1.13],[.722,1.38],[.657,1.6],
       [.53,1.79],[.39,1.89],[.26,1.94],[.245,2.24],[.24,2.66],[.17,2.66],[.18,2.09],[0,.41]]
    : [[0,0],[.7,0],[.835,.1],[.905,.28],[.96,.48],[1,.66],[.992,.79],[.96,.95],
       [.89,1.13],[.8,1.28],[.69,1.45],[.6,1.63],[.535,1.82],[.49,2.02],[.41,2.02],
       [.43,1.45],[.43,1.08],[0,.57]]
  m.turn(x,y,z,profile.map(([w,h])=>[r*w,r*h]),mat,scale>=1.3?48:32)
}
function plant(m,x,y,z,size,count,species=3,clearance=null){
  const stem=finish('metal','506239',1,.15)
  // Optional horizontal keep-out for the frond canopy: a box in plant-local
  // X/Z or a circle radius. Leaves whose natural arch would leave it are
  // bent upright (and shortened only if the blade width still escapes), so
  // the canopy stays inside the pot's non-walkable footprint and off walls.
  const fits=(angle,len,up)=>{
    if(!clearance)return true
    const arc=(1.44-up)*len,w=(.21+up*.071)*len,lat=w*.5+.041*len
    const sa=Math.sin(angle),ca=Math.cos(angle)
    for(const f of [0,.23*arc,.78*arc,1.01*arc])for(const l of [-lat,lat]){
      const dx=sa*f+ca*l,dz=ca*f-sa*l
      if(clearance.r!=null){
        if(dx*dx+dz*dz>clearance.r*clearance.r)return false
      }else if(dx<clearance.x[0]||dx>clearance.x[1]||dz<clearance.z[0]||dz>clearance.z[1])return false
    }
    return true
  }
  for(let i=0;i<count;i++){
    const angle=i*2.37+.23*m.random()
    let len=size*(.57+.51*m.random())
    let up=.5+.493*m.random()
    if(clearance&&!fits(angle,len,up)){
      if(fits(angle,len,1.44)){
        let lo=up,hi=1.44
        for(let k=0;k<24;k++){const mid=(lo+hi)*.5;if(fits(angle,len,mid))hi=mid;else lo=mid}
        up=hi
      }else{
        let lo=0,hi=1
        for(let k=0;k<24;k++){
          const s=(lo+hi)*.5
          if(fits(angle,len*s,1.44))lo=s;else hi=s
        }
        len*=lo;up=1.44
      }
    }
    const arc=(1.44-up)*len
    const w=(.21+up*.071)*len
    const leaf=finish('leaf',[.495+m.random()*.284,.634+m.random()*.32,.49],1,.32)
    m.group(x,y,z,angle,()=>{
      m.pipe([0,0,0],[0,len*.431,.28*arc],.006*len,stem,.003*len,5)
      m.sheet(5,9,(s,t)=>[
        (s-.5)*w+.041*len*Math.sin(t*3.4),
        len*(.38+.78*t-.87*(1.-up)*t*t)-Math.abs(s-.5)*len*.037,
        arc*(.23+t*.78)
      ],leaf,(s,t)=>[(species+.018+.964*s)*.25,.012+.975*t])
    })
  }
}
function blossoms(m,x,y,z){
  const petal=finish('paper','f2e7cd',1,.16,.112)
  const heart=finish('paper','eda857',1,.13,.092)
  const stem=finish('paper','556037',1,.1)
  // A few cut sprigs over the mouth of the vase. Each flower opens in a
  // different direction, with curled petals around the yellow throat.
  const bloom=(u,v,w,angle,r)=>{
    m.group(u,v,w,[.49+angle*.18,angle,.29],()=>{
      m.ball(0,.005,0,.009,.007,.009,heart,0,8)
      for(let i=0;i<5;i++)m.group(0,0,0,i*2*Math.PI/5,()=>{
        m.sheet(4,5,(s,t)=>{
          const width=.81*Math.pow(Math.sin(Math.PI*t),.55)
          return [r*((s-.5)*width+t*.172),r*(.64*t-.45*t*t+.12*s*s),r*(.05+.93*t)]
        },petal)
      })
    })
  }
  for(const [angle,h,reach] of [[.55,.463,.264],[2.77,.343,.181],[4.48,.508,.174]]){
    m.group(x,y,z,angle,()=>{
      m.path([[0,-.037,0],[.007,h*.36,reach*.13],[-.021,h*.78,reach*.63],[0,h,reach]],.0038,stem,false,12,5)
      bloom(0,h,reach,.67*angle,.043)
      for(const s of [-1,1]){
        const end=[.078*s-.012,h-.093+.022*s,reach*.758+.039]
        m.path([[-.016,h*.639,reach*.46],[-.01+.032*s,h*.726,reach*.62],end],.0029,stem,false,6,4)
        if(h<.38&&s===1)m.ball(...end,.011,.018,.011,petal,0,8)
        else bloom(...end,1.09*s,.034+.004*s)
      }
    })
  }
}
function cup(m,k,x,y,z,scale=1){
  const glaze=finish('porcelain','ab9e86',1,.81)
  m.group(x,y,z,0,()=>{
    const ring=curve=>curve.map(([r,h])=>[r*scale,h*scale])
    m.turn(0,0,0,ring([[0,0],[.052,0],[.078,.009],[.076,.012],[.039,.006],[0,.006]]),k.clay,22)
    m.turn(0,0,0,ring([[0,.006],[.031,.006],[.033,.011],[.042,.017],[.047,.043],[.048,.07],[.044,.07],[.041,.032],[0,.022]]),glaze,24)
    m.turn(0,0,0,ring([[0,.049],[.043,.049]]),finish('tea','4b200c',1,.89),22)
    m.path([[.044,.055,0],[.069,.052,0],[.068,.036,0],[.042,.022,0]].map(row=>row.map(a=>a*scale)),.004*scale,glaze,false,12,5)
  })
}
function teapot(m,k,x,y,z){
  m.group(x,y,z,.23,()=>{
    m.turn(0,0,0,[[0,0],[.072,0],[.085,.009],[.112,.042],[.117,.088],[.108,.119],[.079,.152],[.088,.166],[0,.166]],k.black,36)
    m.turn(0,.166,0,[[0,0],[.083,0],[.057,.009],[.014,.012],[.014,.031],[0,.038]],k.bronze,28)
    m.path([[-.101,.102,0],[-.128,.176,0],[-.11,.254,0],[0,.286,0],[.103,.254,0],[.126,.174,0],[.098,.114,0]],.009,k.teak)
    m.pipe([.092,.063,.048],[.176,.118,.116],.04,k.black,.024)
    m.pipe([.176,.118,.116],[.186,.176,.129],.024,k.black,.016)
  })
}
function bowl(m,k,x,y,z,r,n){
  const glaze=finish('porcelain','ac9781',1,.72)
  for(let i=0;i<n;i++){
    const profile=[[0,0],[.42,0],[.46,.06],[.74,.17],[.97,.42],[1,.55],[.945,.556],[.82,.32],[.52,.13],[0,.119]]
    m.turn(x,y+i*.024,z,profile.map(([w,h])=>[w*r,h*r]),i%2?k.clay:glaze,24)
  }
}

function beverageBar(m,k){
  const y=.947
  // A small collection of tea ware rather than a row of identical silhouettes.
  m.box(9.354,y+.02,25.348,.773,.036,.364,k.smoked,.013,0,2)
  teapot(m,k,9.233,y+.039,25.386)
  cup(m,k,9.511,y+.04,25.268,.97)
  cup(m,k,9.605,y+.04,25.457,.97)
  for(let i=0;i<3;i++){
    const x=10.094+.189*i,z=25.468-.094*(i%2),h=.213+.061*(i%2)-i*.025
    m.turn(x,y,z,[[0,0],[.073,0],[.076,.012],[.076,h-.022],[.064,h],[0,h]],i===0?k.cream:k.black,22)
    m.turn(x,y+h,z,[[0,0],[.073,0],[.073,.016],[.061,.023],[0,.023]],k.teak,22)
  }
  for(let i=0;i<2;i++){
    const x=11.078+i*.414,z=25.529-i*.052
    const h=.591-i*.093
    m.group(x,y+h*.5,z,[-.18,-.05,i*.045],()=>{
      m.box(0,0,0,.38,h,.043,i?k.pale:k.teak,.021)
      m.box(0,h*.53,0,.104,.121,.034,k.smoked,.016)
    })
  }
  bowl(m,k,11.216,y,25.226,.159,3)
  vessel(m,8.107,y,25.374,k.clay,1.311)
  plant(m,8.107,y+.248,25.374,.416,19,3)
  // Groups share the same shelf planes but have clear negative spaces.
  editions(m,k,7.89,1.868,25.414,9)
  bowl(m,k,8.692,1.868,25.438,.147,4)
  bowl(m,k,9.036,1.868,25.412,.108,2)
  vessel(m,10.375,1.868,25.441,k.black,.89)
  vessel(m,10.646,1.868,25.446,k.cream,1.056,true)
  editions(m,k,11.052,1.868,25.445,12)
  vessel(m,8.431,2.585,25.413,k.cream,1.36)
  vessel(m,8.761,2.585,25.409,k.clay,.93,true)
  books(m,k,9.785,2.586,25.421,4)
  bowl(m,k,10.328,2.586,25.435,.166,2)
  vessel(m,11.583,2.585,25.432,k.black,.885)
  plant(m,11.583,2.755,25.432,.307,9,2)
  // Shelves by the sofa.
  editions(m,k,.656,.435,25.155,15)
  books(m,k,.856,1.042,25.176,4)
  vessel(m,1.388,1.042,25.166,k.clay,1.032,true)
  bowl(m,k,1.132,1.649,25.155,.159,3)
  vessel(m,.885,2.256,25.163,k.cream,1.08,true)
  vessel(m,1.138,2.256,25.154,k.black,.949)
  books(m,k,1.176,2.865,25.174,4)
}

// Lounge lanterns: [x, z, base, height, power]. The emissive centre is
// base + height; loungeLights derives its entries from this same list.
export const loungeLanterns=[
  [1.12,23.28,.021,1.47,.95],
  [4.62,25.28,.877,.433,.67]
]
export function dress(m,k){
  for(const [x,z,base,height] of loungeLanterns)lantern(m,k,x,z,base,height)
  books(m,k,4.162,.437,21.729,3)
  books(m,k,2.456,.879,25.32,2)
  cup(m,k,3.725,.438,21.61,1.16)
  vessel(m,3.399,.437,21.85,k.clay,1.44)
  plant(m,3.399,.745,21.85,.327,9)
  blossoms(m,3.399,.745,21.85)
  // The corner pots keep their collision footprints; each canopy is fitted
  // inside its non-walkable footprint (left: solid rectangle, right: the pot
  // walk circle) so no leaf enters the aisle, the walls or eye height.
  for(const [x,z,clearance] of [
    [1.02,24.714,{x:[-.625,.495],z:[-.659,.501]}],
    [11.805,20.301,{r:.405}]
  ]){
    m.turn(x,0,z,[[0,0],[.194,0],[.234,.13],[.267,.502],[.246,.539],[.214,.539],[.213,.47],[0,.469]],k.clay)
    plant(m,x,.462,z,x>6?1.053:1.25,17,1,clearance)
  }
  m.turn(9.75,.787,21.94,[[0,0],[.12,0],[.245,.086],[.248,.098],[.22,.092],[.09,.025],[0,.025]],k.black,36)
  // Six tangerines nestled in a hand-thrown bowl, one resting above them.
  const peel=['a55215','ae6319','a8601d','a14817','ad5818','b67424','b75e17']
  const foliage=finish('paper','405431',1,.28)
  for(let i=0;i<7;i++){
    const a=i*Math.PI/3+.52,r=i===6?.018:.11
    const size=.058+.004*Math.sin(5*i)
    const y=i===6?.939:.874+.005*Math.sin(7*i)
    m.group(9.75+r*Math.cos(a),y,21.94+r*Math.sin(a),[.34,a+.57,.3],()=>{
      m.ball(0,0,0,size,size*.91,size,finish('paper',peel[i],1,.34))
      m.pipe([0,size*.87,0],[.004,size,0],.005,foliage,.003,6)
      if(i===1||i===3||i===6)m.sheet(4,6,(s,t)=>[
        .003+.067*t,size+.013*Math.sin(t*4.17)-.015*t,
        (s-.5)*.042*Math.max(.04,Math.sin(Math.PI*t))
      ],foliage)
    })
  }
  beverageBar(m,k)
}
