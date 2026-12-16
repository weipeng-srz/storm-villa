import { Mesh } from 'three'
import { shelfGeometry } from '../Models/Shelf.js'
import { microField } from './swell.js'
import { humidityField } from './clouds.js'

export function coast(parent,uniforms){
  uniforms.humidity={value:humidityField()}
  uniforms.seaDetail={value:microField()}
  const waves=new Mesh(shelfGeometry())
  waves.name='Storm swell'
  parent.add(waves)
}
