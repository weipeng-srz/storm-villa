// Read-only audit. Run from storm-villa with Node 22. No renderer or bake.
// node mac/Tools/botany-check.mjs path/to/current.app [path/to/previous.app]
// Both paths also accept a Contents/Resources directory or an unpacked scene.
// Use the original garden and forest constructors unless a baseline is specified.
import fs from 'node:fs'
import {resolve,join} from 'node:path'
import {createHash} from 'node:crypto'
import {strict as assert} from 'node:assert'

const hosts=['Windward cliff palms','Palms behind the villa','Court planters','Tropical courtyard',
  'Terrace stair garden','North forest understory','East forest understory']
const crowns=hosts.filter(n=>n!=='Terrace stair garden').map(n=>n+' · feather and fan crowns')
const canopy=[...Array.from({length:7},(_,i)=>'Sea cliff · low sprays '+(i+1)),
  'Salt-tolerant shrubs at the infinity edge','Court west · sea grape and ginger',
  'Court east · fine leaves by the first landing','Court east · low thickets by the stair lamps',
  'Terrace steps · windward sprays','Terrace steps · island shrubs and rosettes',
  'Pool overlook · white bird of paradise']
const grove=['Tea room parapet · fig and Japanese pittosporum','East court · fukugi',
  'Garden windows · evergreen island trees','Sunken garden · figs and Garcinia',
  'Bath court · upper branches','North ridge · exposed broadleaf crowns','East ridge · emergent fig']
const ridges=['Lower island forest · 1','Lower island forest · 2','Lower island forest · 3',
  'Lower island forest · 4',...Array.from({length:5},(_,i)=>'Upper island forest · '+(i+1))]
const cliff='Windward escarpment · exposed rock'
const windbreak=Array.from({length:35},(_,i)=>'Windbreak · '+(1+Math.floor(i/5))+' / '+(1+i%5))
// Independent constructor counts for this revision. The audit below derives
// its own counts from the selected artifact and never emits geometry.
const expected={canopy:222262,grove:52707,ridge:249644,windbreak:341484,fernPinnae:70649,pinnae:51449,fanSegments:921,featherFronds:770,frondCards:0}

// Fixed XZ footprints, in metres. Y gates prevent overhanging storeys from
// sharing a sample. Court and pool limits are the soil patches in garden.js.
const plots={
  courtWest:[.026,3.93,-4.862,-2.676,1.15,3.65],
  courtEast:[7.16,15.22,-4.87,-3.003,.97,3.78],
  poolGarden:[13.278,15.261,.105,8.99,.49,5],
  sunkenGarden:[10.68,12.89,9.15,13.42,.1,4.35],
  parapet:[1,5.8,-11.3,-10.35,4.69,7.3],
  stairRight:[8.5,10.58,8.96,13.5,.15,5.7],
  cliffWest:[-4,-.3,-11.75,-2,-6.5,3.35]
}
const method=[
  'One indexed sheet per unit, rest pose. Exclude backs, rims, stems, flowers and family 5 crown masses.',
  'Palm pinnae, fan segments and legacy whole-frond cards are separate. featherFronds counts only axes with actual pinnae.',
  'Plots compare species 1, 3, 4 and 5 in the seven original hosts plus Canopy, Grove and Windbreak. Exclude palms, fern fronds and individual fern pinnae, grasses, orchids and secondary batches.',
  'Assign by first row centre in [xmin,xmax,zmin,zmax,ymin,ymax], lower inclusive, upper exclusive. Density = count / XZ area.',
  'Length is the 3D polyline through row centres. Width is the largest sampled straight span across a row. Median in cm.',
  'Masked sheets measure the mesh envelope before alpha discard. No pixel coverage or occupied leaf area is inferred.',
  'contourOnly omits atlas cutouts (species 1–3 on layer 0) and shader-split leaves (species 5). Tiny age-related edge tears are ignored.'
]
const round=v=>Math.round(v*1000)/1000
const ratio=(after,before)=>before>0&&after!=null?round(after/before):null
const sample=()=>({length:[],width:[],masked:0})
const byPlot=fn=>Object.fromEntries(Object.keys(plots).map(key=>[key,fn(key)]))
function median(a){
  if(!a.length)return null
  a.sort((x,y)=>x-y)
  return round(50*(a[(a.length-1)>>1]+a[a.length>>1]))
}
function describe(s){
  return {count:s.length.length,masked:s.masked,medianLengthCm:median(s.length),medianWidthCm:median(s.width)}
}

