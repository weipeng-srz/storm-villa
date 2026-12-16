import { c } from '../Scene/socialWingObjects.js'
import { sin,cos,PI,tau,abs,bell,paper,glaze,ink,rust,cream,flax,petrol,within,disk,dish,drape,trace,spectacles,coaster,leather } from './LivedObjects.js'

// A small print of the estuary lives on the curved paper of the open folio.
// Every patch and text line uses the same tessellation as the page below.
function folio(m){
  m.box(0,.003,0,.51,.006,.326,petrol,.002)
  m.box(0,.007,0,.011,.008,.325,petrol,.003)
  for(const side of [-1,1]){
    // The right-hand (text) page is the one being read: it lies flat under
    // the reader's hand and only the far corner lifts. The left-hand plate
    // was turned earlier and keeps a longer fore-edge curl plus a soft
    // dog-ear near the reader (t=0 is the sofa side).
    const page=(s,t,dh=0)=>{
      const x=.003+.243*s
      const crease=.017*(1-Math.exp(-9*s))*(1-.65*s)
      const curl=side===1
        ? .0075*(s**6)*(t**4)+.0014*sin(3.47*s+t)
        : .017*(s**5)*(.42+.58*t*t)+.0019*sin(3.47*s+t)+
          .007*bell((s-.93)/.09)*bell((t-.11)/.15)
      return [side*x,.015+crease+curl+(side===1?.003*s:0)+dh,.156-.312*t]
    }
    m.sheet(32,12,(s,t)=>page(s,t),cream)
    for(const end of [0,1]){
      m.sheet(32,1,(s,t)=>{
        const [x,y,z]=page(s,end)
        return [x,.006+(y-.006)*t,z]
      },c.pulp)
      m.sheet(12,1,(s,t)=>{
        const [x,y,z]=page(end,s)
        return [x,.006+(y-.006)*t,z]
      },c.pulp)
    }
    for(let j=0;j<3;j++)m.sheet(12,1,(s,t)=>{
      const [x,y,z]=page(1,s)
      return [x+side*.0003,.006+(y-.006)*(.25*(j+1)+.043*t),z]
    },paper('c6af90'))
    if(side===1){
      for(let row=0;row<19;row++){
        if(row===10)continue
        const start=row===0?.28:.093
        const width=(row%9===0?.354:.704)+.084*m.random()
        m.sheet(22,1,(s,t)=>page(start+s*width,.839-.035*row-.009*t,.00064),ink)
      }
      m.sheet(20,1,(s,t)=>page(.087+s*.513,.877+.02*t,.00069),rust)
      m.sheet(6,1,(s,t)=>page(.782+.092*s,.053+.008*t,.0006),ink)
    }else{
      const image=(s,t,d)=>page(.088+s*.801,.224+t*.673,d)
      m.sheet(29,10,(s,t)=>image(s,t,.00071),paper('c4ccc2'))
      for(let j=0;j<3;j++){
        m.sheet(29,7,(s,t)=>{
          const ridge=.608-.135*j+.14*cos(4.26*s+j*2.1)+.044*sin(14*s+j)+.018*cos(41*s)
          return image(s,t*ridge,.00133+j*.00067)
        },paper(['859898','375965','1e4148'][j]))
      }
      m.sheet(14,3,(s,t)=>image(.648+.129*s,.797+.092*(t-.5)*Math.sqrt(1-(1.999*s-.9995)**2),.0014),rust)
      for(let i=0;i<3;i++)m.sheet(24,1,(s,t)=>page(.861-(i===1?.624:.741)*s,.17-.024*i-.007*t,.00063),ink)
    }
  }
  // Ribbon clears the gutter, then hangs over the lower page edge.
  m.sheet(2,14,(s,t)=>[(s-.5)*.012+.049*t,.013-.011*t+.003*sin(PI*t),.135+t*.088],rust)
}

function citrus(m){
  dish(m,9.116,.785,22.136,.122)
  const flesh=glaze('db8235'), pith=paper('f0d5a3')
  for(const [x,z,yaw] of [[-.034,.016,.04],[.002,.029,-.63],[.025,-.013,-1.04]]){
    m.group(9.116+x,.79842,22.136+z,yaw,()=>{
      m.ball(0,.011,0,.014,.011,.036,flesh,0,12)
      m.path([[-.003,.011,-.035],[0,.022,0],[.002,.013,.035]],.0011,pith,false,10,4)
    })
  }
  // Spiral of hand-torn peel on the side of the timber table.
  m.group(9.299,.785,22.013,.45,()=>{
    for(const [dy,mat] of [[.0002,pith],[.0024,glaze('ba5c1d')]])m.sheet(39,5,(s,t)=>{
      const a=s*6.921,r=.017+s*.055+.017*(t-.5)+.0019*sin(26*s)
      return [r*cos(a),dy+.018*s**5+.004*(1+sin(13*s+t))+.009*(t-.5)**2,r*sin(a)]
    },mat)
  })
}

