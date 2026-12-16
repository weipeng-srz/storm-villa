const tau=2*Math.PI

// A deterministic, periodic wind spectrum packed with foam breakup cells.
// RG is a matched pair of analytic slopes. BA hold two independent scales
// of warped Voronoi boundaries. Mipmaps band-limit the details at distance.
export function microField(n=384){
  const data=new Uint8Array(n*n*4)
  const dx=new Float32Array(n*n),dy=new Float32Array(n*n)
  let seed=94806
  const rand=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
  const sin=new Float32Array(n),cos=new Float32Array(n)
  for(let j=0;j<n;j++){sin[j]=Math.sin(j*tau/n);cos[j]=Math.cos(j*tau/n)}
  for(let j=0;j<61;j++){
    const r=5+103*rand()**1.74,a=(rand()-.5)*2.76
    const x=Math.round(Math.cos(a)*r),z=Math.round(Math.sin(a)*r)
    const f=.19/(.65+Math.sqrt(r/34)),sx=f*x/r,sz=f*z/r,b=rand()*n|0
    for(let iy=0;iy<n;iy++){
      let k=(n*110+iy*z+b)%n
      for(let i=iy*n,e=i+n;i<e;i++){
        dx[i]+=cos[k]*sx;dy[i]+=cos[k]*sz
        k+=x
        if(k>=n)k%=n
      }
    }
  }
  function voronoi(count,channel){
    const nodes=new Float32Array(count*count*2)
    for(let j=0;j<nodes.length;j++)nodes[j]=.054+.89*rand()
    for(let y=0;y<n;y++)for(let x=0;x<n;x++){
      const mx=(x*count/n)+.219*sin[(y*7)%n]+.064*sin[(x*27+y*16)%n]
      const my=(y*count/n)+.218*cos[(x*5)%n]+.063*cos[(x*14+y*19)%n]
      const u=Math.floor(mx),v=Math.floor(my)
      let near=100,far=100
      for(let iy=v-1;iy<=v+1;iy++)for(let ix=u-1;ix<=u+1;ix++){
        const i=2*(((iy+count)%count)*count+(ix+count)%count)
        const a=ix+nodes[i]-mx,b=iy+nodes[i+1]-my,r=a*a+b*b
        if(r<near){far=near;near=r}else if(r<far)far=r
      }
      const gap=Math.sqrt(far)-Math.sqrt(near)
      data[4*(y*n+x)+channel]=Math.round(255*Math.exp(-gap*(channel===2?11.:7.)))
    }
  }
  voronoi(12,2);voronoi(29,3)
  for(let i=0;i<n*n;i++){
    data[4*i]=Math.max(0,Math.min(255,128+dx[i]*71))
    data[4*i+1]=Math.max(0,Math.min(255,128+dy[i]*108))
  }
  return {image:{data,width:n,height:n}}
}
