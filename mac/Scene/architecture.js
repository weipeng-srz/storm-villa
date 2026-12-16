import * as T from 'three'
import { upper,lower } from './layout.js'
import { halls, jamb, entryHalf, sill, pier, north, south, east } from './plan.js'
import { drains } from './hydroAtlas.js'

// Each box carries its own local distances for bevels, recessed luminaires
// and occlusion at contacts. All non-moving parts share a single draw.
const ROCK=0, FRAME=1, TEAK=2, LIGHT=3, PIER=4, CASING=5, REVEAL=6, LOUVER=7, COPING=8, BRASS=9, NOSING=10

export class Blockwork {
  constructor(){
    this.data={position:[],center:[],normal:[],extent:[],style:[]}
    this.index=[]
  }
  box(x0,y0,z0,x1,y1,z1,style=ROCK){
    const p=[Math.min(x0,x1),Math.min(y0,y1),Math.min(z0,z1)]
    const q=[Math.max(x0,x1),Math.max(y0,y1),Math.max(z0,z1)]
    const half=q.map((v,i)=>(v-p[i])*.5)
    const mid=q.map((v,i)=>(v+p[i])*.5)
    for(let axis=0;axis<3;axis++)for(const end of [0,1]){
      const n=[0,0,0];n[axis]=end?1:-1
      const i=this.data.style.length
      for(let [s,t] of [[0,0],[1,0],[1,1],[0,1]]){
        const pt=[...p]
        if(end)pt[axis]=q[axis]
        const a=(axis+1)%3,b=(axis+2)%3
        if(s)pt[a]=q[a]
        if(t)pt[b]=q[b]
        this.data.position.push(...pt)
        this.data.center.push(...mid)
        this.data.extent.push(...half)
        this.data.normal.push(...n)
        this.data.style.push(style)
      }
      if(end)this.index.push(i,i+1,i+2,i,i+2,i+3)
      else this.index.push(i,i+2,i+1,i,i+3,i+2)
    }
  }
  add(parent,name){
    const g=new T.BufferGeometry()
    g.setIndex(this.index)
    for(const [key,items] of Object.entries(this.data))g.setAttribute(key,new T.Float32BufferAttribute(items,key==='style'?1:3))
    const m=new T.Mesh(g,new T.Material())
    m.name=name
    parent.add(m)
    return m
  }
}

