import {CatmullRomCurve3,Vector3} from 'three'
import {Bed,leaf,TAU,stalk,oval,clamp} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {upper} from '../Scene/layout.js'

const {sin,cos,abs,PI,exp}=Math
const arc=t=>sin(PI*t)
const step=z=>Math.ceil((z-upper.start)*upper.n/(upper.end-upper.start))*upper.rise/upper.n
const curve=(p,q,r,sway)=>t=>{
  const k=1-t
  return [p[0]*k*k+2*q[0]*k*t+r[0]*t*t,p[1]*k*k+2*q[1]*k*t+r[1]*t*t,
    p[2]*k*k+2*q[2]*k*t+r[2]*t*t,p[3]+sway*t*t]
}

// The two stair boxes carry separate rootstocks. Upright stems stay
// behind the stone edge until they clear the heads of people on the stair.
class Margin extends Plant{
  // The blade is a continuous pair of skins until a tear runs inwards
  // from one side. Its flaps bend away on different sides of the cut.
  paddle(p,base,tangent,q,tip,width,roll,twist,age,tears){
    const {b}=this,seed=this.r(.19,.79)
    // Blend the petiole tangent into the midrib. Beyond the shoulder the
    // original upper contour, vein layout and wet tip motion are unchanged.
    const blade=curve([...base,p[3]],q,tip,.046)
    const shoulder=.46
    const path=t=>{
      const v=blade(t)
      if(t>=shoulder)return v
      const u=t/shoulder
      for(let i=0;i<3;i++){
        const shift=p[i]-base[i],turn=tangent[i]-2*(q[i]-base[i])
        v[i]+=(1-u)**2*((1+2*u)*shift+t*turn)
      }
      return v
    }
    const phases=this.r(0,TAU),rows=48
    stalk(b,path,leaf.stem,seed,age,t=>.002+.0054*(1-t)**1.21,8,rows,.557)
    const dir=new Vector3(),side=new Vector3(),up=new Vector3()
    // Tear rows/depths follow this paddle's own seed and age instead of the
    // fixed row/depth list, so neighbouring paddles never show the same
    // ladder of rectangular slots. Stay ordered and clear of the ends.
    const order=tears.map(([row,depth],i)=>[
      Math.max(2,Math.min(rows-2,Math.round(row+(this.rng()*2-1)*1.7))),
      depth*(.66+.68*this.rng())*clamp(.55+age*.55,.6,1.15)])
      .sort((a,b)=>a[0]-b[0])
    for(let i=1;i<order.length;i++)if(order[i][0]<=order[i-1][0]+1)
      order[i][0]=Math.min(rows-2,order[i-1][0]+2)
    const cuts=[[0],...order,[rows]]
    for(let j=1;j<cuts.length;j++){
      const [lo,start]=cuts[j-1],[hi,end]=cuts[j]
      const n=20,m=hi-lo
      const emit=(u,v,depth,layer)=>{
        const t=(lo+m*v)/rows,d=u*2-1,r=abs(d)
        const [x,y,z,bend]=path(t),a=path(t-.001),c=path(t+.001)
        dir.set(c[0]-a[0],c[1]-a[1],c[2]-a[2]).normalize()
        side.set(-dir.z,0,dir.x).normalize().applyAxisAngle(dir,roll+twist*t)
        up.crossVectors(side,dir)
        const gap=k=>k?clamp((d*Math.sign(k)-abs(k))/(1-abs(k)))**1.29:0
        const mouthTaper=.40+.32*seed
        const split=gap(start)*exp(-mouthTaper*m*v)-gap(end)*exp(-mouthTaper*m*(1-v))
        const span=width*(.016+arc(t**1.16)**.623)*(.913+.143*t)
        const ripple=sin(32*t+5*d+phases)+.42*sin(56*t+3*d+4*phases)
        const veins=cos(26*PI*t-3.2*r+phases)*.011
        const along=span*(r*(.169+.052*ripple)*arc(t)+.061*split)
        const across=span*d*(1+.034*ripple*r**3-.044*abs(split))
        // The reinforced keel narrows and lowers toward the tip.
        const keel=.042*exp(-84*d*d*(1.1+.9*t))*(1-.38*t)
        const h=span*((.43-.73*t)*r+.102*ripple*r**3+keel+veins*r+
          .116*split+.062*d*arc(t))+depth
        const edge=.28*abs(split)
        b.point(x+along*dir.x+across*side.x+h*up.x,y+along*dir.y+across*side.y+h*up.y,
          z+along*dir.z+across*side.z+h*up.z,u,t,leaf.banana,seed,age+edge,
          .42+.32*t+.089*r-.17*edge,bend,(.008+.022*t+.009*abs(split))*r*t,layer)
      }
      // A rain-heavy paddle is still a thin blade; 0.62 mm total keeps the
      // rolled rim and back face from reading as a slab at arm's length.
      const half=.00031
      b.patch(n,m,(u,v)=>emit(u,v,half,1))
      // The mirrored back grid needs the opposite diagonal so front and
      // back straddle the same physical cell instead of crossing in it.
      b.patch(n,m,(u,v)=>emit(1-u,v,-half,2),true)
      for(const s of [0,1]){
        b.patch(1,m,(u,v)=>emit(s,v,(2*u-1)*half,3))
        const cut=s?end:start
        const count=cut?Math.round((1-abs(cut))*n/2):n
        const offset=cut>0?1-count/n:0
        b.patch(count,1,(u,v)=>emit(offset+count*u/n,s,(2*v-1)*half,3))
      }
    }
  }

