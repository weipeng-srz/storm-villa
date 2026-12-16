// Native edition only. Room coordinates and the original batches are retained
// so additions follow their furniture without changing LEDs or the walk map.
import * as T from 'three'
import { Joinery,kind } from '../Scene/interiorModel.js'
import { suites } from '../Scene/plan.js'
import { lounge, reception, teaRoom } from './LivedCourt.js'
import { library, bath, cinema, studio, landing } from './LivedWing.js'

// Move isolated objects in the existing indexed joinery, including their
// surface normals. Refuse partial movements if the source furniture changes.
function arrange(room,build){
  const g=room.geometry,{position:p,normal:n,detail}=g.attributes
  const owner=new Uint8Array(p.count)
  let serial=0
  function move([x,y,z], [u,h,v], yaw, within){
    const c=Math.cos(yaw),s=Math.sin(yaw)
    let count=0
    serial++
    for(let i=0;i<p.count;i++){
      if(owner[i])continue
      const a=p.getX(i)-x,b=p.getY(i)-y,d=p.getZ(i)-z
      if(!within(a,b,d,detail.getX(i)))continue
      if(detail.getX(i)===kind.art)throw Error(room.name+' · unexpected picture in object selection')
      owner[i]=serial
      const nx=n.getX(i),nz=n.getZ(i)
      p.setXYZ(i,u+c*a+s*d,h+b,v+c*d-s*a)
      n.setXYZ(i,c*nx+s*nz,n.getY(i),c*nz-s*nx)
      count++
    }
    if(!count)throw Error(room.name+' · object missing at '+[x,y,z])
  }
  const m=new Joinery()
  build(m,move,g.attributes)
  if(serial){
    const ix=g.index.array
    for(let i=0;i<ix.length;i+=3){
      const a=ix[i],b=ix[i+1],c=ix[i+2]
      if(owner[a]!==owner[b]||owner[b]!==owner[c])
        throw Error(room.name+' · partial object '+[owner[a],owner[b],owner[c]]+' near '+[p.getX(a),p.getY(a),p.getZ(a)])
    }
    g.computeBoundingBox()
    g.computeBoundingSphere()
  }
  const mesh=new T.Mesh(m.build(),new T.Material())
  mesh.name='Lived · '+room.name
  mesh.position.copy(room.position)
  room.parent.add(mesh)
}

export function lived(scene,U){
  for(const [name,build] of [
    ['Rain lounge',lounge],['Court lounge',reception],['Tea room',teaRoom],
    [suites[5].name,library],[suites[6].name,bath],[suites[8].name,cinema],
    [suites[10].name,studio],['Gallery 0',landing]
  ]){
    const room=scene.getObjectByName(name)
    if(!room)throw Error('Missing room '+name)
    arrange(room,build)
  }
}
