// The source hash covers the native application and the inputs to its
// geometry exporter. Validate the actual signed resources again before QA.
//
// Modes:
//   source                              print the source digest
//   write <app> <sourceDigest>          write build.json (build.sh)
//   verify <app> [expectedBuild]        verify build.json and current sources
//   context [app] [options]             read-only measurement metadata (below)
//   --measure-meta [app] [options]      alias for context
//
// context options:
//   --out <file>          write the context JSON to a file
//   --finalize <dir>      ensure <dir>/meta.json exists and matches the app;
//                         for older outputs (passes/summary/walk without
//                         meta.json) synthesize one from the tool result
//   --check <dir>...      read measurement meta.json files and reject a mix of
//                         builds, scenes, resolutions, quality levels or
//                         feature switches; print the groups instead with --group
//   --group               report groups without failing on mixed inputs
//   --allow-legacy        permit --check on outputs without meta.json (fields
//                         are derived from the tool JSON and marked partial)
import fs from 'node:fs'
import {createHash} from 'node:crypto'
import {join,relative,resolve,dirname} from 'node:path'
import {release as osRelease,platform as osPlatform,arch as osArch} from 'node:os'
import {assets} from '../Scene/assets.js'

const hash=data=>createHash('sha256').update(data).digest('hex')
const digest=object=>hash(JSON.stringify(object))
function filesUnder(path){
  return fs.readdirSync(path,{withFileTypes:true}).flatMap(item=>{
    const name=join(path,item.name)
    if(item.name.startsWith('.'))return []
    return item.isDirectory()?filesUnder(name):[name]
  })
}
// Code signing rewrites the Mach-O header/load commands, resizes
// __LINKEDIT and appends the signature, so raw executable bytes change on
// every sign even when the code is identical. Hash signing-invariant content:
// normalized header/load commands (excluding LC_CODE_SIGNATURE and
// __LINKEDIT), every section's bytes, and the section layout. A changed
// code/data byte or load command changes this digest; re-signing the same
// code does not. This lets build.json cover Contents/MacOS/CapeRain while
// still being written before codesign and verified after it.
function machoDigest(file,data){
  const LC_SEGMENT_64=0x19,LC_CODE_SIGNATURE=0x1d
  if(data.length<32||data.readUInt32LE(0)!==0xfeedfacf)return null
  const ncmds=data.readUInt32LE(16),sum=createHash('sha256'),cmds=[]
  let off=32,total=0
  for(let i=0;i<ncmds;i++){
    if(off+8>data.length)throw Error('Truncated Mach-O load commands: '+file)
    const cmd=data.readUInt32LE(off),size=data.readUInt32LE(off+4)
    if(size<8||off+size>data.length)throw Error('Invalid Mach-O load command: '+file)
    if(cmd!==LC_CODE_SIGNATURE){
      const body=data.subarray(off,off+size)
      const seg=cmd===LC_SEGMENT_64?body.toString('utf8',8,24).replace(/\0.*$/,''):''
      if(seg!=='__LINKEDIT'){cmds.push({body,cmd});total+=size}
    }
    off+=size
  }
  const header=Buffer.alloc(32)
  data.copy(header,0,0,16);header.writeUInt32LE(cmds.length,16);header.writeUInt32LE(total,20);data.copy(header,24,24,32)
  sum.update('macho64\0');sum.update(header)
  for(const {body,cmd} of cmds){
    sum.update(body)
    if(cmd!==LC_SEGMENT_64)continue
    const nsects=body.readUInt32LE(64)
    for(let i=0;i<nsects;i++){
      const s=72+i*80
      if(s+80>body.length)throw Error('Invalid Mach-O section table: '+file)
      const size=body.readBigUInt64LE(s+40),offset=body.readUInt32LE(s+48)
      if(offset>0&&size>0){
        if(offset+Number(size)>data.length)throw Error('Mach-O section outside file: '+file)
        sum.update(data.subarray(offset,offset+Number(size)))
      }
    }
  }
  return sum.digest('hex')
}
function identify(file){
  const probe=Buffer.alloc(4),p=fs.openSync(file,'r')
  let magic=0
  try{fs.readSync(p,probe,0,4,0);magic=probe.readUInt32LE(0)}finally{fs.closeSync(p)}
  if(magic===0xfeedfacf){
    const digest=machoDigest(file,fs.readFileSync(file))
    if(digest)return digest
  }
  const f=fs.openSync(file,'r'),sum=createHash('sha256')
  const buffer=Buffer.allocUnsafe(1024*1024)
  try{
    let count
    while((count=fs.readSync(f,buffer,0,buffer.length,null)))sum.update(buffer.subarray(0,count))
    return sum.digest('hex')
  }finally{fs.closeSync(f)}
}
function records(files,prefix='.'){
  return Object.fromEntries(files.sort().map(file=>[relative(prefix,file),identify(file)]))
}
const inputs=records([
  ...['mac/Sources','mac/Models','mac/Shaders','mac/Resources','mac/Scene'].flatMap(filesUnder),
  ...['bake.mjs','export-paths.mjs','simulation.js','fingerprint.mjs','Icon.swift','install.swift','room-bounds.mjs'].map(s=>'mac/Tools/'+s),
  ...assets.map(name=>'assets/'+name+'.png'),
  'mac/build.sh','mac/Info.plist','node_modules/three/LICENSE','node_modules/three/package.json',
  // Actually executed Three.js modules (import closure of the Scene/Models
  // entry points used by bake.mjs). Keep in sync with build-governance checks.
  'node_modules/three/build/three.module.js',
  'node_modules/three/build/three.core.js',
  'node_modules/three/examples/jsm/geometries/RoundedBoxGeometry.js',
  'node_modules/three/examples/jsm/utils/BufferGeometryUtils.js',
  'package-lock.json'
])
const source=digest(inputs)

