import { leaf, TAU, clamp, randSource, plantKey, stalk, oval } from './floraMesh.js'

const {sin,cos,PI,abs,pow}=Math
const spiral=2.399963
// The fourth component is the deflection inherited at the attachment.
export function arch(p,a,reach,rise,bow,flex,turn=0){
  const x=cos(a),z=sin(a)
  return t=>[p[0]+x*reach*t-z*turn*t*t,p[1]+t*(rise+4*bow*(1-t)),
    p[2]+z*reach*t+x*turn*t*t,p[3]+flex*t*t]
}

export class Plant{
  constructor(bed,x,y,z,h){
    this.b=bed
    this.p=[x,y,z,0]
    this.h=h
    this.rng=randSource(plantKey(x,y,z))
    this.offset=this.rng()*TAU
    this.tint=this.rng()
    bed.root(x,y,z,h)
  }
  r(low,high){return low+(high-low)*this.rng()}
  seed(){return clamp(this.tint+this.r(-.27,.27))}

  // A leaf has two independently twisted halves, a keel and a rolled margin.
  // A developing leaf is rolled around the midrib, senescent ones sag.
  blade(p,a,length,rise,bow,width,k,age,detail=1){
    const b=this.b,seed=this.seed()
    const fan=k===leaf.frond,thin=k===leaf.grass||k===leaf.pinna
    const old=clamp((age-.71)*3.45),curled=clamp(1-age*5.6)
    const curl=curled*this.r(.68,1.)+old*.36
    const c=cos(a),s=sin(a),twist=this.r(-.53,.53),flip=this.rng()<.5?-1:1
    const span=Math.hypot(length,rise)
    const turn=this.r(-.22,.22)*length
    const stiff=fan?.178:thin?.133:.104
    const axis=arch(p,a,length,rise-old*span*.15,bow,stiff*span,turn)
    const amp=span*(thin?.051:.024)
    const broad=k===leaf.banana||k===leaf.glossy||k===leaf.split||k===leaf.lance
    const solid=broad&&detail>0&&width>.171&&span>.51
    const thickness=solid?(.00036+.00054*clamp(width))*(1.06-.29*curled):0
    const n=solid?(detail>1?8:6):fan?6:thin||detail<1?2:4
    const m=solid?(detail>1?13:9):fan?11:thin?4:detail<1?5:detail>1?9:6
    // Build the lamina's mid-surface once per parameter, then offset the
    // front/back/rim along the true local normal. The old code offset the
    // thickness along the midrib plane's normal; where roll/twist tilted the
    // blade away from that plane the back shell poked through the front and
    // the two thin skins crossed in whole grid cells (the rectangular dark
    // grid in near broadleaves). The mid-surface and attributes are identical.
    const surface=(fraction,t)=>{
      // Concentrate two extra rings close to the ridge of the midrib.
      const a=fraction*2-1
      const u=solid?.5+.5*a*(.057+.943*abs(a)**1.37):fraction
      const v=2*u-1,side=abs(v)
      let w=width*.5
      if(k>leaf.glossy||solid){
        const shape=sin(t*PI)
        if(k===leaf.split)w*=.02+pow(shape,.475)*(1.34-.84*t)
        else if(k===leaf.banana)w*=.014+pow(shape,.512)*(.771+.392*t)
        else if(k===leaf.grass||k===leaf.pinna)w*=.013+pow(1-t,.591)
        else w*=.017+pow(shape,.72)*(.75+.58*t)
      }
      const [x,y,z,bend]=axis(t)
      const f=clamp(t*6)
      const roll=curl*(.16+.84*t)
      const flap=twist*sin(t*3.64+seed+1.)+flip*roll*.37
      const ripple=sin(t*(16.-4*seed)+u*4+seed*76.)
      const turnIn=solid?w*roll*.087*side**4:0
      const lateral=v*(w*(1-roll*.73*side)-turnIn)
      const sweep=w*side*(.152*sin(t*6.4)+.053*ripple)
      const fold=fan?-.55:thin?-.15:-.24-.14*old
      const lift=w*f*(side*(fold+.097*ripple+roll*.86)+flap*v+.067*side*side)+turnIn
      const ao=.44+.34*clamp(t*2.4)+.12*(1-age)+.065*side
      const rib=solid?.027*w*Math.exp(-side*47.)*(1.31-t):0
      const slope=rise-old*span*.15+bow*4*(1-2*t)
      const inv=1/Math.max(.001,Math.sqrt(slope*slope+length*length))
      const d=rib*inv
      const forward=sweep-d*slope
      return {p:[x+c*forward-s*lateral,y+lift+d*length,z+s*forward+c*lateral],
        u,t,side,ao,bend,slope,inv,flutter:amp*(.19+.81*side)*t*t,
        path:[-slope*c*inv,length*inv,-slope*s*inv]}
    }
    const eps=.0016
    b.lamina(n,m,thickness,(fraction,t,depth,layer)=>{
      const base=surface(fraction,t),q=base.p,path=base.path
      let n=path
      if(depth!==0){
        const fu0=Math.max(0,fraction-eps),fu1=Math.min(1,fraction+eps)
        const ft0=Math.max(0,t-eps),ft1=Math.min(1,t+eps)
        const du=[surface(fu1,t).p,surface(fu0,t).p]
        const dt=[surface(fraction,ft1).p,surface(fraction,ft0).p]
        let nx=(du[0][1]-du[1][1])*(dt[0][2]-dt[1][2])-(du[0][2]-du[1][2])*(dt[0][1]-dt[1][1])
        let ny=(du[0][2]-du[1][2])*(dt[0][0]-dt[1][0])-(du[0][0]-du[1][0])*(dt[0][2]-dt[1][2])
        let nz=(du[0][0]-du[1][0])*(dt[0][1]-dt[1][1])-(du[0][1]-du[1][1])*(dt[0][0]-dt[1][0])
        const nl=Math.hypot(nx,ny,nz)
        if(nl>1e-12){
          nx/=nl;ny/=nl;nz/=nl
          if(nx*path[0]+ny*path[1]+nz*path[2]<0){nx=-nx;ny=-ny;nz=-nz}
          n=[nx,ny,nz]
        }
      }
      b.point(q[0]+depth*n[0],q[1]+depth*n[1],q[2]+depth*n[2],
        base.u,t,k,seed,age,base.ao,base.bend,base.flutter,layer)
    })
  }

