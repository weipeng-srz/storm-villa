// The native exporter classifies foliage by its skin or habit attributes.
// Supply a shared empty slot so THREE.Mesh skips its default material.
const foliage = Object.freeze({})
export function wildMaterial(){
  return foliage
}