// A folded blade can end in one vertex. Even-width rows on distant palms
// lack a central sample, so take the midpoint of their two inner vertices.
function measure(g,start,end){
  const {p,stride,v}=g
  let x,y,z,lastX,lastY,lastZ,length=0,width=0,i=start,rows=0,prev=-1
  while(i<end){
    const t=v(i)
    assert(t>prev&&t<=1,'Invalid longitudinal UV in '+g.name)
    let j=i+1
    while(j<end&&v(j)===t)j++
    const a=i*stride,b=(j-1)*stride
    const left=((i+j-1)>>1)*stride,right=((i+j)>>1)*stride
    const cx=(p[left]+p[right])/2,cy=(p[left+1]+p[right+1])/2,cz=(p[left+2]+p[right+2])/2
    width=Math.max(width,Math.hypot(p[b]-p[a],p[b+1]-p[a+1],p[b+2]-p[a+2]))
    if(rows)length+=Math.hypot(cx-lastX,cy-lastY,cz-lastZ)
    else{x=cx;y=cy;z=cz}
    lastX=cx;lastY=cy;lastZ=cz;prev=t;rows++;i=j
  }
  assert(rows>=2&&prev===1&&length>0&&width>0&&Number.isFinite(length+width),'Invalid blade in '+g.name)
  return {x,y,z,length,width}
}

// Bed.patch, the tapered sprigs and palm pinnae append a contiguous block
// of vertices and faces per surface. The next block starts with a triangle
// entirely beyond the current high-water mark. Validate this assumption
// against the index stream, including cross-batch and orphaned vertices.
function sheets(g,visit){
  const used=new Uint8Array(g.n),idx=g.indices
  let start=0,high=-1
  for(let k=0;k<idx.length;k+=3){
    const a=idx[k]-g.offset,b=idx[k+1]-g.offset,c=idx[k+2]-g.offset
    const lo=Math.min(a,b,c),hi=Math.max(a,b,c)
    if(lo>high){
      if(start<=high)visit(start,high+1)
      assert.equal(lo,high+1,'Non-contiguous sheet in '+g.name)
      start=lo
    }
    if(lo<start||hi>=g.n||a===b||a===c||b===c)throw Error('Invalid triangle in '+g.name)
    used[a]=used[b]=used[c]=1
    high=Math.max(high,hi)
  }
  assert(high===g.n-1&&!used.includes(0),'Orphaned vertex in '+g.name)
  visit(start,g.n)
}

function survey(){
  const samples={canopy:sample(),grove:sample(),ridge:sample(),windbreak:sample(),fernPinnae:sample(),pinnae:sample(),fanSegments:sample(),frondCards:sample()}
  const areas=byPlot(sample),contours=byPlot(sample),batches={}
  let featherFronds=0
  function add(g){
    const source=canopy.includes(g.name)?'canopy':grove.includes(g.name)?'grove':ridges.includes(g.name)?'ridge':windbreak.includes(g.name)?'windbreak':g.name.endsWith(' · fern pinnae')?'fernPinnae':null
    let previous=-1,previousSize=0,legacyPinna=false,units=0
    sheets(g,(first,end)=>{
      const kind=g.kind(first),layer=g.layer(first),size=end-first
      const newRun=previous!==kind
      // Legacy fan and feather patches both use species 6. Their preceding
      // petiole is a 6×5 grid for a fan and a 6×18 grid for a feather.
      if(kind===6&&layer===0&&newRun){
        assert(previous===10&&[30,108].includes(previousSize),'Unknown legacy rachis in '+g.name)
        legacyPinna=previousSize===108
      }
      previous=kind;previousSize=size
      if(kind>6||layer===2||layer===3)return
      for(let i=first+1;i<end;i++){
        if(g.kind(i)!==kind||g.layer(i)!==layer)throw Error('Mixed surface in '+g.name)
      }
      const {x,y,z,length,width}=measure(g,first,end)
      const masked=(layer===0&&kind<4)||kind===5
      const record=s=>{
        s.length.push(length);s.width.push(width)
        if(masked)s.masked++
      }
      units++
      if(kind===0){
        record(samples.frondCards)
      }else if(kind===6){
        assert([0,4,5].includes(layer),'Unknown palm layer')
        const pinna=layer===4||(layer===0&&legacyPinna)
        if(pinna&&newRun)featherFronds++
        record(pinna?samples.pinnae:samples.fanSegments)
      }else{
        if(source)record(samples[source])
        if(kind===2||source==='fernPinnae'||source==='ridge')return
        for(const key in areas){
          const [l,r,back,front,low,high]=plots[key]
          if(x>=l&&x<r&&z>=back&&z<front&&y>=low&&y<high){
            record(areas[key])
            if(!masked)record(contours[key])
          }
        }
      }
    })
    batches[g.name]=units
  }
  function finish(){
    const result=Object.fromEntries(Object.entries(samples).map(([k,s])=>[k,describe(s)]))
    const counts=Object.fromEntries(Object.entries(result).map(([k,v])=>[k,v.count]))
    counts.featherFronds=featherFronds
    const regions=sets=>byPlot(k=>{
      const [l,r,b,f]=plots[k],area=(r-l)*(f-b)
      return {...describe(sets[k]),areaM2:round(area),unitsPerM2:round(sets[k].length.length/area)}
    })
    return {counts,measurements:result,regions:regions(areas),contourOnly:regions(contours),batches}
  }
  return {add,finish}
}

