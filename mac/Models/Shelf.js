import * as T from 'three'

// A radial sea patch centred just offshore. The inner rings resolve steep
// breaking lips, the outer rings still resolve a 38 m swell at the horizon.
// Equal angular intervals keep silhouettes smooth when looking alongshore.
export function shelfGeometry() {
  const columns=592,rows=406
  const surface=new T.PlaneGeometry(1,1,columns,rows)
  const pos=surface.attributes.position
  const reach=946,near=23.5,k=3.28
  for(let j=0;j<=rows;j++){
    const radius=near+(reach-near)*Math.expm1(k*(1-j/rows))/Math.expm1(k)
    for(let i=0;i<=columns;i++){
      const azimuth=(i/columns-.5)*3.134
      pos.setXYZ(j*(columns+1)+i,1-radius*Math.cos(azimuth),-26,7+radius*Math.sin(azimuth))
    }
  }
  surface.computeBoundingBox()
  surface.computeBoundingSphere()
  surface.boundingBox.expandByScalar(8)
  surface.boundingSphere.radius+=8
  return surface
}