  bird(){
    const {b,p}=this
    const stem=curve(p,[9.023,2.374,9.381],[8.781,2.933,9.336],.014)
    stalk(b,stem,leaf.stem,.279,.579,t=>.063-.019*t,13,20,.393)
    const sheath=this.bough(stem(1),[
      [8.521,3.081,9.272],[8.131,2.932,9.075],[7.772,2.714,9.122],
      [7.51,2.767,9.267],[7.176,2.886,9.185],[6.823,2.801,9.06]
    ],.044,.013,leaf.stem)
    // Base, bend, tip, half-width, initial roll, twist, age and tears.
    // Signed tear depths mark which half of the midrib was torn.
    const paddles=[
      [[5.99,2.572,9.054],[6.067,3.126,8.546],[5.502,3.258,8.423],
        .152,.11,-.492,.548,[[9,-.4],[17,.2],[22,.3],[29,-.2],[34,.4],[38,.6]]],
      [[5.947,2.734,8.98],[5.589,3.269,8.349],[5.329,2.954,8.603],
        .104,-2.626,-.728,.645,[[16,.5],[26,-.3],[31,-.4],[39,-.5]]],
      [[5.721,2.577,9.137],[5.273,3.149,8.664],[4.601,2.515,8.964],
        .123,-.591,1.681,.552,[[8,-.4],[13,-.6],[17,.3],[22,-.2],[27,-.4],[30,.2],[37,-.2]]],
      [[6.076,2.538,9.013],[6.241,3.269,8.469],[6.357,2.953,8.19],
        .147,-.187,.686,.383,[[11,.3],[17,-.2],[28,.6],[32,.2],[40,.4]]],
      [[5.846,2.47,9.035],[5.77,2.997,8.721],[5.481,2.906,8.763],
        .116,2.83,.567,.454,[[15,.4],[34,-.4]]],
      [[6.069,2.446,9.061],[5.639,2.718,8.823],[5.301,2.659,8.95],
        .121,.673,-.392,.676,[[11,-.4],[22,.5],[37,.2]]],
      [[6.194,2.568,9.153],[6.491,3.075,8.654],[6.734,2.916,8.368],
        .164,.281,.66,.691,[[10,.2],[19,.4],[26,-.2],[36,.6]]]
    ]
    // Stagger the insertion points along the fan. Each shoot has its own
    // outward bow, offset at the blade base and direction of emergence.
    const petioles=[
      [[6.564,2.97,9.28],[.019,.104,-.074],[-.52,.42,-.48]],
      [[6.645,3.18,8.82],[.109,.109,-.07],[-.71,.23,-.46]],
      [[6.78,2.46,8.634],[-.022,.148,-.096],[-1.02,.56,-.16]],
      [[6.91,3.38,8.60],[.073,.121,.008],[-.65,.37,-.41]],
      [[6.71,2.785,8.743],[.084,.084,-.121],[-.76,.36,-.41]],
      [[7.088,2.716,9.135],[.106,.128,-.035],[-.93,.24,-.315]],
      [[7.53,3.161,9.35],[.026,.134,-.062],[-.60,.41,-.59]]
    ]
    paddles.forEach(([base,q,end,w,roll,twist,age,cuts],j)=>{
      const [joint,offset,tangent]=petioles[j]
      const foot=sheath(36-3*j),neck=base.map((v,k)=>v+offset[k])
      const elbow=neck.map((v,k)=>v-tangent[k]*.37)
      const a=curve(foot,joint,elbow,0),c=curve(joint,elbow,neck,0)
      const axis=t=>{
        const l=a(t),r=c(t)
        return [l[0]+(r[0]-l[0])*t,l[1]+(r[1]-l[1])*t,l[2]+(r[2]-l[2])*t,foot[3]+.024*t*t]
      }
      stalk(b,axis,leaf.stem,this.seed(),age,t=>.0073+.0127*(1-t)**1.67,9,38,.427)
      this.paddle(axis(1),base,tangent,q,end,w,roll,twist,age,cuts)
    })
  }

