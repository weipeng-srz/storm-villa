import {BufferGeometry,Float32BufferAttribute,Uint8BufferAttribute,Uint16BufferAttribute,Mesh} from 'three'
import {clamp} from '../Scene/floraMesh.js'
import {bank,poolLength} from '../Scene/layout.js'

const {cos,sin,round,max}=Math
const ease=x=>clamp(x)**2*(3-2*clamp(x))
const byte=v=>round(clamp(v)*255)

// Horizontal distance from the overflow lip. The headland recedes again
// under the return of the high stair, on the other side of the basin.
export const bluff=z=>clamp(z,0,poolLength)*(1-ease((z-poolLength)/5.7))
export function shoulder(d,z){
  const over=bluff(z)
  const x=-.17-bank*over-d
  const ridge=.73*sin(1.65*z+.66*d)+.22*cos(2.71*d-1.23*z)+.19*sin(5.3*d+2.7*z)
  const high=1.13*ease((-z-1.2)/5)+2.84*ease((z-9)/5.62)
  const bed=-.86+high-.324*over-.91*d-.122*max(0,d-5.3)**2
  const y=bed+(.15+.59*ease(d*.48))*ridge-11*ease((-z-16)/5.4)-9*ease((z-18)/5.6)
  return [x,y,z,0]
}

// The terrain is continuous beneath the planted bluff. The former opaque
// crown shells are absent even in reflection and shadow rays.
export function cliff(scene,material){
  const xyz=[],habit=[],motion=[],indices=[]
  const across=84,along=218
  for(let j=0;j<=along;j++)for(let i=0;i<=across;i++){
    const [x,y,z]=shoulder(14*i/across,46*j/along-22)
    xyz.push(x,y,z)
    habit.push(0,byte(.31),byte(.52),0)
    motion.push(0,0)
    if(i===across||j===along)continue
    const a=j*(across+1)+i,b=a+across+1
    indices.push(a,a+1,b,b,a+1,b+1)
  }
  const g=new BufferGeometry()
  g.setAttribute('position',new Float32BufferAttribute(xyz,3))
  g.setAttribute('habit',new Uint8BufferAttribute(habit,4,true))
  g.setAttribute('motion',new Uint16BufferAttribute(motion,2,true))
  g.setIndex(indices)
  g.computeVertexNormals()
  g.computeBoundingSphere()
  g.boundingSphere.radius+=.62
  const m=new Mesh(g,material)
  m.name='Windward escarpment · exposed rock'
  scene.add(m)
  return m
}
