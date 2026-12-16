// Periodic R8 humidity volume consumed by the native cloud shader.
export function humidityField(size=96){
  const result=new Uint8Array(size*size*size)
  let seed=0xd3bc9
  const field=new Float32Array(result.length)
  for(const [period,amplitude] of [[4,.55],[8,.284],[16,.15],[32,.091],[64,.054]]){
    const rand=new Float32Array(period**3)
    for(let i=0;i<rand.length;i++){
      seed=(Math.imul(seed,1664525)+1013904223)>>>0
      rand[i]=(seed/4294967296-.5)*amplitude
    }
    const cell=Array.from({length:size},(_,i)=>{
      const x=i*period/size,lo=Math.floor(x),u=x-lo
      return [lo,(lo+1)%period,u*u*u*(u*(6*u-15)+10)]
    })
    // Trilinear interpolation with a zero derivative at each cell wall.
    let at=0
    for(const [a,b,c] of cell)for(const [d,e,f] of cell){
      const y0=period*(a*period+d),y1=period*(a*period+e)
      const y2=period*(b*period+d),y3=period*(b*period+e)
      const f0=(1-f)*(1-c),f1=f*(1-c),f2=(1-f)*c,f3=f*c
      for(let i=0;i<size;i++){
        const [l,r,k]=cell[i]
        const u=rand[y0+l]*f0+rand[y1+l]*f1+rand[y2+l]*f2+rand[y3+l]*f3
        const v=rand[y0+r]*f0+rand[y1+r]*f1+rand[y2+r]*f2+rand[y3+r]*f3
        field[at++]+=u+(v-u)*k
      }
    }
  }
  for(let i=0;i<result.length;i++)result[i]=Math.min(255,Math.max(0,Math.round(128+360*field[i])))
  return {image:{data:result,width:size,height:size,depth:size}}
}
