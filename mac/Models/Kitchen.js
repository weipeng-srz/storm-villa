// Ground-floor rooms use their own local Z origins. Refit only the props
// in the two existing room batches so lights and room transforms stay put.
import * as T from 'three'
import { Joinery, finish, kind } from '../Scene/interiorModel.js'
import { c, PI } from '../Scene/socialWingObjects.js'
import { suites } from '../Scene/plan.js'

const tau=2*PI, {sin,cos,abs,sqrt,pow}=Math
const island=.933, board=.977, table=.758, cx=18.232
// Family-2 finishes carry one spare parameter, detail.z -> fx.x. Emitter
// code 6 reads it as intensity, and other finishes use the same slot for
// their own material value (e.g. cloth weave fineness). The two breakfast
// scenes have no emitters, so code 21 (bread crust) reads it as flour
// coverage in 0..1. `food`'s fourth argument names that value and stores it
// in finish()'s intensity slot; the emitter meaning is left untouched.
const crustFlour=1, cutFlour=.28, crumbFlour=.16
const food=(id,rgb,gloss=.2,flour=0)=>({...finish('porcelain',rgb,1,gloss,flour),id})
const crust=food(21,'b36a32',.2,crustFlour),crumb=food(22,'efd6a2')
const crustCrumb=food(21,'b36a32',.2,crumbFlour)
const clay=food(25,'ddd5bd',.52),mist=food(25,'97aca5',.59),teal=food(25,'446867',.63)
const flax=finish('cloth','d7c8aa',1.56,.14),indigo=finish('cloth','486464',1.64,.12)
const jam=finish('tea','7a2630',1,.48)
const coffee=finish('tea','4e2919',1,.48),crema=finish('tea','bc8145',1,.23)

// Keep complete items together. No triangle may straddle two selections.
// Replace the selected vertices too, to avoid shipping unused old meshes.
function refit(room,select,build){
  const {attributes:a,index}=room.geometry,p=a.position
  const map=new Int32Array(p.count),ids=new Array(p.count),indices=[]
  let count=0
  for(let i=0;i<p.count;i++){
    const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
    const id=select(x,y,z,a.detail.getX(i))
    ids[i]=id
    if(id===false)continue
    map[i]=count++
    if(id){
      const [u,v,dx,dz,yaw,tone=1]=id
      const C=cos(yaw),S=sin(yaw),nx=a.normal.getX(i),nz=a.normal.getZ(i)
      p.setXYZ(i,u+dx+C*(x-u)+S*(z-v),y,v+dz+C*(z-v)-S*(x-u))
      a.normal.setXYZ(i,C*nx+S*nz,a.normal.getY(i),C*nz-S*nx)
      if(a.detail.getX(i)===kind.cloth){
        a.tint.setXYZ(i,a.tint.getX(i)*tone,a.tint.getY(i)*tone,a.tint.getZ(i)*tone)
      }
    }
  }
  for(let i=0;i<index.count;i+=3){
    const j=index.getX(i),k=index.getX(i+1),l=index.getX(i+2)
    if(ids[j]!==ids[k]||ids[j]!==ids[l])throw Error(room.name+' split prop at '+p.getX(j)+', '+p.getY(j)+', '+p.getZ(j))
    if(ids[j]!==false)indices.push(map[j],map[k],map[l])
  }
  const m=new Joinery()
  build(m)
  const extra=m.build(),out=new T.BufferGeometry()
  for(const [key,attr] of Object.entries(a)){
    const next=extra.attributes[key],n=attr.itemSize
    const dst=new T.BufferAttribute(new Float32Array((count+next.count)*n),n)
    for(let i=0;i<p.count;i++)if(ids[i]!==false)dst.copyAt(map[i],attr,i)
    dst.array.set(next.array,count*n)
    out.setAttribute(key,dst)
  }
  for(const i of extra.index.array)indices.push(count+i)
  out.setIndex(indices)
  out.computeBoundingBox()
  out.computeBoundingSphere()
  room.geometry=out
}

