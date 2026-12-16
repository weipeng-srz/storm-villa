import * as T from 'three'

// The native baker collects each room's local lamp positions exactly once.
// Geometry attributes carry the finish ID, gloss, tint and texture scale.
export function roomMesh(parent,m,{name,y,z=0,lights=[]}){
  const mesh=new T.Mesh(m.build(),new T.Material())
  mesh.name=name
  mesh.position.set(0,y,z)
  mesh.userData.fittings=lights
  parent.add(mesh)
  return mesh
}
