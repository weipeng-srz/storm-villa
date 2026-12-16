import { leaf, TAU, clamp, stalk, oval } from './floraMesh.js'
import { Plant, arch } from './floraPlants.js'

const { PI, sin, cos, abs, pow }=Math
const spiral=2.399963
const mix=(a,b,t)=>a+(b-a)*t

export class Flowering extends Plant{
  // A waxy corolla spirals around the curved throat. Narrow buds point
  // upward. Open flowers flatten and older ones curl down at the margins.
  plumeria(p,a,r,stage){
    // Keep one cultivar hue per tree; flowers differ only a little in tone.
    const k=clamp(this.tint+this.r(-.06,.06)),spin=this.r(.31,.71)
    const lean=this.r(.19,.81)
    const open=clamp(stage*2.31-.09)
    const wilt=clamp((stage-.693)*3.3)
    const length=r*mix(.59,1.03,open)
    for(let i=0;i<5;i++){
      const theta=i*TAU/5+this.offset
      const twist=this.r(.187,.32)
      this.b.patch(4,6,(u,t)=>{
        const v=2*u-1
        const w=.022+pow(sin(t*PI),.541)*(.42+.43*t)
        const width=w*length*mix(.19,.524,open)
        const f=theta+t*spin
        const forward=length*(.045+.084*t+open*t*t*(1.38-.54*t))
        const lateral=width*v+twist*length*t*t
        const x=forward*cos(f)-lateral*sin(f)
        const z=forward*sin(f)+lateral*cos(f)
        const lift=length*t*(1.02-open*.62*t+.021*v-.61*wilt*t*t)
          +width*(v*v*.17+v*.24)
        const d=x*cos(lean)+lift*sin(lean)
        const y=lift*cos(lean)-x*sin(lean)
        this.b.point(p[0]+d*cos(a)-z*sin(a),p[1]+y,p[2]+z*cos(a)+d*sin(a),
          u,t,leaf.plumeria,k,stage,.69+.308*t,p[3]+.007*t*t,.003*t*t)
      })
    }
  }

  frangipani(){
    const b=this.b,h=this.h
    const base=arch(this.p,this.offset,.115*h,h*.476,h*.046,h*.014,h*.033)
    stalk(b,base,leaf.bark,this.tint,.72,t=>h*(.031+.016*pow(1-t,5)-t*.009),10,10,.65)
    const forks=Math.floor(this.r(3,5.6))
    for(let i=0;i<forks;i++){
      const a=this.offset+i*spiral+this.r(-.21,.21)
      const anchor=base(this.r(.729,.996))
      const branch=arch(anchor,a,this.r(.139,.241)*h,this.r(.142,.342)*h,-.027*h,
        .014*h,.05*h)
      stalk(b,branch,leaf.bark,this.seed(),.66,t=>h*(.017-.009*t),8,6,.66)
      const n=Math.floor(this.r(2,4.19))
      for(let j=0;j<n;j++){
        const theta=a+((j+.5)/n-.5)*3.75
        const reach=h*this.r(.08,.166)
        const twig=arch(branch(this.r(.82,1)),theta,reach,this.r(.086,.178)*h,-.021*h,.008*h)
        stalk(b,twig,leaf.stem,this.seed(),.65,t=>.009*h*(1-.54*t),5,4)
        const tip=twig(1)
        const crown=Math.floor(this.r(7,12))
        for(let l=0;l<crown;l++){
          const age=clamp(1-(l+.57)/crown+this.r(-.067,.049))
          const r=h*this.r(.091,.159)
          this.blade(twig(.79+.19*l/crown),theta+spiral*l,r*(.68+.45*age),
            r*(.89-1.44*age),r*.212,r*.343,leaf.lance,age)
        }
        if(this.rng()<.32)continue
        const stalkTop=arch(tip,theta,.024*h,.065*h,.008,.006)
        stalk(b,stalkTop,leaf.stem,this.seed(),.24,t=>.0058*h*(1-.56*t),5,3)
        const cluster=Math.floor(this.r(5,9))
        for(let k=0;k<cluster;k++){
          const phi=spiral*k+theta
          const stage=clamp((k+this.r(.28,1.12))/cluster)
          const r=this.r(.025,.037)*Math.min(h,2.55)
          const axis=arch(stalkTop(.7+.29*k/cluster),phi,r*(.32+1.16*stage),
            r*this.r(.34,.93),.009,.002)
          stalk(b,axis,leaf.stem,this.seed(),.41,t=>r*(.076-.034*t),4,2)
          this.plumeria(axis(1),phi,r,stage)
        }
      }
    }
  }