// Changes in seat position and yaw stay inside the occupied strips in plan.js.
const stools=[
  [19.501,-1.112,.009,-.004,.258,.91],
  [19.501,-.255,-.011,-.101,-.082,1.02],
  [19.501,.602,.011,.107,-.306,.945]
]
const jars=[[18.970,-3.221,.017,-.031,.13],[19.096,-3.221,.009,.072,-.47],[19.222,-3.221,.035,.034,.01]]
const chairs=[
  [17.123,-.979,.011,-.071,.193,.97],[17.123,0,-.004,.099,-.104,.87],[17.123,.979,.011,.026,.033,1.018],
  [19.421,-.979,-.017,-.027,.143,.93],[19.421,0,.021,-.065,-.208,1.015],[19.421,.979,-.046,.088,.085,.958],
  [cx,-2.064,.042,.037,.173],[cx,2.064,-.063,.053,-.131,.91]
]
function kitchenProp(x,y,z,type){
  if(y<.849&&x>19.18&&x<19.84&&z> -1.43&&z<.99)return stools[Math.round((z+.255)/.857)+1]
  if(y>.9158&&y<1.17&&x>18.91&&x<19.29&&abs(z+3.221)<.065)return jars[Math.round((x-18.97)/.126)]
  if(y>.934&&y<1.28&&x>18.18&&x<18.79){
    if(z>.089&&z<.581)return false // old pyramid and bowl
    if(z>-.71&&z<-.19&&type===kind.cloth)return false
  }
}
function diningProp(x,y,z,type){
  if(y<.015||y>.909||type===kind.rug)return
  for(const seat of chairs)if(abs(x-seat[0])<.324&&abs(z-seat[1])<.324)return seat
  if(y<.7585)return
  if(abs(abs(x-cx)-.501)<.208&&abs(z-.977*Math.round(z/.977))<.269&&abs(z)<1.32)return false
  if(abs(x-cx)<.261&&abs(abs(z)-1.381)<.205)return false
}

export function kitchen(scene,U){
  refit(scene.getObjectByName(suites[3].name),kitchenProp,breakfast)
  refit(scene.getObjectByName(suites[4].name),diningProp,breakfastTable)
}

// A cut bâtard. The same cross section drives the crust, the edge of the
// exposed crumb and the loose slices. The bottom flattens on the hot stone.
const heel=.196,cut=.058
function profile(a,z){
  const q=sqrt(Math.max(0,1-(z/heel)**2))
  const r=q*(1+.017*sin(3*a+41*z)+.011*cos(7*a-17*z)+.009*sin(13*a+61*z))
  const x=-.117*sin(a)*r+.004*sin(z*18)
  const h=.063+.086*cos(a)*r-.019*sin(a)**2*r
  const y=h<.004?Math.max(0,h+.0008):h
  return [x,y,z]
}
const bell=x=>Math.exp(-x*x)
function dough(a,z){
  const [x,y]=profile(a,z)
  let split=0,lip=0
  if(abs(a)<1.6){
    for(const [centre,skew,width] of [[-.115,.32,.014],[-.051,.47,.016],[.013,.39,.012]]){
      const t=(z-centre-x*skew+.0024*cos(95*x)+.0012*sin(231*x))/width
      const tip=bell((x/.079)**3)*Math.min(1,(cut-z)/.009)
      split+=bell(t)*tip
      lip+=bell((t+.99)*2.39)*tip
    }
  }
  return {x,y:y+.011*lip-.012*split,split,lip}
}
function loaf(m){
  const cols=72,rows=96,start=m.xyz.length/3
  const at=v=>-heel*cos(v*Math.acos(-cut/heel))
  m.sheet(cols,rows,(u,v)=>{
    const z=at(v),{x,y}=dough((u-.5)*tau,z)
    return [x,y,z]
  },crust,(u,v)=>[(u-.5)*.64,at(v)])
  for(let i=start;i<m.xyz.length/3;i++){
    const a=((i-start)%(cols+1)/cols-.5)*tau,z=at(Math.floor((i-start)/(cols+1))/rows)
    const {y,split,lip}=dough(a,z)
    const bake=.77+.19*bell((y-.084)*24)+.06*sin(a*5+34*z)-.27*lip
    for(let k=0;k<3;k++)m.tint[i*3+k]=crust.rgb[k]*bake+split*[.29,.34,.26][k]
    // Flour settles on the raised top crust, is scraped away in the opened
    // scores, and the bottom that sat on the hot stone stays bare.
    m.detail[i*3+2]=crustFlour*Math.max(0,cos(a))*(1-.94*split)
  }
  cutFace(m,cut,1)
}