  tuft(k,n,spread=.82,detail=1){
    const h=this.h,p=this.p
    const sword=k===leaf.blade||k===leaf.grass
    const broad=k===leaf.banana||k===leaf.split
    const stem=broad&&h>.85&&detail>0
    if(stem)stalk(this.b,arch(p,this.offset,.019*h,h*.3,0,.009*h),leaf.stem,
      this.tint,.58,t=>h*(.035-.013*t),6,3,.54)
    for(let i=0;i<n;i++){
      const f=(i+this.rng()*.6)/n
      const age=clamp(.916-.873*f+this.r(-.073,.084))
      const a=this.offset+spiral*i+this.r(-.31,.31)
      const size=h*this.r(.73,1.19)
      const width=size*(sword?(k===leaf.grass?.039:.118):broad?.405:k===leaf.lance?.201:.306)*this.r(.76,1.21)
      const base=stem?size*(.15+.08*f):0
      const reach=spread*size*(1.-.62*f)*(sword?.79:1.)
      const rise=size*(.133+.88*f+this.r(-.072,.096))+(sword?.144*h:0)
      let start=p
      if(stem){
        const petiole=arch(p,a,.24*reach,base+.113*rise,.012*h,.016*h)
        stalk(this.b,petiole,leaf.stem,this.seed(),age,t=>size*(.011-.006*t),4,2,.49)
        start=petiole(1)
      }
      this.blade(start,a,reach*(stem?.82:1.),rise-(stem?.12*rise:0),
        size*this.r(.156,.293),width,k,age,detail)
    }
    return this
  }