  bladelet(p,a,size,tilt,age){
    const seed=this.seed(),roll=this.r(-.49,.43),w=size*this.r(.117,.196)
    const axis=arch(p,a,size*cos(tilt),size*sin(tilt),size*this.r(.071,.236),
      size*.067,size*this.r(-.181,.163))
    this.b.patch(6,10,(u,t)=>{
      const [x,y,z,bend]=axis(t),d=2*u-1
      const width=w*(.026+arc(t**1.156)**.654)
      const r=d*width*(1+.079*sin(9*t+12*seed)*d)
      const lift=width*(d*roll*t+abs(d)*(.369-.572*t)+.072*sin(19*t+d)*d*d)
      this.b.point(x-r*sin(a),y+lift,z+r*cos(a),u,t,leaf.glossy,seed,age,
        .414+.311*t+.108*abs(d),bend,size*.046*t*t,1)
    })
  }

  blossom(p,a,lift=0){
    for(let j=0;j<6;j++){
      const yaw=a+2.39996*j,r=this.r(.011,.021)
      const twig=arch(p,yaw,this.r(.011,.047),lift+this.r(.014,.047),.006,.001)
      stalk(this.b,twig,leaf.stem,.681,.16,t=>.00181-.0009*t,4,4)
      const [x,y,z,bend]=twig(1)
      if(j<3){
        oval(this.b,twig(1),.0064,.0102,.0064,yaw,leaf.plumeria,.16,.311,6,5)
        continue
      }
      for(let i=0;i<5;i++){
        const q=yaw+i*TAU/5
        this.b.patch(4,5,(u,t)=>{
          const d=2*u-1,s=d*r*(.012+.35*arc(t)**.509)
          const h=r*(.584*t+.341*arc(t)+.123*d*d)
          this.b.point(x+cos(q)*r*t-sin(q)*s,y+h,z+sin(q)*r*t+cos(q)*s,
            u,t,leaf.plumeria,.101,.407,.692+.289*t,bend,.001*t*t,1)
        })
      }
    }
  }

  // Every fork grows out of a real cross-section of the parent. The
  // thickening at the nodes and the bend continue into the side shoots.
  bough(base,knots,width,flex,kind=leaf.bark){
    const curve=new CatmullRomCurve3([base,...knots].map(p=>new Vector3(...p)))
    const rings=knots.length*6
    const path=t=>{
      const p=curve.getPoint(t)
      return [p.x,p.y,p.z,base[3]+flex*t*t]
    }
    const radius=t=>width*(.151+.849*(1-t)**1.43)*
      (1+.12*cos(TAU*t*knots.length)**8+.034*sin(43*t))
    stalk(this.b,path,kind,.512,.564,radius,8,rings,.438)
    return ring=>path(ring/rings)
  }

  // The shaded side of the woody branch carries small alternate shoots.
  // Each pair of blades faces away from the next pair as the twig turns.
  sprig(p,a,size,droop=0){
    const reach=size*this.r(.74,1.47)
    const pitch=this.r(-.16,.39)+.71*sin(a)-droop
    const stem=arch(p,a,reach*cos(pitch),reach*sin(pitch),size*(.235-.25*droop),
      size*.041,size*this.r(-.32,.32))
    stalk(this.b,stem,leaf.stem,this.seed(),.428,t=>size*(.024-.017*t),4,5,.445)
    for(let i=1;i<=5;i++){
      const t=i/5,base=stem(t)
      const bearing=a+i*1.49+this.r(-.16,.16)
      for(const side of [0,PI]){
        const angle=bearing+side
        const tilt=this.r(-.37,.21)+.68*sin(angle)+.24*t-droop*.64
        this.bladelet(base,angle,size*this.r(.72,1.13)*(1-.34*t*t),tilt,.82-.59*t)
      }
    }
  }