// Open cells are real cavities. Triangulate the porous face once and join
// each lip to an uneven, darker floor several millimetres behind the cut.
function cutFace(m,z,seed){
  const outline=Array.from({length:72},(_,j)=>{
    const [x,y]=profile((j/72-.5)*tau,z)
    return new T.Vector2(x,y)
  })
  const edge=(j,t)=>{
    const v=outline[j%72]
    const width=t*(.9+.13*cos(117*v.x)+.23*sin(373*v.y+93*v.x))
    return [v.x*(1-.033*width),v.y*(1-.051*width)+.0032*width,z]
  }
  const band=m.xyz.length/3
  m.sheet(72,2,(u,t)=>edge(Math.round(u*72),t),food(21,'ac632c',.2,cutFlour),(u,t)=>[u*.64,z+t*.003])
  for(let i=band;i<m.xyz.length/3;i++){
    const q=i-band,a=((q%73)/72-.5)*tau,t=Math.floor(q/73)/2
    // The outer rim is the floured skin; the torn lip just inside the cut
    // only carries what the knife dragged through.
    m.detail[i*3+2]=Math.max(0,cos(a))*((1-t)*crustFlour+t*cutFlour)
    if(t===1){
      m.tint[i*3]=.859;m.tint[i*3+1]=.618;m.tint[i*3+2]=.347
    }
  }
  const rim=outline.map((_,j)=>new T.Vector2(...edge(j,1)))
  const cavities=[],centres=[]
  for(let trial=0;trial<150&&centres.length<43;trial++){
    const x=(m.random()-.5)*.195,y=.014+m.random()*.11
    const r=.0016+.009*(m.random()**3),ry=r*(.47+m.random()*.46)
    if((x/.104)**2+((y-.057)/.069)**2>.88-5*r)continue
    if(centres.some(([u,v,d])=>Math.hypot(u-x,v-y)<r+d+.002))continue
    centres.push([x,y,r])
    const n=r>.005?9:6
    cavities.push(Array.from({length:n},(_,i)=>{
      const a=tau*i/n,b=.73+.33*m.random()
      return new T.Vector2(x+r*cos(a)*b,y+ry*sin(a)*b+.26*r*cos(a))
    }))
  }
  const face=T.ShapeUtils.triangulateShape(rim,cavities).flat()
  const flat=[...rim,...cavities.flat()]
  const start=m.xyz.length/3
  const vertex=(x,y,depth,shade)=>{
    const p=new T.Vector3(x,y,z-depth).applyMatrix4(m.frame)
    const normal=new T.Vector3(0,0,1).transformDirection(m.frame)
    m.xyz.push(...p)
    m.norm.push(...normal)
    m.uv.push(x+seed*.137,y+seed*.077)
    m.tint.push(...crumb.rgb.map(c=>c*shade))
    m.detail.push(crumb.id,crumb.gloss,0)
  }
  for(const p of flat)vertex(p.x,p.y,0,1)
  for(const i of face)m.indices.push(start+i)
  let first=start+rim.length
  cavities.forEach((hole,i)=>{
    const [x,y,r]=centres[i],end=m.xyz.length/3
    vertex(x+.12*r,y-.06*r,.8*r,.245)
    for(const p of hole)vertex(x*.27+p.x*.73,y*.31+p.y*.69,.52*r,.37+.1*m.random())
    for(let j=0;j<hole.length;j++){
      const k=(j+1)%hole.length,a=first+j,b=first+k,c=end+j+1,d=end+k+1
      m.indices.push(a,b,d,a,d,c,c,d,end)
    }
    first+=hole.length
  })
}
function slice(m,x,y,z,yaw,seed){
  const end=.061+.021*seed,h=.019
  m.group(x,y-end+h,z,[-PI/2,yaw,0],()=>{
    const start=m.xyz.length/3
    m.sheet(72,2,(u,v)=>profile((u-.5)*tau,end-h+h*v),crust,(u,v)=>[u*.64,h*v])
    for(let i=start;i<m.xyz.length/3;i++){
      const a=((i-start)%73/72-.5)*tau
      // A slice keeps the top-weighted flour of the loaf it came from.
      m.detail[i*3+2]=crustFlour*Math.max(0,cos(a))
    }
    cutFace(m,end,seed+1)
    m.sheet(72,1,(u,t)=>{
      const [x,y]=profile((.5-u)*tau,end-h)
      return [x*t,.062+(y-.062)*t,end-h]
    },crumb,(u,v)=>[u*.16,v*.14])
  })
}
function crumbs(m,x,y,z,w,d,n){
  for(let j=0;j<n;j++){
    const r=.00081+.0031*m.random()**2
    const a=x+(m.random()-.5)*w,b=z+(m.random()-.5)*d
    m.ball(a,y+r*.4,b,r,r*.66,r*1.27,j%3?crumb:crustCrumb,[.12,m.random()*PI,.17],6)
  }
}
function breadBoard(m){
  m.group(18.321,board,-.477,.138,()=>{
    m.group(-.037,0,-.082,.558,()=>loaf(m))
    slice(m,-.023,0,.211,.179,0)
    slice(m,.044,.019,.263,-.493,1)
    crumbs(m,.119,0,-.042,.146,.135,37)
    crumbs(m,-.154,0,.165,.086,.235,21)
    crumbs(m,.049,0,.307,.241,.037,16)
  })
}

