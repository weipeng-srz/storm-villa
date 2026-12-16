import { finish } from './interiorModel.js'
export const PI=Math.PI
export const c={
  walnut:finish('wood','83543a',.92,.32), teak:finish('wood','995f3e',.81,.38),
  wenge:finish('wood','513829',.69,.36), smoked:finish('wood','362b27',.77,.33),
  elm:finish('wood','bd935e',.86,.35), cedar:finish('wood','ae7754',.91,.19),
  basalt:finish('rock','575454',.65,.22), travertine:finish('stone','bcb3a3',.73,.29),
  calacatta:finish('stone','e6dfd2',.64,.39), oyster:finish('stone','bfbbb6',1.17,.24),
  matte:finish('paper','221d1a',1,.18), ebony:finish('metal','131b1d',1,.43),
  lacquer:finish('metal','192325',1,.79), satin:finish('metal','828788',1,.64),
  bronze:finish('metal','795536',1,.66), brass:finish('metal','b9925f',1,.72),
  copper:finish('metal','a45c3b',1,.71), ice:finish('metal','b0b9bd',1,.82),
  stoneware:finish('porcelain','e7dece',1,.37), celadon:finish('porcelain','849990',1,.48),
  jade:finish('porcelain','385556',1,.52), ink:finish('porcelain','23292a',1,.46),
  espresso:finish('tea','3b2219',1,.68), smoke:finish('tea','42585d',1,.89),
  flax:finish('cloth','cbb69b',1.52,.12), linen:finish('cloth','e2d6bb',1.48,.11),
  umber:finish('cloth','75452b',1.25,.25), chestnut:finish('cloth','a46541',1.33,.28),
  moss:finish('cloth','636951',1.29,.19), pine:finish('cloth','3b504a',1.34,.19),
  green:finish('leaf','345131',1,.14), newLeaf:finish('leaf','79824c',1,.17),
  strip:finish('lit','ffbc6a',1,0,1.02), light:finish('lit','ffe4b6',1,0,1.16),
  pearl:finish('shade','ffe3b4',1,.08), pulp:finish('paper','e5dbca',1,.12)
}

// Thin dark joint, fillet and draw edge together read as a continuous
// recessed pull even from the other side of the garden glass.
export function cabinetry(m,x,z,w,d,h,n,wood=c.walnut,drawers=3){
  m.group(x,0,z,0,()=>{
    m.box(0,.059,-.02,w-.109,.118,d-.11,c.matte)
    // Recessed from the drawer fronts, but proud of the kickboard so
    // the opal strip remains visible below the cabinet at grazing angles.
    m.box(0,.097,d/2-.078,w-.122,.013,.014,c.strip,.002)
    m.box(0,.5*(h+.115),-.016,w-.016,h-.115,d-.037,c.matte)
    const dx=(w-.018)/n,dy=(h-.123)/drawers
    for(let u=0;u<n;u++)for(let j=0;j<drawers;j++){
      const a=dx*(u+.5-n/2),y=.121+dy*(j+.5)
      m.box(a,y,d*.5-.015,dx-.009,dy-.015,.027,wood,.003)
      m.box(a,y+dy*.5-.016,d*.5-.004,dx-.026,.006,.015,c.bronze)
    }
    for(const s of [-1,1])m.box(s*(w*.5-.008),h*.5+.049,0,.016,h-.097,d,wood)
  })
}

export function ring(m,x,y,z,r,h,material=c.brass,segments=32){
  m.turn(x,y,z,[[r-h,0],[r,h],[r-h,h*2]],material,segments)
}

export function cup(m,x,y,z,mat=c.celadon,handle=false){
  m.turn(x,y,z,[[0,0],[.032,0],[.037,.004],[.044,.081],[.042,.087],[.038,.087],[.034,.013],[0,.012]],mat,20)
  m.turn(x,y,z,[[0,.073],[.039,.073]],c.espresso,18)
  if(handle)m.group(x,y,z,0,()=>m.path([[.039,.07,0],[.067,.069,0],[.071,.036,0],[.04,.024,0]],.0058,mat,false,11,6))
}

export function vessel(m,x,y,z,r,h,material,form=0){
  const shapes=[
    [[0,0],[.65,0],[.72,.026],[.95,.21],[1,.43],[.94,.68],[.49,.91],[.46,1],[.37,1],[.37,.94],[0,.34]],
    [[0,0],[.77,0],[.93,.023],[1,.092],[1,.54],[.89,.62],[.42,.71],[.37,.76],[.38,.975],[.44,.982],[.44,1],[.23,1],[.22,.748],[0,.566]],
    [[0,0],[.47,0],[.48,.098],[.84,.399],[1,.941],[.989,1],[.957,1],[.79,.466],[.41,.154],[0,.14]]
  ]
  m.turn(x,y,z,shapes[form].map(([u,v])=>[u*r,v*h]),material,28)
}