// Scene fingerprint shared with Swift MeasureMeta (mac/Sources/Walk.swift):
// sha256 over sorted "path=sha256\n" lines of the scene-defining resources.
// Hashes come from the signed build manifest when available, otherwise from
// files on disk. Do not change one side without the other.
const SCENE_PATHS=['Resources/scene.json','Resources/vertices.dat','Resources/triangles.dat',
  'Resources/route.json','Resources/lighting.metal','Resources/room-bounds.json']
const SCENE_ALGORITHM="sha256(sorted 'path=fileSHA256\\n')"
const FEATURES=['CAPE_NO_STILL','CAPE_NO_FINE_LEAVES','CAPE_NO_ROOM_CACHE','CAPE_NO_BOUNCE_CACHE','CAPE_NO_LAMP_CACHE']
const TOOLS=['perf-check','paired-check','walk-bench','present-check','walk-movie','pass-check']

function sceneDigest(files){
  if(!Object.keys(files).length)return null
  return hash(Object.keys(files).sort().map(path=>`${path}=${files[path]}\n`).join(''))
}
function sceneFor(resDir,manifest){
  if(manifest?.resources&&SCENE_PATHS.some(path=>manifest.resources[path])){
    const files=Object.fromEntries(SCENE_PATHS.filter(path=>manifest.resources[path]).map(path=>[path,manifest.resources[path]]))
    return {fingerprint:sceneDigest(files),basis:'build.json',files,algorithm:SCENE_ALGORITHM}
  }
  const files={}
  for(const path of SCENE_PATHS){
    const file=join(resDir,path.replace(/^Resources\//,''))
    if(fs.existsSync(file))files[path]=identify(file)
  }
  return {fingerprint:sceneDigest(files),basis:Object.keys(files).length?'files':'unavailable',files,algorithm:SCENE_ALGORITHM}
}
function features(env=process.env){
  return Object.fromEntries(FEATURES.map(flag=>[flag,env[flag]??null]))
}
function resolveApp(path){
  const full=resolve(path)
  if(fs.existsSync(join(full,'Contents','Resources')))return {app:full,bundle:join(full,'Contents'),res:join(full,'Contents','Resources')}
  if(fs.existsSync(join(full,'build.json'))&&fs.existsSync(join(full,'lighting.metal')))return {app:dirname(full),bundle:dirname(full),res:full}
  throw Error('Not an app bundle or Resources directory: '+path)
}
function readManifest(res){
  try{return JSON.parse(fs.readFileSync(join(res,'build.json'),'utf8'))}catch{return null}
}
function baseContext(appPath,env=process.env){
  const target=appPath?resolveApp(appPath):null
  const manifest=target?readManifest(target.res):null
  const res=target?target.res:null
  const ctx={
    schema:1,tool:'fingerprint',generatedAt:new Date().toISOString(),
    source,inputsCount:Object.keys(inputs).length,
    build:manifest?.id??'development',
    buildSource:manifest?.source??null,
    sourceMatchesRepo:manifest?manifest.source===source:null,
    resources:res,
    scene:res?sceneFor(res,manifest):{fingerprint:null,basis:'unavailable',files:{},algorithm:SCENE_ALGORITHM},
    features:features(env),
    host:{platform:osPlatform(),arch:osArch(),release:osRelease(),node:process.version}
  }
  if(target)ctx.app={path:target.app,hasManifest:!!manifest}
  return ctx
}
function measurementFrom(dir){
  const read=name=>{try{return JSON.parse(fs.readFileSync(join(dir,name),'utf8'))}catch{return null}}
  const pick=file=>file?resolve(dir,file):null
  const perf=read('perf.json')
  if(perf)return {tool:'perf-check',raw:'perf.json',build:perf.build,created:perf.created,
    measurement:{outputWidth:perf.width,outputHeight:perf.height,inputWidth:perf.inputWidth,inputHeight:perf.inputHeight,
      scale:perf.scale,quality:perf.quality,targetFPS:null,weather:perf.settings??null,
      lightning:perf.settings?.lightning??null,features:null,mode:perf.mode,renderer:'offscreen-sync'}}
  const pairs=read('pairs.json')
  if(pairs)return {tool:'paired-check',raw:'pairs.json',build:pairs.build,created:pairs.created,
    measurement:{outputWidth:pairs.width,outputHeight:pairs.height,inputWidth:pairs.width,inputHeight:pairs.height,
      scale:1,quality:pairs.quality,targetFPS:null,weather:{rain:pairs.rain},
      lightning:false,features:{controlFlags:pairs.controlFlags},renderer:'offscreen-sync'}}
  const bench=read('walk-bench.json')
  if(bench)return {tool:'walk-bench',raw:'walk-bench.json',build:bench.build,created:bench.created,
    measurement:bench.measurement??null}
  const passes=read('passes.json')
  if(passes)return {tool:'pass-check',raw:'passes.json',build:passes.build,created:passes.created,
    measurement:{outputWidth:passes.width,outputHeight:passes.height,inputWidth:passes.width,inputHeight:passes.height,
      scale:passes.scale??1,quality:passes.quality,targetFPS:null,weather:null,
      lightning:passes.lightning??false,dt:passes.dt,framesPerView:passes.framesPerView,
      warmupFramesPerView:passes.warmupFramesPerView,renderer:'offscreen-pass-timing'}}
  const present=read('summary.json')
  if(present)return {tool:'present-check',raw:'summary.json',build:present.build,created:present.created,
    measurement:{outputWidth:present.width,outputHeight:present.height,inputWidth:present.width,inputHeight:present.height,
      scale:1,quality:present.level,targetFPS:present.targetHz,weather:null,lightning:false,
      view:present.view,warmupSeconds:present.warmupSeconds,requestedSeconds:present.requestedSeconds,
      renderer:'window-async'}}
  const walk=read('walk.json')
  if(walk)return {tool:'walk-movie',raw:'walk.json',build:walk.build,created:walk.created??null,
    measurement:{outputWidth:walk.width,outputHeight:walk.height,
      inputWidth:Math.round(walk.width*(walk.renderScale??1)),inputHeight:Math.round(walk.height*(walk.renderScale??1)),
      scale:walk.renderScale??1,quality:walk.quality,targetFPS:walk.outputFramesPerSecond,
      route:walk.route??'movie',weather:walk.weather??null,lightning:walk.lightning,features:null,
      renderer:'offscreen-fixed-step'}}
  return null
}
function groupKey(meta){
  const m=meta.measurement??{}
  const f=Object.fromEntries(Object.entries(m.features??{}).filter(([,v])=>v!==null&&v!==undefined).sort())
  return JSON.stringify([meta.build??null,meta.scene?.fingerprint??null,
    m.inputWidth??null,m.inputHeight??null,m.outputWidth??null,m.outputHeight??null,
    m.quality??null,m.scale??null,f])
}
function loadMetaForCheck(dir,allowLegacy){
  const path=join(dir,'meta.json')
  if(fs.existsSync(path)){
    const meta=JSON.parse(fs.readFileSync(path,'utf8'))
    return {dir,meta,legacy:false}
  }
  if(!allowLegacy)throw Error('Missing meta.json in '+dir+' (cannot bind build/scene); rerun the measurement or pass --allow-legacy')
  const partial=measurementFrom(dir)
  if(!partial)throw Error('No meta.json or recognisable measurement JSON in '+dir)
  return {dir,legacy:true,meta:{tool:partial.tool,build:partial.build,created:partial.created,
    scene:null,measurement:{...partial.measurement,features:null}}}
}
function context(args,env=process.env){
  let app=null,out=null,finalize=null,group=false,allowLegacy=false
  const checks=[]
  for(let i=0;i<args.length;i++){
    const arg=args[i]
    if(arg==='--out')out=args[++i]
    else if(arg==='--finalize')finalize=args[++i]
    else if(arg==='--check')checks.push(args[++i])
    else if(arg==='--group')group=true
    else if(arg==='--allow-legacy')allowLegacy=true
    else if(arg.startsWith('-'))throw Error('Unknown option '+arg)
    else if(app===null)app=arg
    else throw Error('Unexpected argument '+arg)
  }
  const ctx=baseContext(app,env)
  if(finalize){
    const path=join(finalize,'meta.json')
    if(fs.existsSync(path)){
      const meta=JSON.parse(fs.readFileSync(path,'utf8'))
      if(ctx.app&&meta.build!==ctx.build)throw Error('meta.json build '+meta.build+' differs from app '+ctx.build)
      if(ctx.app&&meta.scene?.fingerprint!==ctx.scene.fingerprint)throw Error('meta.json scene fingerprint differs from app '+ctx.scene.fingerprint)
      console.log('meta.json matches',ctx.build,ctx.scene.fingerprint)
      return
    }
    const partial=measurementFrom(finalize)
    if(!partial)throw Error('No meta.json or recognisable measurement JSON in '+finalize)
    if(ctx.app&&ctx.build!=='development'&&partial.build!==ctx.build)throw Error('Measurement build '+partial.build+' differs from app '+ctx.build)
    const meta={
      schema:1,tool:partial.tool,toolVersion:1,
      created:partial.created??new Date().toISOString(),
      build:partial.build,
      buildSource:ctx.buildSource,
      scene:ctx.scene,
      resources:ctx.resources,
      host:ctx.host,
      measurement:{...(partial.measurement??{}),features:ctx.features},
      synthesizedBy:'fingerprint.mjs context --finalize',source:partial.raw
    }
    fs.writeFileSync(path,JSON.stringify(meta,null,2)+'\n')
    console.log('wrote',path)
    return
  }
  if(checks.length){
    const loaded=checks.map(dir=>loadMetaForCheck(dir,allowLegacy))
    for(const item of loaded){
      if(ctx.app&&item.meta.build!==ctx.build)throw Error('Build mismatch in '+item.dir+': '+item.meta.build+' vs app '+ctx.build)
      if(ctx.app&&!item.legacy&&item.meta.scene?.fingerprint!==ctx.scene.fingerprint)
        throw Error('Scene fingerprint mismatch in '+item.dir+': '+item.meta.scene?.fingerprint+' vs app '+ctx.scene.fingerprint)
    }
    const groups=new Map()
    for(const item of loaded){
      const key=groupKey(item.meta)
      if(!groups.has(key))groups.set(key,{key,members:[],summary:{
        build:item.meta.build,scene:item.meta.scene?.fingerprint??null,
        input:[item.meta.measurement?.inputWidth??null,item.meta.measurement?.inputHeight??null],
        output:[item.meta.measurement?.outputWidth??null,item.meta.measurement?.outputHeight??null],
        quality:item.meta.measurement?.quality??null,scale:item.meta.measurement?.scale??null,
        features:item.meta.measurement?.features??null}})
      groups.get(key).members.push(item.dir)
    }
    const report={context:{build:ctx.build,scene:ctx.scene.fingerprint,source:ctx.source,features:ctx.features},
      allowLegacy,groups:[...groups.values()]}
    console.log(JSON.stringify(report,null,2))
    if(groups.size>1&&!group)throw Error('Measurements span '+groups.size+' incompatible groups (build/scene/resolution/quality/switches); see groups above or pass --group')
    return
  }
  if(out){
    fs.writeFileSync(out,JSON.stringify(ctx,null,2)+'\n')
    console.log('wrote',out,ctx.build,ctx.scene.fingerprint??'no-scene')
  }else console.log(JSON.stringify(ctx,null,2))
}

const argv=process.argv.slice(2)
const mode=argv[0]
if(mode==='source'){
  console.log(source)
}else if(mode==='context'||mode==='--measure-meta'){
  context(argv.slice(1))
}else{
  const app=argv[1],expected=argv[2]
  if(mode!=='write'&&mode!=='verify')throw Error('Expected source, write, verify, context or --measure-meta')
  const bundle=join(app,'Contents'),res=join(bundle,'Resources'),dest=join(res,'build.json')
  // The executable and Info.plist are part of the signed app identity; a
  // rebuilt binary with the same resources must not keep the old build id.
  const resources=records([...filesUnder(res).filter(file=>file!==dest),join(bundle,'Info.plist'),join(bundle,'MacOS','CapeRain')],bundle)
  const id='cr-'+digest({source,resources}).slice(0,16)
  if(mode==='write'){
    if(expected!==source)throw Error('Inputs changed while compiling. Rebuild before packaging.')
    fs.writeFileSync(dest,JSON.stringify({id,created:new Date().toISOString(),source,inputs,resources},null,2)+'\n')
  }else{
    const manifest=JSON.parse(fs.readFileSync(dest,'utf8'))
    if(manifest.id!==id||manifest.source!==source||digest(manifest.inputs)!==source||digest(manifest.resources)!==digest(resources)){
      const diff=(a,b)=>Array.from(new Set([...Object.keys(a),...Object.keys(b)])).filter(k=>a[k]!==b[k])
      throw Error('Build is stale or modified. Run bash mac/build.sh first. Changed files '+[...diff(inputs,manifest.inputs),...diff(resources,manifest.resources)].join(', '))
    }
    if(expected&&expected!==id)throw Error('Build changed during QA. Expected '+expected+', found '+id)
  }
  console.log(id)
}