// Rind coordinates are in metres. A dimple under the calyx, asymmetric
// lobes, a pointed blossom end and slightly different axes break the sphere.
const orange='db812e',lime='8d9d46',lemon='dfbc42',pith=finish('paper','f0e3b2',1,.18)
function rind(m,r,h,tint,seed,half=false){
  const peel=food(23,tint),start=m.norm.length,rows=half?9:18
  const lemonShape=tint===lemon
  m.sheet(32,rows,(u,v)=>{
    const a=tau*u,b=PI*(v*(half?.5:1)-.5)
    const t=sin(b),s=cos(b)
    const wobble=half?Math.min(1,abs(t)*2.4):1
    const radius=r*s*(1+wobble*(.029*cos(3*a+seed)*s+.013*sin(a*5-seed+t)+.005*cos(9*a-1.4*t)))
    const dimple=.132*bell(s*4.3)
    const y=h*t*(1-(lemonShape&&t<0?-.56:1)*dimple)
    return [sin(a)*radius+.04*r*t*t,y,cos(a)*radius*(1+wobble*(.024*t-.042))]
  },peel,(u,v)=>[u*tau*r+seed*.157,v*h*PI*(half?.5:1)])
  for(let j=0;j<=rows;j++){
    const a=start+99*j,b=a+96
    if(!j||(!half&&j===rows)){
      const n=new T.Vector3(0,j?1:-1,0).transformDirection(m.frame)
      for(let i=a;i<=b;i+=3)n.toArray(m.norm,i)
    }else{
      const n=new T.Vector3().fromArray(m.norm,a).add(new T.Vector3().fromArray(m.norm,b)).normalize()
      n.toArray(m.norm,a);n.toArray(m.norm,b)
    }
  }
  if(half)return
  m.pipe([.04*r,h*.84,0],[.06*r,h*1.06,.003],.0023,c.wenge,.0015,7)
  for(let j=0;j<5;j++)m.group(.04*r,h*.866,0,tau*j/5,()=>{
    m.sheet(2,3,(u,v)=>[(u-.5)*.006*(1-v*v),.0025*v+.0007*sin(PI*u),.008*v],c.green)
  })
}
function citrusLeaf(m,r,h,l,yaw){
  m.group(.06*r,h*1.038,.003,yaw,()=>{
    const at=(u,v)=>{
      const width=l*.22*pow(sin(PI*v),.77)
      return [l*v,.019*sin(v*PI)-l*.39*v*v-width*abs(u-.5)*.7,.021*v*v+width*(2*u-1)]
    }
    m.sheet(6,10,at,c.green)
    m.path([0,.24,.57,.88].map(v=>at(.5,v)),.00059,c.newLeaf,false,10,4)
  })
}
function citrusCut(m,r){
  const segments=9
  m.turn(0,0,0,[[r,0],[.962*r,.0007],[.874*r,.0009],[0,.0007]],pith,48)
  for(let j=0;j<segments;j++){
    const start=j/segments*tau,span=tau/segments
    const vesicles=food(24,j%3?'edc04a':'eeb738')
    m.sheet(7,5,(u,v)=>{
      const a=start+span*(.037+u*.922)
      const polar=r*(.128+v*(.709+.024*sin(a*5))+.039*sin(PI*u))
      return [polar*cos(a),.00096+.0015*sin(v*PI)*sin(PI*u),polar*sin(a)]
    },vesicles,(u,v)=>[u*.02+j*.044,v*.032])
  }
  m.turn(0,0,0,[[.005,.001],[.004,.0016],[0,.0012]],pith,12)
  for(const a of [1.07,4.56])m.ball(r*.44*cos(a),.0021,r*.44*sin(a),.003,.001,.0016,pith,-a,8)
}
function onSurface(m,x,y,z,rotation,make){
  const start=m.xyz.length
  m.group(x,0,z,rotation,make)
  let lo=Infinity
  for(let i=start+1;i<m.xyz.length;i+=3)lo=Math.min(lo,m.xyz[i])
  for(let i=start+1;i<m.xyz.length;i+=3)m.xyz[i]+=m.frame.elements[13]+y-lo
}
function citrusHalf(m,x,y,z,rot){
  onSurface(m,x,y,z,[.21,rot,-.573],()=>{
    rind(m,.043,.051,lemon,2,true)
    citrusCut(m,.043)
  })
}
function fruitBowl(m){
  m.group(18.429,island,.366,0,()=>{
    m.turn(0,0,0,[[0,.004],[.069,.004],[.072,0],[.079,0],[.081,.006],[.128,.019],[.163,.04],
      [.185,.065],[.193,.082],[.189,.085],[.184,.083],[.177,.066],[.156,.045],[.123,.027],[.074,.013],[0,.012]],teal,48)
    const fruit=[
      [.004,.061,.003,.049,.049,orange,-.34,.21],
      [.103,.073,.014,.046,.044,'c35926',.27,.46],
      [.048,.077,.096,.043,.054,lemon,.83,.71],
      [-.043,.066,.084,.039,.042,lime,-.66,.64],
      [-.092,.071,-.006,.046,.048,'e19636',.17,-.21],
      [-.034,.072,-.098,.044,.043,orange,.99,-.27],
      [.064,.073,-.08,.046,.048,'b1a535',.41,.22],
      [.061,.147,.038,.046,.046,'e58a2f',.34,-.46],
      [-.042,.138,.032,.045,.053,lemon,.18,1.04],
      [.009,.142,-.06,.045,.041,lime,-.71,.13]
    ]
    fruit.forEach(([x,y,z,r,h,tint,pitch,roll],j)=>m.group(x,y,z,[pitch,j*2.18,roll],()=>{
      rind(m,r,h,tint,j+1)
      if(j===7||j===8||j===4)citrusLeaf(m,r,h,.093,.44-j*.61)
      if(j===7)citrusLeaf(m,r,h,.058,2.406)
    }))
  })
  citrusHalf(m,18.686,island,.378,.19)
  onSurface(m,18.645,island,.518,[.21,1.31,1.37],()=>{
    rind(m,.035,.041,lime,11)
    citrusLeaf(m,.035,.041,.064,-1.74)
  })
}

