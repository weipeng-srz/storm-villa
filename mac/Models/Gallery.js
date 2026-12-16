import { BufferAttribute } from 'three'
import { Joinery,finish,kind } from '../Scene/interiorModel.js'
import { east } from '../Scene/plan.js'

// The original room finishes identify a print by room and series. Each
// record here selects one museum image, even for a diptych or triptych.
// [original series, Gallery.md number, sRGB tint per panel in mesh order]
// For diffuse bounces, average the *linear* Gallery.png pixels inside
// each visible UV rectangle (omit the joints), then encode back to sRGB
// for MeshVertex.dye. Refresh these means if a print or its crop changes.
const hangings = {
  'Tea room':     [[1,0,0x707071],[4,1,0xb6ad9c]],
  'Court lounge': [[2,2,0x8e887c],[5,3,0x81887c],[0,4,0x83796c]],
  'Sea suite':    [[3,5,0xdbb68d],[2,6,0x504c3c]],
  'Gallery 0':    [[.13,7,0xc1b5a1],[4.12,8,0x443d29,0x867b6b,0x928572],
                   [1.47,9,0xa98e72,0x866747],[3.29,10,0xa59685]],
  'Gallery 1':    [[5.63,11,0x8da18c,0x9ba892],[1.16,12,0xb0b5af],
                   [2.02,13,0x7c6d54,0x8b6f50,0x6c5e45],[4.89,14,0x60736c]],
  '海景餐厅':      [[0,15,0x726e5f]],
  '花园客卧':      [[.467,16,0xa7824e,0x8b6d42,0xa07b4b],[5,17,0xa09986]],
  '海风画室':      [[4,18,0xb59871],[1.45,19,0xa79066,0x9f8555],
                   [3.74,20,0x9a8f88,0xbeb1a0],[3.85,21,0x7e6749]],
  'Rain lounge':  [[0,22,0x808c91]]
}

const cotton=finish('paper','f5f1e7',1,.09)
const core=finish('paper','d6cbbb',1,.06)
const cut=finish('paper','c4baa9',1,.06)

// Replace the gallery's solid plaster inserts. The print itself closes the
// window, and the bronze fillet behind the mount already supplies its back.
function mountPrints(g,panels){
  const {position:p,detail}=g.attributes
  const remove=new Uint8Array(p.count)
  const m=new Joinery()
  for(const first of panels){
    const x=p.getX(first),l=p.getZ(first),b=p.getY(first)
    const r=p.getZ(first+3),t=p.getY(first+3)
    // galleryPrint builds one plain box immediately before each sheet.
    // Check the material and both planes before removing all six faces.
    const cornerY=p.getY(first-1)
    const margin=Math.max(b-cornerY,cornerY-t)
    for(let i=first-m.cube.attributes.position.count;i<first;i++){
      const dx=p.getX(i)-x,y=p.getY(i),z=p.getZ(i)
      if(detail.getX(i)!==kind.stone || margin<.02 || margin>.08 ||
         Math.abs(Math.abs(dx-.006)-.004)>.00001 ||
         Math.abs(Math.max(b-y,y-t)-margin)>.00001 ||
         Math.abs(Math.max(l-z,z-r)-margin)>.00001)
        throw Error('Unexpected gallery backing at '+z)
      remove[i]=1
    }
    // The inner edge coincides exactly with the print, including at the
    // mitres. The 3.6 mm board has a 45 degree cut and a 5 mm backing.
    const rim=(a,u)=>[[u,b-a,l-a],[u,b-a,r+a],[u,t+a,r+a],[u,t+a,l-a]]
    const depth=.0036
    const back=rim(margin,east-.054),face=rim(margin,x-depth)
    const lip=rim(depth,x-depth),opening=rim(0,x)
    for(let j=0;j<4;j++){
      const strip=(outer,inner,material)=>
        m.sheet(1,1,(s,v)=>(v?inner:outer)[(j+s)%4],material)
      strip(back,face,core)
      strip(face,lip,cotton)
      strip(lip,opening,cut)
    }
  }
  // Preserve the room's light list, transform and batch. Keep no unused
  // stone vertices or hidden faces through the mount or the artwork.
  const ids=new Int32Array(p.count),indices=[]
  let count=0
  for(let i=0;i<p.count;i++)if(!remove[i])ids[i]=count++
  const ix=g.index.array
  for(let j=0;j<ix.length;j+=3){
    const a=ix[j],b=ix[j+1],c=ix[j+2]
    if(remove[a]!==remove[b] || remove[a]!==remove[c])throw Error('Split gallery backing')
    if(!remove[a])indices.push(ids[a],ids[b],ids[c])
  }
  const extra=m.build()
  for(const i of extra.index.array)indices.push(count+i)
  for(const [name,src] of Object.entries(g.attributes)){
    const add=extra.attributes[name],n=src.itemSize
    const dst=new BufferAttribute(new Float32Array((count+add.count)*n),n)
    for(let i=0;i<p.count;i++)if(!remove[i])dst.copyAt(ids[i],src,i)
    dst.array.set(add.array,count*n)
    g.setAttribute(name,dst)
  }
  g.setIndex(indices)
}

export function gallery(scene,U){
  for(const [room,prints] of Object.entries(hangings)){
    const g=scene.getObjectByName(room).geometry
    const {detail,uv,tint}=g.attributes,mounts=[]
    const groups=new Map(prints.map(([series])=>[Math.fround(series),[]]))
    for(let i=0;i<detail.count;i++){
      if(detail.getX(i)!==kind.art)continue
      const group=groups.get(detail.getZ(i))
      if(!group)throw Error(`Unassigned painting in ${room}`)
      group.push(i)
    }
    for(const [series,id,...panels] of prints){
      const indices=groups.get(Math.fround(series))
      if(indices.length!==panels.length*4)throw Error(`Unexpected panel count for painting ${id} in ${room}`)
      if(room.startsWith('Gallery ')){
        for(let i=0;i<indices.length;i+=4)mounts.push(indices[i])
      }
      // printUV already encodes the measured distances between the panels
      // and accounts for wall rotation. Undo its old procedural crop once
      // across the whole hanging. Cropping each panel would repeat the art.
      const u=indices.map(i=>uv.getX(i)),v=indices.map(i=>uv.getY(i))
      const l=Math.min(...u),b=Math.min(...v)
      const width=Math.max(...u)-l,height=Math.max(...v)-b
      if(!(width>0 && height>0))throw Error(`Invalid painting UVs in ${room}`)
      for(const [j,i] of indices.entries()){
        const rgb=panels[j>>2]
        tint.setXYZ(i,(rgb>>16)/255,((rgb>>8)&255)/255,(rgb&255)/255)
        uv.setXY(i,(uv.getX(i)-l)/width,(uv.getY(i)-b)/height)
        detail.setZ(i,id)
      }
    }
    if(mounts.length)mountPrints(g,mounts)
  }
}