function bytes(fd,offset,n){
  const data=Buffer.allocUnsafeSlow(n)
  let done=0
  while(done<n){
    const count=fs.readSync(fd,data,done,n-done,offset+done)
    assert(count,'Unexpected end of binary geometry')
    done+=count
  }
  return data
}
function verifyManifest(root,manifest){
  const buf=Buffer.allocUnsafe(1<<20)
  for(const name of ['vertices.dat','triangles.dat','scene.json']){
    const fd=fs.openSync(join(root,name),'r'),hash=createHash('sha256')
    try{
      let n
      while((n=fs.readSync(fd,buf,0,buf.length,null)))hash.update(buf.subarray(0,n))
    }finally{fs.closeSync(fd)}
    assert.equal(hash.digest('hex'),manifest.resources['Resources/'+name],'Manifest mismatch for '+name)
  }
}
function packaged(path){
  const bundle=resolve(path,'Contents/Resources')
  const root=fs.existsSync(bundle)?bundle:resolve(path)
  const idFile=join(root,'build.json')
  const manifest=fs.existsSync(idFile)?JSON.parse(fs.readFileSync(idFile,'utf8')):null
  if(manifest)verifyManifest(root,manifest)
  const scene=JSON.parse(fs.readFileSync(join(root,'scene.json'),'utf8'))
  assert.equal(scene.stride,48,'Unknown MeshVertex layout')
  const vb=fs.openSync(join(root,'vertices.dat'),'r'),ib=fs.openSync(join(root,'triangles.dat'),'r')
  const audit=survey(),found=new Set(),selected=new Set([...hosts,...canopy,...grove,...crowns,...ridges,...windbreak,cliff])
  let offset=0,index=0
  try{
    assert.equal(fs.fstatSync(vb).size,scene.nv*48,'Vertex stream size')
    assert.equal(fs.fstatSync(ib).size,scene.ni*4,'Index stream size')
    for(const {name,base:n,first,count,family} of scene.groups){
      assert(first===index&&count%3===0&&Number.isSafeInteger(n)&&n>0&&count>0,'Invalid scene range '+name)
      if(selected.has(name)||name.endsWith(" · fern pinnae")){
        assert(!found.has(name),'Repeated batch '+name)
        found.add(name)
        assert.equal(family,name===cliff?5:4,'Unexpected family for '+name)
        const data=bytes(vb,offset*48,n*48)
        const p=new Float32Array(data.buffer),indices=new Uint32Array(bytes(ib,first*4,count*4).buffer)
        for(let i=0;i<n;i++){
          const j=12*i
          if(data.readUInt16LE(i*48+12)!==family||!Number.isFinite(p[j]+p[j+1]+p[j+2]))throw Error('Invalid vertex in '+name)
        }
        const g={name,n,p,stride:12,indices,offset,v:i=>p[i*12+7],kind:i=>data[48*i+32],layer:i=>data[48*i+39]}
        if(name===cliff){
          sheets(g,()=>{})
          for(let j=0;j<n;j++)assert.equal(g.kind(j),0,'Unexpected crown shell on bluff')
        }
        else audit.add(g)
      }
      offset+=n;index+=count
    }
    assert(offset===scene.nv&&index===scene.ni,'Incomplete scene ranges')
    for(const name of hosts)assert(found.has(name),'Missing original batch '+name)
  }finally{fs.closeSync(vb);fs.closeSync(ib)}
  return {root,build:manifest?.id??null,manifestChecked:!!manifest,
    missing:[...selected].filter(name=>!found.has(name)),...audit.finish()}
}