// The tea towel runs over the radiused lip of the island. The two yarn
// stripes and rolled side hems use the same fold profile as the linen.
function towel(m){
  // The island top slab is .933 high with a .012 radius on its east edge,
  // centred at (19.053, .921). The cloth wraps that corner 3 mm outside,
  // rests on the top, and only folds upward from there.
  const lipX=19.053, lipY=island-.012
  const at=(u,v)=>{
    const ripple=.011*(sin(u*18+.62*v)+.37*cos(43*u+v*5)+.16*sin(89*u))
    const fold=Math.max(0,ripple)
    const drop=.246+.064*(u-.5)
    const top=lipX
    const z=-.788+(u-.5)*.292+.018*sin(v*3.7)+.01*v
    if(v<.5)return [top+(v-.5)*(.534+.091*u),island+.003+fold*.68,z]
    if(v<.58){
      const a=(v-.5)/.08*PI/2,r=.015+fold*.68
      return [top+r*sin(a),lipY+r*cos(a),z]
    }
    const t=(v-.58)/.42
    return [top+.015+fold*(.68+t*.4)+.025*t,lipY-t*drop,z+.021*t*t*sin(6*u)]
  }
  for(const [a,b,n,mat] of [[0,.047,3,flax],[.047,.075,2,indigo],[.075,.092,2,flax],[.092,.18,4,indigo],[.18,1,35,flax]]){
    m.sheet(n,50,(u,v)=>at(a+(b-a)*u,v),mat,(u,v)=>[(a+(b-a)*u)*.302,v*.591])
  }
  for(const u of [0,1])m.path(Array.from({length:51},(_,i)=>at(u,i/50)),.00164,flax,false,52,5)
  m.path(Array.from({length:42},(_,i)=>at(i/41,1)),.00163,flax,false,44,5)
}