// All windows look into the traversable two-storey plan. Only frames,
// eaves and foundations belong here. Rooms are built in residence.js.
export function buildings(group){
  const shell=new Blockwork()
  const box=(...a)=>shell.box(...a)
  box(.18,-1.61,north-.2,pier,.951,sill+.05,ROCK)
  box(.28,.95,sill-.014,2.47,4.21,-11.2,PIER)
  box(6.044,.94,-12.21,6.386,4.21,-11.12,PIER)
  box(15.07,.955,sill-.018,15.87,4.22,-11.12,PIER)
  box(-.08,4.046,sill+.01,16,4.439,-10.06,CASING)
  box(.02,3.971,sill+.01,15.78,4.045,-10.14,TEAK)
  for(const x of [2.47,3.96,5.91,6.52,8.028,10.122,12.85,14.2,15.03]){
    box(x-.033,.95,-11.41,x+.033,4.03,-11.287,FRAME)
    box(x+.035,1.04,-11.323,x+.039,3.98,-11.288,BRASS)
  }
  for(const x of [1.34,4.61,6.235,8.74,11.43,13.94,15.47]){
    box(x-.055,3.947,-10.937,x+.055,3.973,-10.81,LIGHT)
  }
  for(const [a,b] of [[2.49,jamb-entryHalf],[jamb+entryHalf,15.04]])box(a,.961,-11.43,b,1.013,-11.29,FRAME)
  box(2.49,3.908,-11.43,15.04,3.972,-11.29,FRAME)
  box(jamb-entryHalf,.956,-11.43,jamb+entryHalf,.967,-11.29,BRASS)
  for(let i=0;i<13;i++){
    const x=2.52+i*.076
    box(x,1.01,-11.29,x+.034,3.965,-11.09,LOUVER)
  }
  for(const sign of [-1,1]){
    const part=new Blockwork()
    for(const x of [jamb+sign*.021,jamb+sign*1.006]){
      part.box(x-.019,.963,-11.309,x+.019,3.925,-11.264,FRAME)
    }
    const h=jamb+sign*.108
    for(const z of [-11.386,-11.202])part.box(h-.014,1.794,z-.013,h+.014,2.547,z+.013,BRASS)
    for(const y of [1.83,2.51])part.box(h-.012,y,-11.375,h+.012,y+.021,-11.212,FRAME)
    part.add(group,'Court sliding door')
  }
  // Upper suite, projecting concrete coping and a cedar soffit.
  // The suite pier buries 34 cm into the master's west wall (x 6.066-6.28)
  // and starts 1 cm below the wall base so neither face is coplanar with it.
  box(5.66,4.43,-13.58,6.10,7.72,-11.29,PIER)
  // Lift the east pier 1 cm into the floor slab so its base does not share
  // the y=4.44 plane with the bay window frames.
  box(14.93,4.43,sill-.089,15.96,7.72,-11.29,PIER)
  box(4.06,7.53,sill,16.25,7.84,-9.59,CASING)
  box(4.1,7.468,sill,16,7.53,-9.64,TEAK)
  box(6.27,4.432,-11.47,15.07,4.498,-11.34,FRAME)
  for(let i=0;i<8;i++){
    const x=6.36+i*1.207
    box(x,4.44,-11.418,x+.056,7.5,-11.3,FRAME)
    box(x-.05,7.455,-10.14,x+.05,7.474,-10.003,LIGHT)
  }
  box(1.13,4.441,-12.29,5.77,4.74,-10.43,ROCK)
  // Paired glass bays align with the actual party walls.
  box(pier-.237,-1.63,north-.12,east+.13,.944,south+.15,ROCK)
  for(const [y,top] of [[3.97,4.44],[7.45,7.84]]){
    box(14.9,y+.068,sill,15.665,top-.006,south+.14,CASING)
    // The upper cedar soffit stops 10 mm above the gym roof's underside
    // (y=7.45), so their coplanar faces do not z-fight over the gym return.
    box(14.94,y+(y>5?.01:0),sill,15.665,y+.066,south+.14,TEAK)
    for(let z=sill+1;z<south;z+=2.46)box(15.24,y-.014,z,15.339,y+.004,z+.087,LIGHT)
  }
  for(const z of halls)box(15.41,.07,z-.181,15.73,7.454,z+.181,PIER)
  for(let i=0;i<4;i++){
    const z=halls[i],span=halls[i+1]-z
    for(const y of [.96,4.44]){
      box(15.59,y,z,15.728,y+.066,z+span,FRAME)
      box(15.59,y+2.935,z,15.728,y+3.012,z+span,FRAME)
      for(let k=1;k<4;k++)box(15.598,y,z+span*k*.25-.03,15.712,y+3.,z+span*k*.25+.03,FRAME)
    }
    const from=i%2===0?z+.19:z+span-1.55
    for(let j=0;j<14;j++){
      const p=from+j*.096
      box(15.337,.92,p,15.576,7.442,p+.042,LOUVER)
    }
  }
  // Sea-facing, walk-in upper lounge with two oppositely moving leaves.
  box(.053,7.25,17.18,12.67,7.55,26.08,CASING)
  box(.24,7.19,17.25,12.5,7.25,18.606,TEAK)
  box(.18,3.64,17.96,.56,7.24,18.65,PIER)
  box(12.,3.64,17.96,12.56,7.24,18.65,PIER)
  for(const x of [.62,2.85,4.95,7.45,9.59,11.98])box(x-.034,3.7,18.5,x+.034,7.22,18.647,FRAME)
  for(const x of [1.7,3.94,5.55,6.84,8.43,10.5]){
    box(x-.045,7.157,17.5,x+.045,7.192,17.58,LIGHT)
  }
  box(.46,7.081,18.455,12.1,7.23,18.681,FRAME)
  box(.54,3.696,18.455,12.1,3.728,18.666,FRAME)
  box(.54,3.724,18.485,12.1,3.732,18.517,BRASS)
  for(const s of [-1,1]){
    const m=new Blockwork()
    for(const x of [6.2+s*.023,6.2+s*1.232]){
      m.box(x-.02,3.733,18.531,x+.02,7.105,18.582,FRAME)
    }
    const handle=6.2+s*.091
    m.box(handle-.012,4.51,18.481,handle+.012,5.24,18.515,BRASS)
    m.box(handle-.012,4.51,18.618,handle+.012,5.24,18.659,BRASS)
    for(const y of [4.54,5.21])m.box(handle-.012,y,18.482,handle+.012,y+.023,18.65,FRAME)
    m.add(group,'Sliding door')
  }
  // Hardscape. Low sidelight reveals the leading edge of every real tread.
  for(const [layout,left,right,dir] of [[upper,.95,9.65,1],[lower,4.03,7.06,-1]]){
    const {start,end,n,rise}=layout
    const tread=(end-start)/n
    for(let j=0;j<n;j++){
      const z=dir===1?start+tread*j:end-tread*j
      const y=(j+1)*rise/n
      box(left,y-.034,z-.013*dir,right,y+.004,z+.021*dir,NOSING)
    }
  }
  // Slot drains on the predicted drip lines of the court and terrace eaves
  // (hydroAtlas.drains). The north line steps out with the upper rain-court
  // eave: the exposed lower flashing feeds x<4.3, the upper eave x>4.3.
  for(const [start,end,y,z] of [[.42,4.32,.964,drains.courtLower],
    [4.30,15.42,.964,drains.courtUpper],[.42,12.16,3.703,drains.terrace]]){
    const from=z-.022
    box(start,y-.005,from,end,y+.002,from+.044,FRAME)
    box(start,y+.003,from+.017,end,y+.005,from+.022,BRASS)
  }
  for(const [left,right,z,top] of [[-.05,4.03,-2.58,1.18],[7.06,15.6,-2.91,1.01]]){
    box(left-.032,top,z-.28,right+.032,top+.051,z+.044,COPING)
    box(left+.02,top-.014,z,right-.02,top-.007,z+.01,REVEAL)
  }
  for(const z of [9.45,10.48,11.48,12.47,13.30]){
    const y=Math.ceil(21*(z-8.96)/4.54)*3.7/21
    for(const x of [1.65,9.01]){
      box(x-.31,y-.04,z-.14,x+.31,y+.29,z+.23,ROCK)
      box(x-.31,y+.29,z-.14,x+.31,y+.319,z+.23,FRAME)
    }
  }
  shell.add(group,'Stone piers, architectural lighting and warm cedar soffits')
}