export function lounge(m,move){
  const top=.4365
  move([4.162,.437,21.729],[4.202,top,21.612],.263,within(.201,.105,.161))
  // The cup was set down on bare stone once (the ring at 3.726,21.581), then
  // moved onto a coaster; it rides 3 mm up on the cork.
  move([3.725,.438,21.61],[3.783,top+.003,22.019],-.757,within(.105,.087,.1))
  coaster(m,3.783,top,22.019,.104,'a97d53',true)
  m.group(4.252,top,22.021,-.196,()=>folio(m))
  spectacles(m,4.196,top+.09945,21.615,.063)
  trace(m,3.726,top,21.581,.061,'927b62')
  // A second cork coaster waits on the reading side, where the armchair
  // guest sets a cup; it stays clear of the vase foot and the old ring. Its
  // muted taupe and grain read as cork on the pale travertine, not as a flat
  // orange disc in the close-up table shot.
  coaster(m,3.10,top,21.66,.090,'8a765a',false)
  // One chair was turned as the diner left the table.
  move([8.737,-.01,22.733],[8.728,-.01,22.785],-.192,within(.323,.922,.304))
  citrus(m)
}

// The unstructured leather sides taper to an uneven, open mouth. Handle
// anchors follow the edge, as do the seams along the two side gussets.
function carryall(m){
  const hide=leather('415b58',1.42,.35),tan=leather('a76338',1.47,.36)
  const grip=leather('8b532f',1.47,.45),scuff=leather('4a5f5b',1.42,.34)
  const side=(s,t)=>{
    const a=tau*s,u=Math.sign(cos(a))*abs(cos(a))**.47,v=Math.sign(sin(a))*abs(sin(a))**.61
    const crease=.007*sin(3*a+5*t)+.005*sin(a*8-4*t)
    const y=t*(.219+.032*abs(u)+.013*sin(3*a+.786))
    return [u*(.182+t*.024)+.016*t*t,y,v*(.08+.006*sin(PI*t)-.021*t*t+crease)+.011*t*t*u]
  }
  m.sheet(64,14,side,hide,(s,t)=>[1.07*s,.24*t])
  m.box(0,.004,0,.331,.009,.142,scuff,.004)
  m.path(Array.from({length:56},(_,i)=>side(i/56,1)),.0043,tan,true,64,6)
  m.path(Array.from({length:56},(_,i)=>side(i/56,.021)),.004,tan,true,64,5)
  for(const q of [0,.5]){
    for(const ds of [.055,.445]){
      m.path(Array.from({length:12},(_,i)=>side(q+ds,i/11)),.0032,tan,false,15,5)
    }
    const a=side(q+.202,.904),b=side(q+.298,.904),sign=q===0?1:-1
    for(const pt of [a,b]){
      m.box(pt[0],pt[1]-.023,pt[2],.021,.088,.013,tan,.005)
      m.ball(...pt,.007,.007,.009,c.brass,0,10)
    }
    const path=[a,[a[0]+.008,.321,sign*.069],[.044,.409,sign*.052],
      [b[0]+.012,.336,sign*.054],b]
    m.path(path,.009,tan,false,26,8)
    // Hands close around the crown of the handle: only that run takes the
    // patina; the legs, anchors and the rest of the hide stay matte.
    const mid=(u,v)=>[(u[0]+v[0])*.5,(u[1]+v[1])*.5,(u[2]+v[2])*.5]
    m.path([mid(path[0],path[1]),path[2],mid(path[3],path[4])],.0096,grip,false,16,8)
  }
  m.box(.068,.192,.006,.17,.111,.028,c.pulp,.003,[0,.022,-.15])
  m.box(.069,.193,.006,.174,.114,.021,rust,.003,[0,.022,-.15])
}