async function original(){
  // This fallback creates just the unchanged original garden and forest.
  // Explicitly passing an earlier app instead needs no repository modules.
  if(!globalThis.AbortController)throw Error('Use Node 22 for the in-memory baseline or pass the previous app as the second argument.')
  const {Scene}=await import('three')
  const {garden}=await import('../Scene/garden.js')
  const {forest}=await import('../Scene/forest.js')
  const scene=new Scene(),audit=survey()
  for(const {name,geometry:g} of [...garden(scene,{}),...forest(scene,{})]){
    if(!hosts.includes(name))continue
    const {position,skin,incident,uv}=g.attributes
    audit.add({name,n:position.count,p:position.array,stride:3,indices:g.index.array,offset:0,
      v:i=>uv.getY(i),kind:i=>skin.array[i*4],layer:i=>incident.array[i*4+3]})
  }
  return {root:'Original garden.js and forest.js (in-memory reference)',...audit.finish()}
}

async function main(){
  const args=process.argv.slice(2)
  const paths=args.filter(s=>!s.startsWith('--'))
  const help='node mac/Tools/botany-check.mjs <app or Resources> [previous app or Resources | --source-baseline] [--json] [--report]'
  if(args.includes('--help')){
    console.log(help+'\nDefault reference: construct the original garden and forest in memory (Node 22).\n--report permits revision count differences. Binary validation always runs.')
    return
  }
  const source=args.includes('--source-baseline')
  assert(paths.length>0&&paths.length<=(source?1:2)&&args.every(s=>!s.startsWith('--')||
    ['--json','--report','--source-baseline'].includes(s)),help)
  const current=packaged(paths[0])
  if(process.env.EXPECTED_BUILD)assert.equal(current.build,process.env.EXPECTED_BUILD,'Unexpected current build ID')
  const reference=paths[1]
  const baseline=reference?packaged(reference):await original()
  const mismatches=Object.keys(expected).filter(k=>current.counts[k]!==expected[k])
  const compareRegions=key=>byPlot(k=>{
    const a=baseline[key][k],b=current[key][k]
    return {densityRatio:ratio(b.count,a.count),lengthRatio:ratio(b.medianLengthCm,a.medianLengthCm),
      widthRatio:ratio(b.medianWidthCm,a.medianWidthCm)}
  })
  const counts=Object.fromEntries(Object.keys(expected).map(k=>[k,{baseline:baseline.counts[k],
    current:current.counts[k],ratio:ratio(current.counts[k],baseline.counts[k]),expected:expected[k]}]))
  const passed=!current.missing.length&&!mismatches.length
  const changes=compareRegions('regions'),contourChanges=compareRegions('contourOnly')
  const report={passed,mismatches,counts,plots,changes,contourChanges,method,baseline,current}
  if(args.includes('--json'))console.log(JSON.stringify(report,null,2))
  else{
    console.log('Current',current.root,current.build??'(no build manifest)','\nBaseline',baseline.root)
    console.table(counts)
    const compare=(a,b)=>a==null||b==null?'n/a':a+' → '+b
    console.table(Object.fromEntries(Object.entries(current.measurements).map(([key,m])=>{
      const ref=baseline.measurements[key]
      return [key,{baselineLengthCm:ref.medianLengthCm,currentLengthCm:m.medianLengthCm,
        baselineWidthCm:ref.medianWidthCm,currentWidthCm:m.medianWidthCm}]
    })))
    console.table(byPlot(k=>{
      const a=baseline.regions[k],b=current.regions[k]
      return {units:compare(a.count,b.count),perM2:compare(a.unitsPerM2,b.unitsPerM2),
        densityRatio:changes[k].densityRatio,medianLengthCm:compare(a.medianLengthCm,b.medianLengthCm),
        medianWidthCm:compare(a.medianWidthCm,b.medianWidthCm),masked:compare(a.masked,b.masked)}
    }))
    console.log(method.join('\n'))
    if(current.missing.length)console.error('Missing batches',current.missing)
    console.log(passed?'Botany counts verified':'Different revision or incomplete geometry. Mismatches: '+mismatches.join(', '))
  }
  if(!passed&&!args.includes('--report'))process.exitCode=1
}
main().catch(error=>{console.error('Botany audit failed:',error.message);process.exitCode=1})
