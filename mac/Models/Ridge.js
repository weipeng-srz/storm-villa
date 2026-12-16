// Two irregular tiers above the tea room. The skyline is built from
// attached, folded blades. Their cast shadows and reflections can use
// the same indexed triangles as the visible silhouettes.
import {Bed,clamp,leaf,stalk} from '../Scene/floraMesh.js'
import {Plant,arch} from '../Scene/floraPlants.js'
import {wildMaterial} from '../Scene/floraLight.js'
import {hills} from '../Scene/forest.js'

const {sin,cos,PI,abs}=Math
const turns=2.39996323
const habit=[
  // maximum length, half breadth, droop, crown lift, tint
  [.129,.246,.28,.614,.356], // sea mango
  [.096,.362,.11,.867,.505], // round-leaved coastal evergreen
  [.156,.191,.465,.543,.290] // narrow, pendant sprays
]
export class RidgeTree extends Plant{
  bladeScale=1.17
  leafAt(p,a,slope,height,length,shade,age){
    const b=this.b,profile=habit[this.kind],cs=cos(a),sn=sin(a)
    const w=profile[1]*length*this.r(.734,1.19),h=length*height
    const roll=this.r(-.63,.63),kick=this.r(-.192,.144)
    const dye=clamp(this.hue+.23*(.47-age)+this.r(-.146,.145))
    const lift=length*(.132+.108*age)
    const pos=b.xyz.length/3
    // A single end vertex on each side keeps the tip subpixel-thin
    // without rectangular ends or opaque feather cards.
    const point=(q,t,width)=>{
      const a=length*t*slope,bend=q*w*width
      const d=length*t*t*kick+bend
      const y=h*t+lift*(4*t*(1-t)-.057*t)+bend*roll*t+abs(bend)*(.42-.81*t)
      b.point(p[0]+a*cs-d*sn,p[1]+y,p[2]+a*sn+d*cs,.5+.5*q,t,
        this.kind===1?leaf.glossy:leaf.lance,dye,age,shade+.19*t,
        p[3]+t*t*length*.095,length*.086*t*t,1)
    }
    point(0,0,0)
    for(let j=-1;j<=1;j++)point(j,.327,this.kind===1?.69:.947)
    for(let j=-1;j<=1;j++)point(j,.681,this.kind===1?1:.79)
    point(0,1,0)
    b.indices.push(pos,pos+2,pos+1,pos,pos+3,pos+2,
      pos+1,pos+2,pos+4,pos+4,pos+2,pos+5,
      pos+2,pos+3,pos+5,pos+5,pos+3,pos+6,
      pos+4,pos+5,pos+7,pos+5,pos+6,pos+7)
    this.count++
  }
  spire(p,a,rise,exposure){
    const type=habit[this.kind],b=this.b
    const len=this.r(.213,.49),n=Math.floor(this.r(5,10)),lean=this.r(-.158,.201)
    const twig=arch(p,a,len*cos(rise),len*sin(rise),len*this.r(-.084,.184),.014*len,len*lean)
    stalk(b,twig,leaf.stem,this.hue,.62,t=>.0043-.0032*t,3,n,exposure-.114)
    const offset=this.r(-.41,.415),blur=this.r(-.167,.201)
    for(let j=1;j<=n;j++){
      const u=j/n,axil=twig(u)
      for(const side of [-1,1]){
        const yaw=a+side*(1.41-.813*u)+offset+this.r(-.36,.36)
        const age=clamp(.884-.681*u+this.r(-.13,.116))
        const pitch=rise*.443+blur+this.r(-.433,.553)+.51*u*u-type[2]*(1.07+age)
        const L=type[0]*this.bladeScale*this.r(.652,1.28)*(1-.34*u**5)
        this.leafAt(axil,yaw,cos(pitch),sin(pitch),L,exposure,age)
      }
    }
  }
  grow(radius,kind){
    const {b,p,h}=this
    this.count=0
    this.kind=kind
    this.hue=habit[kind][4]+this.r(-.122,.124)
    const a=this.offset,count=Math.floor(this.r(13,19)),base=14
    const lean=radius*this.r(.181,.43),tilt=this.r(-.42,.32)
    const flex=h*this.r(.011,.019),w=.0135*h
    const trunk=t=>[p[0]+lean*t*t+.051*h*t*cos(a+.48*t),
      p[1]+h*.871*t,p[2]+radius*tilt*sin(t*4)*t+.034*h*t*sin(a),flex*t*t]
    stalk(b,trunk,leaf.bark,this.tint,.734,
      t=>w*(1.129-t+.302*Math.exp(-6*t)),9,base+count,.287)
    const crown=habit[kind][3]
    for(let j=0;j<count;j++){
      const u=j/(count-1),t=(j+base+1)/(count+base)
      const dir=a+turns*j+this.r(-.326,.339)
      const d=radius*(.96-.829*u**(1.46+crown))*this.r(.579,.938)
      const dy=h*(this.r(.037,.118)+u*.017)
      const limb=arch(trunk(t),dir,d,dy,-d*this.r(.024,.229),.021*d,d*this.r(-.207,.253))
      stalk(b,limb,leaf.bark,this.tint,.63,v=>w*(.408-.361*v)*(1-.589*u),5,8,.32)
      for(let k=2;k<=8;k++){
        const root=limb(k/8),yaw=dir+(k===8?0:k%2?-1:1)*this.r(.724,1.839)
        const range=radius*this.r(.225,.446)*(.812+.21*k/8)
        const rise=range*this.r(-.31,crown*1.39)
        const shoot=arch(root,yaw,range,rise,-.053*range,.043*range,.116*range)
        stalk(b,shoot,leaf.bark,this.tint,.516,v=>.012-.009*v,4,7,.277+.136*u)
        for(let v=2;v<=7;v++){
          const phi=yaw+(v===7?0:v%2?-1:1)*this.r(.569,1.45)
          this.spire(shoot(v/7),phi,this.r(-.649,.695)+.29*u,.224+.213*u+.23*(v/7))
        }
      }
    }
    return this.count
  }
}