function correspondence(m){
  for(const [dx,dz,a,tone,y] of [[-.031,.022,-.085,c.pulp,0],[.002,0,.132,cream,.002]]){
    m.group(dx,y,dz,a,()=>{
      m.box(0,.001,0,.212,.002,.122,tone)
      m.box(-.078,.00236,-.038,.029,.00072,.024,rust)
      for(let i=0;i<4;i++)m.box(.016,.00237,-.009+i*.008,.082-i*.011,.00074,.0019,ink)
      m.box(.088,.00235,.037,.016,.0007,.005,ink)
      if(tone===cream){
        // The reader lifted the near corner of the top sheet; the address
        // and stamp stay flat where they were written.
        m.sheet(6,6,(s,t)=>{
          const ex=(1-s)*.042,ez=(1-t)*.036
          return [.106-ex,.00212+.0034*s*s*t*t,-.061+ez]
        },cream)
      }
    })
  }
  m.group(.212,0,.031,-.67,()=>{
    m.box(0,.009,0,.044,.018,.076,c.ebony,.008,0,2)
    m.box(0,.018,0,.027,.001,.041,c.satin,.00045)
    for(let i=-1;i<=1;i++)m.box(0,.019,i*.013,.023,.002,.009,c.ink,.00078)
    m.turn(0,.002,-.052,[[.018,0],[.021,0],[.021,.003],[.018,.003],[.018,0]],c.brass,20)
    m.group(.013,0,-.066,-.77,()=>{
      m.box(0,.0025,-.028,.012,.005,.052,c.brass,.0018)
      for(let i=0;i<3;i++)m.box(.005,.0025,-.048+i*.008,.011,.005,.004,c.brass)
    })
  })
}
export function reception(m,move){
  // Braided wraps keep the fine pendant cords continuous at the entrance.
  for(const j of [-1,0,1]){
    const x=10.78+j*.604
    m.pipe([x,2.169+.118*abs(j),-18.075],[x,2.978,-18.075],.009,ink,.009,8)
  }
  m.group(12.523,.4854,-17.933,-1.041,()=>carryall(m))
  m.group(6.791,.756,-13.494,PI*.5,()=>correspondence(m))
  const x=10.795+.127*cos(.08)+.104*sin(.08),z=-18.088-.127*sin(.08)+.104*cos(.08)
  move([x,.483,z],[11.322,.436,-18.043],-.24,within(.084,.079,.084))
  move([10.795,.437,-18.088],[10.735,.436,-18.105],-.273,within(.434,.375,.279))
  dish(m,10.195,.436,-18.073,.113,c.celadon)
  for(const [x,z,h] of [[10.172,-18.097,.019],[10.217,-18.054,.017]]){
    m.turn(x,.44843,z,[[.027,0],[.032,.006],[.03,h],[.024,h+.004]],paper('ba7844'),13)
    disk(m,x,.45243+h,z,.024,paper('d29552'),13)
    for(let i=0;i<6;i++)m.ball(x+.016*cos(i),.453+h,-.017*sin(i)+z,.0029,.0012,.0024,ink,0,8)
  }
  move([11.832,.427,-12.58],[11.806,.4255,-12.622],.184,within(.219,.146,.18))
}

export function teaRoom(m,move,{position,detail,tint}){
  // Pale celadon reads against the dark timber. Keep the handle and lid.
  for(let i=0;i<position.count;i++){
    if(detail.getX(i)===5&&abs(position.getX(i)-3.086)<.211&&
      abs(position.getZ(i)+18.089)<.136&&position.getY(i)>.7169)
      tint.setXYZ(i,.526,.635,.569)
  }
  const x=3.192+.239*cos(.08)-.083*sin(.08),z=-18.055-.239*sin(.08)-.083*cos(.08)
  // The cup taken off the tray now rests on its coaster on the table.
  coaster(m,3.724,.67,-17.893,.094,'a97d53',true)
  move([x,.717,z],[3.724,.673,-17.893],0,within(.08,.074,.08))
  trace(m,3.732,.67,-18.071,.048,'764724')
  drape(m,2.615,.67,-17.628,.305,.361,.209,.043,petrol,flax,-.088)
  // Open, lacquered tea caddy. The inner lip and loose curls remain visible
  // when looking down into the tin from the near chair.
  const tin=glaze('315052')
  m.group(3.674,.67,-18.376,.286,()=>{
    m.turn(0,0,0,[[.047,0],[.059,.003],[.064,.012],[.064,.146],[.06,.149],
      [.058,.168],[.054,.168],[.054,.118]],tin,30)
    disk(m,0,.123,0,.054,c.matte)
    for(const h of [.019,.143,.164])m.turn(0,h,0,[[.058,0],[.0644,.001],[.0644,.004],[.058,.005]],c.brass,28)
    for(let i=0;i<25;i++){
      const a=2.38*i,r=.042*Math.sqrt(i/25)
      m.ball(r*sin(a),.124,r*cos(a),.009,.0033,.003,paper(i%2?'4e4c33':'2c2c19'),a+.5,8)
    }
    m.turn(-.161,0,-.115,[[.059,0],[.067,.005],[.067,.029],[.066,.032],[.061,.032],[.061,.006]],tin,28)
    disk(m,-.161,.006,-.115,.061,c.brass,28)
  })
  m.group(3.322,.67,-17.686,-.24,()=>{
    m.box(-.056,.006,0,.169,.012,.021,c.elm,.0049)
    m.sheet(11,17,(s,t)=>[.019+s*.108,.003+.018*(2*t-1)**2+.009*(2*s-1)**4,
      (.028+.013*sin(PI*s))*(t-.5)],flax)
    for(let i=0;i<9;i++)m.ball(.029+i*.012,.007+.003*cos(2*i),sin(i)*.008,.009,.0036,.003,ink,i*2.4,8)
  })
}