  // The main bough bends back towards the terrace. Two shorter branches
  // curl downhill, carrying the cream-coloured buds past the broad leaves.
  jasmine(){
    const {b,p}=this
    const trunk=curve(p,[9.054,3.358,10.284],[8.669,3.985,10.366],.017)
    stalk(b,trunk,leaf.bark,.514,.675,t=>.054-.024*t,9,18,.43)
    // The long bough crosses the pool edge in front of the terrace. It
    // lifts out of the trunk and then hangs under its own weight, drifting
    // towards the water so a side step reveals real front-to-back depth.
    const limb=this.bough(trunk(1),[
      [8.392,4.139,10.607],[8.019,4.072,10.735],[7.635,3.904,10.528],
      [7.351,3.808,10.512],[7.076,3.855,10.692],[6.744,3.742,10.512],
      [6.531,3.556,10.322],[6.245,3.582,10.545],[5.955,3.412,10.338],
      [5.684,3.196,10.164],[5.443,3.148,10.266],[5.156,3.186,10.527],
      [4.989,2.958,10.324],[4.791,2.836,10.248]
    ],.026,.029)
    const lower=this.bough(limb(30),[
      [6.82,3.546,10.316],[6.588,3.384,10.136],[6.412,3.366,10.203],
      [6.299,3.192,9.968],[6.089,2.982,9.712]
    ],.015,.027)
    const fork=this.bough(limb(48),[
      [6.11,3.404,10.079],[5.867,3.214,9.919],[5.611,3.244,10.062],
      [5.38,3.086,9.855]
    ],.012,.017)
    const shoots=[
      [limb(84),4.678,3.427,10.246,.096],[limb(80),4.895,3.416,10.178,.124],
      [limb(77),5.044,3.281,10.074,.137],[limb(70),5.163,3.251,9.884,.118],
      [fork(24),5.327,3.248,9.789,.192],[fork(20),5.513,3.152,9.732,.17],
      [fork(16),5.674,3.162,9.642,.129],[fork(10),5.964,3.176,9.443,.199],
      [lower(30),6.123,3.169,9.342,.173],[lower(23),6.333,3.031,9.257,.199],
      [limb(63),5.345,3.205,10.03,.136],[limb(60),5.639,3.149,9.833,.183],
      [fork(12),5.862,3.129,9.71,.194],[lower(28),6.134,2.99,9.565,.171]
    ]
    // Stagger the sprays above and below the bough so leaves and flowers no
    // longer sit on one horizontal shelf. Positive lift turns a spray up
    // into the rain; negative lift hangs it over the water.
    const lifts=[.14,-.11,.05,.2,-.17,.09,-.05,.16,-.12,.07,.19,-.16,.03,-.09]
    const depths=[.07,-.08,.05,-.06,.09,-.04,.07,-.06,.05,-.09,.06,.08,-.05,.04]
    shoots.forEach(([root,x,y,z,size],j)=>{
      const a=Math.atan2(z-root[2],x-root[0])
      const tipY=y+lifts[j],tipZ=z+depths[j]
      const branch=curve(root,[(root[0]+x)*.5,root[1]+.036,z+.036],[x,tipY,tipZ],.012)
      stalk(b,branch,leaf.bark,.497,.563,t=>.0072-.0054*t,6,8,.433)
      const target=branch(1)
      // Each spray keeps a different subset of nodes: the gaps between
      // leaves let the pool and the infinity lip read through the bough.
      const nodes=j%3===0?[2,4,6,8]:j%3===1?[2,5,8]:[3,6,8]
      for(const i of nodes){
        const start=branch(i/8),age=.977-.095*i
        const yaw=a+i*2.4+this.r(-.17,.18)
        for(const turn of [0,PI]){
          const pitch=this.r(-.297,.277)+.407*(1-age)
          const r=size*this.r(.691,1.09)
          this.bladelet(start,yaw+turn,r,pitch,age)
        }
      }
      const bloomLift=[0,.09,0,-.03,0,0,.14,0,0,0,.04,0,0,0][j]
      if(j===1||j===3||j===6||j===10)this.blossom(target,a,bloomLift)
    })
    for(let i=8;i<=78;i+=2){
      // Open a window in the mantle every few sprays rather than weaving
      // one solid hedge across the pool.
      if((i*7)%11<2)continue
      const scale=i>65?.081:i>49?.108:.142
      const hang=.30+.34*Math.sin((i-8)*.12+.4)
      this.sprig(limb(i),1.53+this.r(-1.86,1.86),scale*this.r(.84,1.27),hang)
    }
    for(let i=2;i<28;i+=3){
      this.sprig(lower(i),this.r(-2.04,2.69),.142,.38+.22*Math.sin(i))
      if(i<22)this.sprig(fork(i),this.r(.04,2.97),.119,.34+.2*Math.cos(i*.9))
    }
    for(let i=24;i<=63;i+=2){
      if(i%5===0)continue
      this.sprig(limb(i),this.r(.83,2.54),this.r(.092,.156),.34+.38*Math.sin(i*.37+.6))
    }
  }
}

export function margin(scene,U){
  const b=new Bed(scene,wildMaterial(U),U.lamps?.value??[])
  new Margin(b,8.989,step(9.45)+.305,9.391,4.39).bird()
  new Margin(b,8.879,step(10.48)+.31,10.436,4.57).jasmine()
  b.finish('Pool overlook · torn paddles and jasmine')
  return b.meshes
}
