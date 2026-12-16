// Read-only audit. Run from storm-villa with Node >= 22 (package.json engines). No renderer or bake.
// node mac/Tools/botany-check.mjs path/to/current.app [path/to/previous.app]
// Both paths also accept a Contents/Resources directory; --allow-unpacked is
// required for an unpacked scene without build.json (manifest verification is
// then explicitly skipped). A missing build.json otherwise fails the audit.
// By default the reference is the full botany bake chain built in memory from
// the current sources; an earlier app can be passed explicitly instead.
// --source-baseline selects the source reference explicitly (and cannot be
// combined with a previous app path). --report prints count/measurement
// differences without failing; missing current geometry, an incomplete source
// reference and manifest problems still fail. --expected <json> adds an
// optional fixed count pin; the source chain itself is the refreshable
// reference, so legitimate botany source changes do not need a code edit here.
import fs from 'node:fs'
import {resolve,join} from 'node:path'
import {createHash} from 'node:crypto'
import {strict as assert} from 'node:assert'

const NODE_MIN=22
const nodeVersion=process.versions.node
const nodeMajor=Number(nodeVersion.split('.')[0])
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
const selectedNames=[...hosts,...canopy,...grove,...crowns,...ridges,...windbreak,cliff]
const selected=new Set(selectedNames)
const isSelected=name=>selected.has(name)||name.endsWith(' · fern pinnae')
const countKeys=['canopy','grove','ridge','windbreak','fernPinnae','pinnae','fanSegments','featherFronds','frondCards']
// These selected batches are populated by design. frondCards is the only
// count allowed to be zero (legacy palm fronds are stripped by palms()).
const mustBePositive=['canopy','grove','ridge','windbreak','fernPinnae','pinnae','fanSegments','featherFronds']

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
  'contourOnly omits atlas cutouts (species 1–3 on layer 0) and shader-split leaves (species 5). Tiny age-related edge tears are ignored.',
  'The default reference constructs the same source bake chain as bake.mjs (estate, gym, …, palms, canopy, grove, ridge, bluffGarden, laminae, pinnae) in memory, so count changes in the botany sources refresh the reference automatically. ratio = current/baseline and is null, never 0, when the baseline count is 0. An optional pinned count file (--expected) can assert a fixed revision.'
]
const round=v=>Math.round(v*1000)/1000
const ratio=(after,before)=>before>0&&after!=null&&Number.isFinite(before)&&Number.isFinite(after)?round(after/before):null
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
  assert(idx&&idx.length%3===0,'Non-triangular index stream in '+g.name)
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
  assert(manifest&&typeof manifest==='object'&&manifest.resources&&typeof manifest.resources==='object',
    'Invalid build.json manifest (missing resources)')
  const buf=Buffer.allocUnsafe(1<<20)
  for(const name of ['vertices.dat','triangles.dat','scene.json']){
    const want=manifest.resources['Resources/'+name]
    assert(typeof want==='string'&&want.length,'Manifest has no hash for '+name)
    const fd=fs.openSync(join(root,name),'r'),hash=createHash('sha256')
    try{
      let n
      while((n=fs.readSync(fd,buf,0,buf.length,null)))hash.update(buf.subarray(0,n))
    }finally{fs.closeSync(fd)}
    assert.equal(hash.digest('hex'),want,'Manifest mismatch for '+name)
  }
}
function packaged(path,{role='Current',allowUnpacked=false}={}){
  const bundle=resolve(path,'Contents/Resources')
  const root=fs.existsSync(bundle)?bundle:resolve(path)
  const idFile=join(root,'build.json')
  let manifest=null
  if(fs.existsSync(idFile)){
    let text
    try{text=fs.readFileSync(idFile,'utf8')}catch(error){throw Error(`${role} build.json is unreadable: ${error.message}`)}
    try{manifest=JSON.parse(text)}catch(error){throw Error(`${role} build.json is not valid JSON: ${error.message}`)}
    verifyManifest(root,manifest)
  }else if(!allowUnpacked){
    throw Error(`${role} has no build.json manifest (${root}); pass --allow-unpacked only for an unpacked scene`)
  }
  let scene
  try{scene=JSON.parse(fs.readFileSync(join(root,'scene.json'),'utf8'))}catch(error){throw Error(`${role} scene.json is unreadable: ${error.message}`)}
  assert.equal(scene.stride,48,'Unknown MeshVertex layout')
  const vb=fs.openSync(join(root,'vertices.dat'),'r'),ib=fs.openSync(join(root,'triangles.dat'),'r')
  const audit=survey(),found=new Set()
  let offset=0,index=0
  try{
    assert.equal(fs.fstatSync(vb).size,scene.nv*48,'Vertex stream size')
    assert.equal(fs.fstatSync(ib).size,scene.ni*4,'Index stream size')
    for(const {name,base:n,first,count,family} of scene.groups){
      assert(first===index&&count%3===0&&Number.isSafeInteger(n)&&n>0&&count>0,'Invalid scene range '+name)
      if(isSelected(name)){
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
  return {root,kind:'app',build:manifest?.id??null,manifestChecked:!!manifest,
    missing:selectedNames.filter(name=>!found.has(name)),...audit.finish()}
}

function requireNode(){
  if(!Number.isFinite(nodeMajor)||nodeMajor<NODE_MIN)
    throw Error(`botany-check requires Node >= ${NODE_MIN} (package.json engines); found v${nodeVersion}`)
}

// World-space position array for a source mesh, matching bake.mjs's
// applyMatrix4 of the mesh's matrixWorld. Most batches are identity.
function worldPositions(mesh){
  const position=mesh.geometry.attributes.position,e=mesh.matrixWorld.elements
  const identity=e[0]===1&&e[1]===0&&e[2]===0&&e[4]===0&&e[5]===1&&e[6]===0&&e[8]===0&&e[9]===0&&e[10]===1&&e[12]===0&&e[13]===0&&e[14]===0&&e[3]===0&&e[7]===0&&e[11]===0&&e[15]===1
  if(identity)return position.array
  const src=position.array,n=position.count,out=new Float32Array(n*3)
  for(let i=0;i<n;i++){
    const x=src[3*i],y=src[3*i+1],z=src[3*i+2]
    out[3*i]=e[0]*x+e[4]*y+e[8]*z+e[12]
    out[3*i+1]=e[1]*x+e[5]*y+e[9]*z+e[13]
    out[3*i+2]=e[2]*x+e[6]*y+e[10]*z+e[14]
  }
  return out
}

// Build the same botany-relevant bake chain as bake.mjs in memory from the
// current sources. This is the default reference so canopy, grove, ridge,
// windbreak, palm crowns and fern pinnae have like-for-like baselines.
async function sourceBaseline(){
  requireNode()
  const {Scene}=await import('three')
  const [
    {estate},{gym},{linen},{kitchen},{lived},{gallery},{masonry},
    {palms},{ferns},{orchids},{monstera},{canopy:canopyModel},{grove:groveModel},
    {ridge:ridgeModel},{bluffGarden},{parapet},{margin},{laminae},{pinnae}
  ]=await Promise.all([
    import('../Scene/estate.js'),import('../Models/Gym.js'),import('../Models/Linen.js'),
    import('../Models/Kitchen.js'),import('../Models/Lived.js'),import('../Models/Gallery.js'),
    import('../Models/Masonry.js'),import('../Models/Palms.js'),import('../Models/Ferns.js'),
    import('../Models/Orchids.js'),import('../Models/Monstera.js'),import('../Models/Canopy.js'),
    import('../Models/Grove.js'),import('../Models/Ridge.js'),import('../Models/BluffGarden.js'),
    import('../Models/Parapet.js'),import('../Models/Margin.js'),import('../Models/Lamina.js'),
    import('../Models/Pinnae.js')
  ])
  const scene=new Scene(),U={lamps:{value:[]}}
  estate(scene,U)
  gym(scene,U)
  linen(scene,U)
  kitchen(scene,U)
  lived(scene,U)
  gallery(scene,U)
  masonry(scene,U)
  palms(scene,U)
  ferns(scene,U)
  orchids(scene,U)
  monstera(scene,U)
  canopyModel(scene,U)
  groveModel(scene,U)
  ridgeModel(scene,U)
  bluffGarden(scene,U)
  parapet(scene,U)
  margin(scene,U)
  laminae(scene)
  pinnae(scene)
  scene.updateMatrixWorld(true)
  const audit=survey(),found=new Set()
  scene.traverse(m=>{
    if(!m.isMesh||!m.visible)return
    const name=m.name
    if(!isSelected(name))return
    assert(!found.has(name),'Repeated batch '+name)
    found.add(name)
    const a=m.geometry.attributes,n=a.position.count
    const indices=m.geometry.index?.array
    assert(indices,'Unindexed batch '+name)
    if(name===cliff)assert(a.habit,'Missing bluff habit attribute in '+name)
    else assert(a.skin&&a.incident&&a.uv,'Missing botany attributes in '+name)
    // bake.mjs stores the first component of tint/skin/habit as a byte and
    // the fourth component of incident as the layer byte. Match it exactly.
    const colour=a.tint||a.skin||a.habit,incident=a.incident
    const toByte=v=>Math.round(Math.min(1,Math.max(0,v))*255)
    const g={name,n,p:worldPositions(m),stride:3,indices,offset:0,
      v:i=>a.uv?a.uv.getY(i):0,
      kind:i=>colour?toByte(colour.getX(i)):0,
      layer:i=>incident?toByte(incident.getComponent(i,3)):0}
    if(name===cliff){
      sheets(g,()=>{})
      for(let j=0;j<n;j++)assert.equal(g.kind(j),0,'Unexpected crown shell on bluff')
    }
    else audit.add(g)
  })
  return {root:'Source bake chain (estate, gym, …, palms, canopy, grove, ridge, bluffGarden, laminae, pinnae) in memory',
    kind:'source',build:null,manifestChecked:false,
    missing:selectedNames.filter(name=>!found.has(name)),...audit.finish()}
}

function describeFailure(f){
  return `  [${f.kind}] ${f.message}`
}

// Optional fixed revision pin. Accepts a flat {countName: number} object or
// the current.counts object from a previous --json report. The default
// reference is the full source bake chain, so a pin is only needed when a
// revision must be frozen independently of the sources.
function loadPin(path){
  let raw
  try{raw=JSON.parse(fs.readFileSync(path,'utf8'))}catch(error){
    if(error.code==='ENOENT')throw Error('Expected pin file not found: '+path)
    throw Error('Expected pin '+path+' is not valid JSON: '+error.message)
  }
  let source=raw&&typeof raw==='object'?(raw.current?.counts??raw):null
  if(source&&typeof source.counts==='object'&&source.counts!==null&&typeof source.counts[countKeys[0]]==='number')source=source.counts
  if(!source||typeof source!=='object')throw Error('Expected pin '+path+' must contain count fields')
  const pin={}
  for(const k of countKeys){
    if(!Object.prototype.hasOwnProperty.call(source,k))continue
    const v=source[k]
    if(typeof v!=='number'||!Number.isFinite(v)||v<0||!Number.isInteger(v))
      throw Error(`Expected pin ${path}: invalid count for ${k}: ${JSON.stringify(v)}`)
    pin[k]=v
  }
  if(!Object.keys(pin).length)throw Error(`Expected pin ${path}: no known count keys (${countKeys.join(', ')})`)
  return pin
}

async function main(){
  const args=process.argv.slice(2)
  const help=[
    'node mac/Tools/botany-check.mjs <app or Resources> [previous app or Resources] [--source-baseline] [--report] [--allow-unpacked] [--expected <json>] [--json]',
    'Default reference: build the full botany bake chain from the current sources in memory (Node >= 22).',
    '--source-baseline  explicitly select the in-memory source reference (default; cannot be combined with a previous app path).',
    '--report           treat count/measurement differences and an incomplete previous-app baseline as report-only; missing current geometry, invalid binaries, manifest failures and an incomplete source reference still exit non-zero.',
    '--allow-unpacked   allow a scene directory without build.json (manifest verification skipped; do not use for release checks).',
    '--expected <json>  also require current counts to match a pinned JSON object (flat counts or a previous report\'s current.counts).',
    'Without a previous app, a source reference is compared like-for-like: canopy, grove, ridge, windbreak, pinnae and fern pinnae must all have baseline batches.',
    'With a previous app, count/measurement differences are reported as revision deltas and do not fail (unless the baseline is incomplete or not comparable).',
    'ratio = current / baseline and is null (never 0) when the baseline count is 0.'
  ].join('\n')
  if(args.includes('--help')||args.includes('-h')){console.log(help);return}
  requireNode()
  let reportOnly=false,allowUnpacked=false,forceSource=false,json=false,pinPath=null
  const paths=[]
  for(let i=0;i<args.length;i++){
    const arg=args[i]
    if(arg==='--json')json=true
    else if(arg==='--report')reportOnly=true
    else if(arg==='--source-baseline')forceSource=true
    else if(arg==='--allow-unpacked')allowUnpacked=true
    else if(arg==='--expected'){
      if(i+1>=args.length)throw Error('--expected needs a JSON pin file.\n'+help)
      pinPath=args[++i]
    }
    else if(arg.startsWith('--expected='))pinPath=arg.slice('--expected='.length)
    else if(arg.startsWith('-'))throw Error('Unknown option(s): '+arg+'\n'+help)
    else paths.push(arg)
  }
  if(!paths.length)throw Error('Missing current app or Resources path.\n'+help)
  if(paths.length>2)throw Error('Expected at most a current and a previous path.\n'+help)
  if(forceSource&&paths.length>1)throw Error('--source-baseline cannot be combined with a previous app path.\n'+help)
  const useSource=forceSource||paths.length===1
  const pin=pinPath?loadPin(pinPath):null
  const current=packaged(paths[0],{role:'Current',allowUnpacked})
  if(process.env.EXPECTED_BUILD){
    if(!current.build)throw Error('EXPECTED_BUILD is set but the current artifact has no build.json manifest')
    if(current.build!==process.env.EXPECTED_BUILD)
      throw Error(`Unexpected current build ID: ${current.build} (expected ${process.env.EXPECTED_BUILD})`)
  }
  const baseline=useSource?await sourceBaseline():packaged(paths[1],{role:'Baseline',allowUnpacked})

  const failures=[]
  const fail=(kind,code,message)=>failures.push({kind,code,message})
  const keys=countKeys
  const mismatches=keys.filter(k=>current.counts[k]!==baseline.counts[k])
  const pinMismatches=pin?Object.keys(pin).filter(k=>current.counts[k]!==pin[k]):[]
  const measurementDiffs=[]
  function measureDiff(label,a,b,includeCount=true){
    if(!a||!b){measurementDiffs.push(`${label}: missing measurement`);return}
    if(includeCount&&a.count!==b.count)measurementDiffs.push(`${label}: count ${a.count} → ${b.count}`)
    if(a.masked!==b.masked)measurementDiffs.push(`${label}: masked ${a.masked} → ${b.masked}`)
    for(const [field,tolerance] of [['medianLengthCm',.02],['medianWidthCm',.02]]){
      const x=a[field],y=b[field]
      if(x==null||y==null){if(x!==y)measurementDiffs.push(`${label}: ${field} ${x} → ${y}`)}
      else if(Math.abs(x-y)>tolerance)measurementDiffs.push(`${label}: ${field} ${x} → ${y}`)
    }
  }

  // Structural / trust failures. These always fail, even with --report.
  if(current.missing.length)fail('fatal','current-missing','Current artifact is missing selected batches: '+current.missing.join(', '))
  for(const k of mustBePositive)if((current.counts[k]??0)<=0)
    fail('fatal','current-empty',`Current ${k} count is ${current.counts[k]??0}; selected geometry must be populated`)

  if(useSource){
    // The source reference must be like-for-like; its own gaps are fatal.
    if(baseline.missing.length)
      fail('fatal','baseline-incomplete','Source reference is missing selected batches, so it is not a like-for-like baseline: '+baseline.missing.join(', '))
    for(const k of mustBePositive)if((baseline.counts[k]??0)<=0)
      fail('fatal','baseline-zero',`Source reference is not comparable: ${k} baseline count is ${baseline.counts[k]??0}; selected geometry must be populated`)
    for(const k of mismatches)
      fail('revision','current-source',`Current ${k} count ${current.counts[k]} != source reference ${baseline.counts[k]}`)
    for(const k of Object.keys(current.measurements))measureDiff(k,baseline.measurements[k],current.measurements[k],false)
    for(const [group,label] of [['regions','region'],['contourOnly','contour']])
      for(const plot of Object.keys(plots))measureDiff(`${label}:${plot}`,baseline[group][plot],current[group][plot],true)
    if(measurementDiffs.length)
      fail('revision','current-measure','Current measurements differ from the source reference:\n    '+measurementDiffs.join('\n    '))
  }else{
    // A previous-app baseline may legitimately differ in counts, but it has
    // to be comparable; otherwise the ratios would be misleading.
    if(baseline.missing.length)
      fail('revision','baseline-incomplete','Previous-app baseline is not comparable; missing selected batches: '+baseline.missing.join(', '))
    for(const k of mustBePositive)if((baseline.counts[k]??0)<=0)
      fail('revision','baseline-zero',`Previous-app baseline is not comparable: ${k} baseline count is ${baseline.counts[k]??0}; ratio is not comparable`)
  }

  // Revision differences. --report keeps these visible without failing.
  for(const k of pinMismatches)fail('revision','current-pin',`Current ${k} count ${current.counts[k]} != pinned ${pin[k]}`)

  const counts=Object.fromEntries(keys.map(k=>{
    const before=baseline.counts[k]??0,after=current.counts[k]??0
    const ratioStatus=before<=0?(after<=0?'both-zero':'zero-baseline'):'ok'
    const entry={baseline:before,current:after,ratio:ratio(after,before),
      ratioStatus,comparable:ratioStatus!=='zero-baseline'}
    if(pin&&Object.prototype.hasOwnProperty.call(pin,k))entry.expected=pin[k]
    return [k,entry]
  }))
  const compareRegions=key=>byPlot(k=>{
    const a=baseline[key][k],b=current[key][k]
    return {densityRatio:ratio(b.count,a.count),lengthRatio:ratio(b.medianLengthCm,a.medianLengthCm),
      widthRatio:ratio(b.medianWidthCm,a.medianWidthCm),baselineCount:a.count,currentCount:b.count,
      comparable:!(a.count<=0&&b.count>0)}
  })
  const changes=compareRegions('regions'),contourChanges=compareRegions('contourOnly')
  const matchesReference=mismatches.length===0&&measurementDiffs.length===0
  const fatal=failures.some(f=>f.kind==='fatal'),revision=failures.some(f=>f.kind==='revision')
  const passed=failures.length===0
  const exitCode=fatal||(revision&&!reportOnly)?1:0
  const audit={passed,exitCode,reportOnly,matchesReference,matchesPin:!pin||pinMismatches.length===0,
    failures,mismatches,pinMismatches,measurementDiffs,pinned:pin,
    node:nodeVersion,baselineKind:baseline.kind,baselineManifestChecked:baseline.manifestChecked,
    currentManifestChecked:current.manifestChecked,counts,plots,changes,contourChanges,method,baseline,current}

  if(json){
    console.log(JSON.stringify(audit,null,2))
  }else{
    console.log('Current',current.root,current.build??'(no build manifest)',current.manifestChecked?'(manifest verified)':'(manifest NOT verified)')
    console.log('Baseline',baseline.root,baseline.kind==='source'
      ?'(source reference)'
      :`${baseline.build??'(no build manifest)'} ${baseline.manifestChecked?'(manifest verified)':'(manifest NOT verified)'}`)
    console.table(Object.fromEntries(Object.entries(counts).map(([k,v])=>[k,
      {baseline:v.baseline,current:v.current,ratio:v.ratio,status:v.ratioStatus,
        ...(Object.prototype.hasOwnProperty.call(v,'expected')?{expected:v.expected}:{})}])))
    const compare=(a,b)=>a==null||b==null?'n/a':a+' → '+b
    console.table(Object.fromEntries(Object.entries(current.measurements).map(([key,m])=>{
      const ref=baseline.measurements[key]
      return [key,{baselineLengthCm:ref?.medianLengthCm,currentLengthCm:m.medianLengthCm,
        baselineWidthCm:ref?.medianWidthCm,currentWidthCm:m.medianWidthCm}]
    })))
    console.table(byPlot(k=>{
      const a=baseline.regions[k],b=current.regions[k]
      return {units:compare(a.count,b.count),perM2:compare(a.unitsPerM2,b.unitsPerM2),
        densityRatio:changes[k].densityRatio,medianLengthCm:compare(a.medianLengthCm,b.medianLengthCm),
        medianWidthCm:compare(a.medianWidthCm,b.medianWidthCm),masked:compare(a.masked,b.masked)}
    }))
    console.log(method.join('\n'))
    const noRatio=keys.filter(k=>counts[k].ratio===null)
    if(noRatio.length)console.log('Ratio undefined (baseline 0, not 0 ratio): '+noRatio.map(k=>`${k} (${counts[k].baseline} → ${counts[k].current})`).join(', '))
    if(!useSource){
      console.log(mismatches.length?`Note: current differs from the previous-app baseline in ${mismatches.length} count key(s); revision deltas are reported, not failed.`:'Current matches the previous-app baseline counts.')
    }
    if(pin)console.log('Pinned counts: '+(pinMismatches.length?`${pinMismatches.length} mismatch(es): ${pinMismatches.map(k=>`${k} ${current.counts[k]} != ${pin[k]}`).join(', ')}`:'current matches the pinned revision.'))
    if(!current.manifestChecked)console.error('Warning: current manifest was not verified (--allow-unpacked).')
    if(!useSource&&!baseline.manifestChecked)console.error('Warning: baseline manifest was not verified (--allow-unpacked).')
    if(passed)console.log(useSource
      ?'Botany audit passed: current matches the source reference; manifest, geometry and measurements are consistent.'
      :'Botany audit passed: comparison complete; current is structurally valid and the previous-app baseline is comparable.')
  }
  if(failures.length){
    console.error('\nVerification failures:')
    for(const f of failures)console.error(describeFailure(f))
    if(!fatal&&reportOnly)console.error('Report-only (--report): revision differences above did not fail the audit.')
    else if(!fatal&&!reportOnly)console.error('Count/revision differences above failed the audit; use --report to report without failing.')
    else console.error('Structural or reference failures above always fail the audit (--report does not bypass them).')
  }
  process.exitCode=exitCode
}
main().catch(error=>{console.error('Botany audit failed:',error.message);process.exitCode=1})