// A low ring of dried coffee stays above the remaining drink. The fresh
// meniscus carries a broken crescent of crema along one side.
function arc(m,x,y,z,r,start,end,width,mat){
  m.sheet(27,1,(u,v)=>{
    const a=start+(end-start)*u,d=r-width*v*(.71+.29*cos(a*11))*sin(PI*u)
    return [x+cos(a)*d,y,z+sin(a)*d]
  },mat)
}
function mug(m,x,y,z,yaw,mat,level){
  m.group(x,y,z,yaw,()=>{
    m.turn(0,0,0,[[0,.003],[.027,.003],[.028,0],[.032,0],[.033,.004],[.037,.01],
      [.041,.069],[.041,.091],[.04,.094],[.037,.094],[.036,.092],[.036,.013],[.032,.01],[0,.01]],mat,36)
    m.path([[.039,.077,0],[.061,.08,0],[.073,.064,0],[.068,.042,0],[.038,.023,0]],.0063,mat,false,19,8)
    m.turn(0,level,0,[[.036,.0015],[.034,0],[0,0]],coffee,32)
    arc(m,0,level+.00031,0,.034,1.69,5.86,.0051,crema)
    arc(m,0,level+.00032,0,.034,.31,1.27,.0026,crema)
    m.sheet(35,1,(u,v)=>{
      const a=u*5.38+.43
      return [.0357*cos(a),level+.019+.0006*sin(a*9)+v*.0014,.0357*sin(a)]
    },finish('porcelain','986c49',1,.16))
  })
}
function spoon(m,x,y,z,yaw){
  m.group(x,y,z,yaw,()=>{
    m.turn(0,0,.056,[[0,0],[.008,.0015],[.013,.005],[.015,.009],[.014,.01],[.009,.004],[0,.002]],c.ice,20,1,1.42)
    m.path([[0,.007,.04],[0,.008,.02],[0,.005,-.023],[0,.0031,-.072]],.0028,c.ice,false,10,8)
    m.ball(0,.0027,-.067,.0057,.0024,.017,c.ice,0,12)
  })
}
function dish(m,x,y,z,r,mat){
  const foot=finish('porcelain','b59877',1,.11)
  m.turn(x,y,z,[[.052,0],[.057,0],[.058,.004],[.051,.004],[.052,0]],foot,36)
  m.turn(x,y,z,[[0,.003],[.061,.003],[r*.709,.006],[r*.87,.011],[r*.98,.023],[r,.024],
    [r,.027],[r*.98,.029],[r*.95,.028],[r*.86,.018],[r*.703,.011],[0,.011]],mat,48)
}
function napkin(m,x,y,z,yaw,mat){
  m.group(x,y,z,yaw,()=>{
    const fold=(u,v)=>{
      const width=.098+.038*sin(v*5.6+.17)
      const crease=.88*sin(u*17+v*2.1)+.18*sin(34*u-3*v)+.22*cos(u*19-11*v)
      return [(u-.5)*width+.013*sin(v*5),.0013+(.005+.01*sin(v*PI))*Math.max(.019,1+crease)*sin(PI*u),
        (v-.5)*.27+.019*cos(4*u+v*2)]
    }
    m.sheet(28,15,fold,mat,(u,v)=>[u*.19,v*.414])
    for(const v of [0,1])m.path(Array.from({length:29},(_,i)=>fold(i/28,v)),.00121,mat,false,27,4)
  })
}
function placemat(m,mat){
  const point=(u,v)=>{
    const x=(u-.5)*.566,z=(v-.5)*.387
    const lift=Math.pow(2*Math.max(abs(u-.5),abs(v-.5)),14)
    return [x,.002+lift*(.001+.001*sin(u*24+v*16)),z]
  }
  m.sheet(24,14,point,mat,(u,v)=>[u*.565,v*.386])
  for(const u of [0,1])m.path(Array.from({length:15},(_,j)=>point(u,j/14)),.00153,c.umber,false,14,4)
}
function breakfast(m){
  breadBoard(m)
  fruitBowl(m)
  towel(m)
  mug(m,18.834,island,-.201,-1.03,teal,.054)
  arc(m,18.886,island+.00036,-.102,.034,-.41,4.58,.0033,crema)
  spoon(m,18.763,island,-.174,-.17)
}
function preserves(m){
  m.turn(0,0,0,[[0,0],[.039,0],[.043,.009],[.043,.071],[.036,.076],[.036,.089],
    [.039,.091],[.038,.095],[.033,.095],[.033,.059],[0,.057]],mist,29)
  m.turn(0,.07,0,[[.033,.001],[.027,.002],[0,0]],jam,26)
  m.group(.002,.037,0,[.38,.519,-.064],()=>{
    m.pipe([0,0,0],[0,.148,0],.0034,c.ice,.003,8)
    m.ball(0,.138,0,.0064,.024,.0032,c.ice,0,10)
  })
  m.turn(-.071,0,.052,[[.034,0],[.04,.002],[.039,.009],[.031,.013],[.011,.014],[.009,.024],[0,.024]],mist,27)
}
function smear(m,x,y,z,yaw,w,d,h){
  m.group(x,y,z,yaw,()=>{
    m.sheet(30,4,(u,v)=>{
      const a=tau*u
      const r=(1+.13*cos(5*a)+.068*sin(9*a)+.09*sin(13*a))*v
      return [r*w*cos(a),h*(1-v**4)*(.75+.22*sin(a*7)*v),r*d*sin(a)+.24*d*cos(2*a)*v]
    },jam)
  })
}
function breakfastTable(m){
  m.group(cx+.445,table,-.478,-PI/2+.095,()=>{
    placemat(m,c.moss)
    dish(m,-.018,.002,.014,.141,clay)
    mug(m,.204,.002,.079,.228,mist,.027)
    spoon(m,.163,.002,-.052,.218)
    napkin(m,-.221,.002,-.024,-.247,flax)
    smear(m,.013,.01322,.063,.31,.041,.009,.00083)
    smear(m,.045,.01323,.044,.66,.019,.0019,.00049)
    crumbs(m,.012,.013,-.009,.095,.109,36)
    crumbs(m,.019,.013,.071,.058,.028,12)
    m.group(-.065,.013,-.024,0,()=>{
      m.turn(0,0,0,[[0,.001],[.024,0],[.035,.001],[.038,.005],[.038,.006]],food(23,lemon),31)
      m.group(0,.006,0,0,()=>citrusCut(m,.038))
    })
  })
  m.group(cx-.448,table,.487,PI/2-.154,()=>{
    placemat(m,flax)
    dish(m,.021,.002,-.017,.144,teal)
    mug(m,-.213,.002,-.021,PI+.52,clay,.063)
    napkin(m,.213,.002,.019,.079,indigo)
    m.group(.012,.013,.036,-.27,()=>{
      m.frame.scale(new T.Vector3(.694,.874,.694))
      slice(m,0,0,0,.08,1)
      smear(m,.002,.01909,-.051,-.156,.062,.032,.0044)
      smear(m,.018,.01912,-.081,-.39,.026,.009,.0019)
    })
    crumbs(m,-.019,.013,-.078,.094,.041,12)
    spoon(m,-.139,.002,.063,-.101)
  })
  m.group(cx+.023,table,-.752,.26,()=>preserves(m))
  m.group(cx-.071,table,-1.238,.38,()=>{
    dish(m,0,0,0,.148,mist)
    dish(m,.009,.011,.004,.134,clay)
    dish(m,-.009,.022,.002,.107,clay)
    citrusHalf(m,.009,.033,0,1.01)
  })
  m.group(cx+.137,table,1.049,.678,()=>{
    m.turn(0,0,0,[[0,0],[.051,0],[.066,.009],[.079,.078],[.073,.126],[.05,.163],
      [.052,.212],[.061,.227],[.055,.229],[.044,.216],[.044,.157],[0,.118]],mist,36)
    m.path([[.052,.194,0],[.104,.194,0],[.118,.154,0],[.091,.104,0],[.069,.092,0]],.008,mist,false,22,8)
    m.turn(0,.155,0,[[0,0],[.046,0]],c.stoneware,24)
    mug(m,.206,0,.019,-.59,clay,.06)
  })
}