export function ridge(scene,U){
  const bed=new Bed(scene,wildMaterial(U),U.lamps?.value??[])
  // World heights are independent of ground height so a hollow can carry
  // a deeper stand. The upper ridge breaks irregularly above the first.
  const near=[
    [-5.41,-21.98,6.42,1.12,2],[-4.07,-23.49,8.16,1.57,0],
    [-2.235,-22.41,8.59,1.42,2],[-.891,-24.19,9.49,1.72,1],
    [.622,-22.49,8.72,1.56,0],[2.371,-24.57,9.68,1.21,2],
    [3.737,-22.95,10.168,1.39,1],[5.558,-24.97,11.15,1.73,0],
    [6.637,-22.05,10.58,1.34,2],[8.68,-24.01,11.72,1.711,1],
    [10.23,-23.62,11.054,1.326,2],[12.03,-22.55,12.582,1.496,0]
  ]
  const far=[
    [-3.06,-27.78,9.39,1.66,1],[-1.894,-29.342,9.04,1.73,2],
    [-.211,-26.671,10.339,1.526,0],[1.585,-28.107,10.918,1.644,1],
    [3.335,-29.733,12.928,1.835,2],[4.738,-27.451,12.53,1.582,1],
    [5.73,-30.215,14.673,2.307,0],[7.37,-29.946,14.01,1.619,2],
    [8.623,-27.723,14.794,1.849,2],[9.608,-29.593,15.241,1.972,1],
    [10.689,-28.827,17.313,1.694,0],[12.286,-30.146,17.778,1.957,1],
    [14.572,-27.133,16.879,1.768,2],[16.239,-28.894,18.23,2.244,2],
    [18.238,-31.383,17.238,1.781,0]
  ]
  for(const [level,trees] of [['Lower',near],['Upper',far]]){
    let leaves=0
    for(const [i,[x,z,top,radius,form]] of trees.entries()){
      const floor=hills(x,z)-.32
      leaves+=new RidgeTree(bed,x,floor,z,top-floor).grow(radius,form)
      if(i%3===2){
        const mesh=bed.finish(level+' island forest · '+(1+Math.floor(i/3)))
        mesh.userData.leafCount=leaves
        mesh.userData.treeCount=3
        leaves=0
      }
    }
  }
  return bed.meshes
}