  // A broad spathe wrapped round the fine yellow spadix.
  flamingo(a,count=4){
    const h=this.h
    this.tuft(leaf.glossy,11,.7,2)
    for(let i=0;i<count;i++){
      const yaw=a+this.r(-1.16,1.16),c=cos(yaw),s=sin(yaw)
      const stage=this.r(.012,.032)+(i+.34)/count
      const side=(i/count-.41)*2.51
      const pedicle=arch(this.p,a+side,h*this.r(.357,.607),h*this.r(.98,1.33),-.022,.034)
      stalk(this.b,pedicle,leaf.stem,this.seed(),.51,t=>h*(.0071-.0029*t),5,6)
      const p=pedicle(1),seed=this.seed()
      const r=this.r(.136,.185)*h,open=clamp(stage*2.6)
      const pitch=.157+.963*(1-open)-.42*stage
      this.b.lamina(12,10,.00075,(u,t,depth,layer)=>{
        const v=u*2-1
        const w=r*(.013+(1.05-.573*t)*pow(sin(PI*t),.526))
        const x=w*v*(.21+.79*open)
        const lobes=sin(PI*abs(v)*.88)*pow(1-t,2.24)*Math.min(1,t*6)
        const z=(t-.418*lobes)*r*1.19
        const fold=.58-.31*open
        const margin=.068*w*v**4*sin(t*13.+seed*10.+v*.77)
        const y=fold*v*v*w+.074*w*sin(t*PI)-.174*t*t*r+margin+depth
        const d=z*cos(pitch)-y*sin(pitch)
        this.b.point(p[0]+c*d-s*x,p[1]+y*cos(pitch)+z*sin(pitch),p[2]+s*d+c*x,
          u,t,leaf.spathe,seed,stage,.795+.18*t,p[3]+t*t*.009,t*t*.004,layer)
      })
      const style=arch(p,yaw,r*this.r(.16,.37),r*(.65+.22*(1-open)),.009,.005)
      stalk(this.b,style,leaf.spadix,seed,stage,t=>r*(.065-.024*t),9,8,.81)
      oval(this.b,style(1),r*.045,r*.053,r*.045,yaw,leaf.spadix,seed,stage,6,3)
    }
  }

  // Heliconia has alternating, boat-shaped bracts. Pale florets emerge
  // from the keel of each mature bract while the newest pair stays closed.
  heliconia(a){
    const h=this.h
    this.tuft(leaf.banana,9,.55,2)
    for(let i=0;i<3;i++){
      const phi=a+(i-1)*1.28+this.r(-.14,.17)
      const axis=arch(this.p,phi,h*this.r(.21,.47),h*this.r(1.086,1.46),.051*h,.076*h)
      stalk(this.b,axis,leaf.stem,this.seed(),.58,t=>h*(.011-.006*t),6,8)
      const count=Math.floor(this.r(4,7.85))
      const bearing=a+this.r(-.623,.741)
      for(let j=0;j<count;j++){
        const f=j/(count-1)
        const step=axis(.729+f*.254)
        const yaw=bearing+(j%2)*PI+this.r(-.214,.243)
        const c=cos(yaw),s=sin(yaw)
        const radius=h*this.r(.112,.158)*(1-.34*f)
        const angle=.36+f*.94,seed=this.seed(),age=.949-f*.9
        this.b.lamina(6,7,.00087,(u,t,depth,layer)=>{
          const v=u*2-1
          const w=radius*(.025+.235*pow(sin(t*PI),.812))
          const x=v*w*(1-.57*f)
          const lift=w*(v*v+.32)+radius*.087*t*t+depth
          const y=t*radius*sin(angle)+lift*cos(angle)
          const d=t*radius*cos(angle)-lift*sin(angle)
          this.b.point(step[0]+d*c-x*s,step[1]+y,step[2]+d*s+x*c,
            u,t,leaf.bract,seed,age,.71+.28*t,step[3]+.008*t*t,.003*t*t,layer)
        })
        if(f<.17||f>.8)continue
        for(let k=0;k<2;k++){
          const q=[step[0]+radius*c*.22,step[1]+radius*.26,step[2]+radius*s*.22,step[3]+.001]
          const tube=arch(q,yaw+k*.48,radius*(.16+.09*k),radius*.571,.006,.005)
          stalk(this.b,tube,leaf.spadix,seed,age,t=>radius*(.047-.015*t),4,3,.817)
        }
      }
    }
  }
}