export function branch(m,x,y,z,size,count=8,flowers=false){
  // Vary the angle, curvature and age of each stem. Each leaf has a
  // raised central vein and a tip that curls back under its own weight.
  for(let i=0;i<count;i++){
    const h=size*(.51+m.random()*.54),d=size*(.12+m.random()*.46)
    m.group(x,y,z,i*2.4+.35*m.random(),()=>{
      const curve=t=>[d*.135*Math.sin(t*3.47),h*t,d*t*t]
      m.path([curve(-.15),curve(.28),curve(.59),curve(.82),curve(1)],.004*size,c.green,false,8,5)
      for(let j=0;j<4;j++){
        const base=.3+j*.225,r=size*(.139+m.random()*.151),s=j%2?1:-1
        const p=curve(base)
        m.sheet(4,6,(u,t)=>{
          // Keep a sliver of blade width at base and tip. A row collapsing
          // to a single point produces zero-area triangles and an undefined
          // shading normal there; 2% of the width is invisible at leaf scale.
          const width=Math.max(.02,Math.sin(PI*t)**.86)*r*.194
          return [p[0]+s*t*r*.62,p[1]+r*(.873*t-.576*t*t)-width*Math.abs(u-.5),
            p[2]+t*r*.553+width*(u-.5)*2]
        },j===3||i%4===0?c.newLeaf:c.green)
      }
      if(flowers&&i%3!==0)m.group(...curve(1),0,()=>{
        for(let j=0;j<5;j++)m.group(0,0,0,j*2*PI/5,()=>{
          m.sheet(4,4,(u,t)=>[
            (u-.5)*.057*size*Math.sqrt(Math.sin(t*PI)),size*(.046*t-.012*t*t+.021*Math.abs(u-.5)),.064*t*size
          ],c.pulp)
        })
        m.ball(0,.023*size,0,.016*size,.02*size,.016*size,c.brass,0,8)
      })
    })
  }
}

export function curtains(m,side,end=3.513,reach=.661,material=c.flax){
  // Ripple-fold curtains stack to the jamb, preserving the outward view.
  const x=15.76,z=end*side
  m.box(x,2.917,z-reach*side/2,.051,.049,reach+.067,c.bronze,.005)
  const eq=(s,t)=>{
    const phase=s*PI*11.4+.156*Math.sin(s*9+t*3.1)+.17*Math.sin(5*t)
    return [x+.034*Math.cos(phase)+.006*Math.cos(2*phase)+.011*(1.-t),
      .028+2.872*t+.011*(1.-t)*Math.cos(phase),z-side*s*reach*(1+.199*(1.-t))]
  }
  m.sheet(72,16,eq,material,(u,v)=>[u*.89,v*2.8])
  m.sheet(72,1,(u,v)=>{const p=eq(u,.013+v*.004);p[0]+=.003;return p},c.umber)
}

export function rug(m,x,z,w,d,material){
  m.box(x,.009,z,w,.018,d,material,.008,0,2)
  for(const sign of [-1,1]){
    for(const edge of [.046,.065]){
      m.box(x,.0189,z+sign*(d/2-edge),w-.08,.002,.005,c.flax)
      m.box(x+sign*(w/2-edge),.0189,z,.005,.002,d-.08,c.flax)
    }
    for(let k=0;k<56;k++){
      const u=x+(k-27.5)*(w-.12)/56
      m.pipe([u,.012,z+sign*(d/2-.008)],[u+.008*m.random(),.004,z+sign*(d/2+.038*m.random())],.004,c.flax,.002,4)
    }
  }
}

export function mounting(m,x,y,z){
  m.pipe([x,y,z],[x,2.937,z],.0048,c.matte,.0048,7)
  m.pipe([x,2.925,z],[x,2.955,z],.066,c.ebony,.066,16)
  m.pipe([x,2.895,z],[x,2.924,z],.014,c.brass,.014,10)
}

export function stack(m,x,y,z,n=3,w=.276){
  const cover=[c.pine,c.umber,c.flax,c.smoked]
  for(let j=0;j<n;j++){
    const h=.021+.018*m.random()
    m.group(x,y+h/2,z,.108*m.random()-.054,()=>{
      // The cover band caps the page block; the top and bottom guards stop
      // at the band's rear edge so their faces meet it along an edge only.
      // Overlapping them with the band (or recessing them vertically) would
      // leave coplanar cover faces or a 1-2 mm cloth seam.
      const band=w*.357,edge=band-.0045,half=w*.743/2
      m.box(0,0,0,w-.008,h-.005,w*.714,c.pulp)
      m.box(0,0,band,w,h,.009,cover[j%4])
      for(const s of [-1,1])m.box(0,s*(h/2-.002),(-half+edge)/2,w,.004,edge+half,cover[j%4])
    })
    y+=h
  }
  return y
}