  // Each pinna is a folded blade following the frond's rachis. The oldest
  // fronds have broken or missing pairs and rain-heavy, curled ends.
  feather(p,a,reach,rise,bow,width,age){
    const axis=arch(p,a,reach,rise,bow,.172*reach,this.r(-.24,.21)*reach)
    stalk(this.b,axis,leaf.stem,this.seed(),age,t=>.002+.0095*reach*pow(1-t,.84),5,17,.58)
    const pairs=Math.floor(this.r(16,23))
    for(let j=0;j<pairs;j++)for(const flank of [-1,1]){
      const f=.073+.907*(j+this.r(.12,.34)+flank*.074)/pairs
      if(this.rng()<.22*clamp((age-.51)*2.2))continue
      const len=width*(.14+.49*pow(sin(PI*f),.57))*this.r(.86,1.16)
      const angle=a+flank*(this.r(1.15,1.52)-.79*f*f)
      const sag=len*(-.143-.53*f-.23*age+this.r(-.177,.143))
      this.blade(axis(f),angle,len,sag,len*this.r(.062,.215),reach*1.48/pairs,
        leaf.pinna,clamp(age+this.r(-.1,.078)),0)
    }
  }
  palm(dx,dz,length,feathers=0){
    const b=this.b,h=this.h,[x,y,z]=this.p
    const a=this.offset,hue=this.tint,r=this.r(.108,.176)
    const sweep=this.r(.015,.06)*h,breathe=this.r(.008,.019)*h
    const curve=t=>[x+dx*t*(1.76-.76*t)+sweep*cos(a)*sin(t*PI),y+h*t,
      z+dz*t*t+sweep*sin(a)*sin(t*PI),breathe*t*t]
    const scar=t=>r*(1.05-.19*t+.491*Math.exp(-t*16)+.291*Math.exp(-abs(t-.955)*17))
      *(1+.035*sin(197*t+a)+.046*sin(37*t-hue*18))
    stalk(b,curve,leaf.palm,hue,.61,scar,feathers?14:11,feathers?54:33,.68)
    const n=Math.floor(this.r(16,22))
    for(let i=0;i<n;i++){
      const f=i/(n-1),age=clamp(.861-f*.81+this.r(-.062,.063))
      const theta=a+i*spiral+this.r(-.18,.18)
      const size=length*this.r(.78,1.15)
      const reach=size*(.93+.166*cos(f*4.61)-.294*f*f)*(.97+.162*cos(theta+.48))
      const rise=size*(-.58+1.24*f+this.r(-.141,.174)-.131*cos(theta+.48))
      const width=size*this.r(.311,.435),bow=size*this.r(.182,.349)
      const p=curve(1-.25*(1-f)/h)
      if((i*5)%n<feathers&&i<n-2)this.feather(p,theta,reach,rise,bow,width,age)
      else this.blade(p,theta,reach,rise,bow,width,leaf.frond,age)
    }
    if(!feathers)return
    // Old sheaths overlap around the crown. Young fruits hang close to the
    // trunk in tilted trusses rather than floating near the frond tips.
    for(let j=0;j<10;j++){
      const f=(.26+j*.041)/h,q=curve(1-f)
      oval(b,q,scar(1-f)*1.21,.079,scar(1-f)*1.09,a+j*spiral,leaf.bark,hue,.6,8,3)
    }
    const count=this.rng()<.26?1:2
    for(let i=0;i<count;i++){
      const phi=a+i*2.21
      const t=arch(curve(1-.23/h),phi,r*2.39,-.42,.151,.008)
      stalk(b,t,leaf.stem,hue,.47,q=>.023-.01*q,5,5)
      for(let j=0;j<5;j++){
        const p=t(.58+.11*j),size=this.r(.067,.122)
        p[0]+=cos(phi+j*spiral)*.095
        p[2]+=sin(phi+j*spiral)*.095
        oval(b,p,size,.136,size*.98,phi,leaf.nut,this.seed(),this.r(.17,.87))
      }
    }
    const nFerns=Math.floor(this.r(.5,3.6))
    for(let i=0;i<nFerns;i++){
      const f=this.r(.21,.72)
      const a=this.rng()*TAU,p=curve(f)
      p[0]+=cos(a)*scar(f)*.88
      p[2]+=sin(a)*scar(f)*.88
      for(let j=0;j<7;j++){
        const len=this.r(.256,.621)
        this.blade(p,a+this.r(-1.62,1.62),len*.77,len*this.r(-.41,.58),
          len*.24,len*this.r(.146,.343),leaf.fern,this.r(.14,.93))
      }
    }
  }

  // A second palm habit, with bifid tips and radial accordion pleats.
  fan(){
    const h=this.h,top=arch(this.p,this.offset,h*.083,h*.29,.04,.018)
    stalk(this.b,top,leaf.bark,this.tint,.55,t=>h*(.036-.007*t),8,5)
    const p=top(1)
    for(let i=0;i<9;i++){
      const a=this.offset+i*spiral,f=i/9,k=this.r(.29,.42)*h
      const age=1.-f*.94
      const reach=k*(1.-.35*f)
      const axis=arch(p,a,reach,k*(f-.22),k*.134,k*.046)
      stalk(this.b,axis,leaf.stem,this.tint,age,t=>k*(.026-.011*t),5,4)
      const q=axis(1),pitch=-.015+.95*f,seed=this.seed()
      const rays=16,spread=this.r(.99,1.345),radius=this.r(.29,.42)*h
      for(let j=0;j<rays;j++){
        const len=radius*this.r(.909,1.058)
        this.b.patch(2,4,(u,t)=>{
          const theta=((j+u)/rays-.5)*2*spread
          const L=(t<=.5?radius:radius+(len-radius)*(2*t-1))*(.006+.994*t)
          const x=L*cos(theta),z=L*sin(theta)
          const droop=.344*t*t*t*len*(.51+age)
          const y=x*sin(pitch)+(.134+.029*abs(theta))*sin(t*PI)*len-droop+sin(PI*u)*.032*L
          const r=x*cos(pitch)
          this.b.point(q[0]+cos(a)*r-sin(a)*z,q[1]+y,q[2]+sin(a)*r+cos(a)*z,
            u,t,leaf.pinna,seed,age,.61+.31*t,q[3]+t*t*.071*len,len*.033*t*t*t)
        })
      }
    }
  }
}
