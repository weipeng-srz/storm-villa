import * as T from 'three'
import { finish } from '../Scene/interiorModel.js'
import { c } from '../Scene/socialWingObjects.js'

export const {sin,cos,PI,abs,max,min}=Math
export const bell=x=>Math.exp(-x*x)
export const tau=PI*2, paper=rgb=>finish('paper',rgb,1,.18)
export const fabric=rgb=>finish('cloth',rgb,1.93,.12)
export const glaze=rgb=>finish('porcelain',rgb,1,.56)
export const cream=paper('efe5d2'), ink=paper('3a4544'), rust=paper('ac4f34')
export const flax=fabric('e0cba7'), petrol=fabric('416265')
export const within=(w,h,d)=>(x,y,z)=>abs(x)<w&&abs(z)<d&&y>-.0001&&y<h

// Handled leather. Gloss above .315 selects the hide branch and gloss in
// .335-.46 is read as local wear, so only the grip section of a handle is
// polished while the rest of the hide stays matte.
export const leather=(rgb,scale,gloss=.39)=>finish('cloth',rgb,scale,gloss)

// Centre disk, narrow rolled lip and a recessed foot. Avoid collapsed lathe
// faces on the axis by terminating profiles with a circular fan.
export function disk(m,x,y,z,r,mat,n=24,rz=r){
  const pose=new T.Matrix4().makeRotationX(-PI/2)
  pose.scale(new T.Vector3(r,rz,1)).setPosition(x,y,z)
  m.part(new T.CircleGeometry(1,n),pose,mat)
}
export function dish(m,x,y,z,r,mat=c.stoneware){
  m.turn(x,y,z,[[.42,0],[.48,0],[.52,.038],[.78,.087],[.97,.169],[1,.21],
    [.977,.231],[.923,.21],[.74,.128],[.63,.11]].map(([a,b])=>[a*r,b*r]),mat,32)
  disk(m,x,y+.11*r,z,.63*r,mat,32)
}

// Measured from the tangent of a rounded edge. Gravity straightens the
// pleats below it. Both narrow woven borders follow the same surface.
export function drape(m,x,y,z,width,reach,drop,rad,cloth,edge,skew=0,curve=0){
  const length=reach+rad*PI*.5+drop
  function point(s,t,lift=0){
    const a=s-.5
    const run=t*length+skew*a+.018*cos(s*6.51+1.02)
    const theta=min(PI*.5,max(0,(run-reach)/rad))
    const hanging=max(0,run-reach-rad*PI*.5)
    const phase=s*23.67+.85*sin(s*7.22+t*3.3)+1.24*t
    const wave=.54*sin(phase)+.26*sin(phase*1.91+1.16)+.2*cos(8*s+t*4.3)
    const pleat=.65+.23*cos(a*9+t*3)+.28*t
    const relief=.0015+(.006+width*.014)*(wave+.85)**2*pleat+lift
    const w=width*a*(.974+.045*sin(5*t+2*s))+.017*sin(3.78*t+1.2*s)
    return [x+w,y-rad+(rad+relief)*cos(theta)-hanging,
      z+(curve?Math.sqrt(curve**2-w**2)-curve:0)+min(0,run-reach)+(rad+relief)*sin(theta)+.119*hanging*hanging]
  }
  m.sheet(42,38,(s,t)=>point(1-s,t),cloth,(s,t)=>[s*width,t*length])
  for(const [begin,w] of [[.049,.011],[.912,.018],[.944,.006]]){
    m.sheet(42,2,(s,t)=>point(1-s,begin+t*w,.0014),edge,(s,t)=>[s*width,t*w*length])
  }
  for(const side of [0,1]){
    m.path(Array.from({length:32},(_,i)=>point(side,i/31)),.00155,cloth,false,38,5)
    m.path(Array.from({length:32},(_,i)=>point(i/31,side)),.00155,cloth,false,41,5)
  }
  for(let i=0;i<Math.ceil(width*76);i++){
    const p=point((i+.5)/Math.ceil(width*76),1)
    const [a,b,d]=p
    m.pipe(p,[a+.013*sin(i*2.75),b-.018-.019*m.random(),d+.012*m.random()],.0022,edge,.0012,4)
  }
}

// A cup has been set down twice. The dried side of the ring is a matte
// tannin stain (fx.x=-1 keeps the tea branch dry) interrupted by the grain;
// three drops catch the light on the still-wet side. The drops sit on the
// stone rather than sinking into it.
export function trace(m,x,y,z,r,tint){
  const dry=finish('tea',tint,1,.12,-1),wet=finish('tea',tint,1,.86)
  for(const [a,b] of [[.49,2.74],[3.26,5.71],[5.92,6.28]]){
    m.sheet(14,1,(s,t)=>{
      const theta=a+s*(b-a)
      const w=r+.0007*sin(theta*11)+(.0016+.0007*cos(5*theta))*(t-.5)
      return [x+w*sin(theta),y+.00034,z+w*cos(theta)]
    },dry)
  }
  for(const [a,d,s] of [[.32,1.32,.0048],[.52,1.44,.0021],[.29,1.68,.0027]])
    m.ball(x+sin(a)*r*d,y+.00083,z+cos(a)*r*d,s,.00082,s*.85,wet,0,8)
}

// A cork coaster: the underside rests on the table and the cup rides 3 mm
// up. The side wall is a darker cork band with a chamfered rim, the top is a
// separate inset disc dusted with cork grains, and a three-step contact
// shadow fades into the stone under the rim. A spare coaster therefore reads
// as a thick textured mat instead of a flat orange disk in the stone close-up.
export function coaster(m,x,y,z,r=.105,tint='a97d53',used=false){
  const side=finish('paper','6f5a44',1,.05)
  const top=finish('paper',tint,1,.07)
  // Contact shadow: nested rings just above the stone, fading at the rim.
  for(const [j,shade] of [[0,'4f4134'],[1,'665545'],[2,'7c6a56']]){
    const a0=r+.0015+j*.0044,a1=a0+.0044
    m.sheet(36,1,(s,t)=>{
      const a=s*tau,w=a0+t*(a1-a0)
      return [x+w*sin(a),y+.00025,z+w*cos(a)]
    },finish('paper',shade,1,.04))
  }
  // Body and chamfered rim, then an inset top disc 0.2 mm proud of the rim.
  m.turn(x,y,z,[[0,0],[r-.016,0],[r-.004,.0009],[r,.0022],[r-.0016,.0028],
    [r-.008,.0028],[0,.0028]],side,40)
  m.turn(x,y,z,[[0,.0027],[r-.010,.0027],[r-.010,.0030],[r-.012,.0030],
    [0,.0030]],top,40)
  // Cork grains: deterministic flecks instead of the random stream, so the
  // rest of the room batch keeps its geometry.
  for(let i=0;i<26;i++){
    const a=2.39996*i,rr=Math.sqrt((i+.5)/26)*(r-.016)
    const s=.0014+.0018*((i*7)%5)/4
    m.ball(x+Math.cos(a)*rr,y+.00295,z+Math.sin(a)*rr,s,.00034,s*.82,
      i%3?top:side,a,6)
  }
  if(used){
    const ring=paper('6d5238')
    m.sheet(24,1,(s,t)=>{
      const a=s*tau,w=r*.55+.0008*sin(a*9)+(.0013+.0005*cos(5*a))*(t-.5)
      return [x+w*sin(a),y+.00318,z+w*cos(a)]
    },ring)
  }
}

export function spectacles(m,x,y,z,yaw){
  m.group(x,y,z,yaw,()=>{
    const tortoise=glaze('512e20')
    for(const sign of [-1,1]){
      const oval=[]
      for(let i=0;i<22;i++){
        const a=tau*i/22
        oval.push([sign*(.034+.026*cos(a)),.0029+.0014*cos(a),.02*sin(a)-.0021*cos(2*a)])
      }
      m.path(oval,.00199,tortoise,true,26,6)
      const t=sign*.064,h=.0077+(sign+1)*.0022
      m.path([[sign*.059,.0043,0],[sign*.066,.0047,0],[t,h,.003],[sign*.031,h,.003],
        [-sign*.019,h,.006],[-sign*.037,h,.016]],.00146,c.brass,false,15,6)
      m.path([[-sign*.031,h,.012],[-sign*.047,h,.019],[-sign*.057,h-.002,.018]],.00236,tortoise,false,8,6)
      m.ball(sign*.063,.0045,.0004,.0029,.0026,.0029,c.brass,0,8)
    }
    m.path([[-.01,.002,-.006],[0,.004,-.011],[.01,.002,-.006]],.0016,c.brass,false,7,6)
  })
}
