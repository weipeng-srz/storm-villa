#!/usr/bin/env node
// Build governance checks that wrap the runtime fingerprint with the
// invariants a build/QA run depends on.
//
//   preflight                   toolchain, versions, three runtime closure,
//                               shader-adjacent inputs, no symlinked inputs
//   shaders <name>...           exact shader inventory and concatenation order
//   app <bundle> [--expected ID] verify a signed app: structure, no symlinks,
//                               Info.plist, executable coverage, signed three
//                               files, codesign --strict, fingerprint, --version
//   version                     package/plist/lockfile/README version agreement
//
// Only this tool reads package.json/package-lock.json and the Info.plist
// copyright line; fingerprint.mjs stays the single runtime hash definition.
import fs from 'node:fs'
import {createHash} from 'node:crypto'
import {execFileSync} from 'node:child_process'
import {dirname,join,relative,resolve,sep} from 'node:path'
import {fileURLToPath} from 'node:url'

const root=resolve(dirname(fileURLToPath(import.meta.url)),'../..')
const APP_ID='studio.caperain.sanctuary'
const EXECUTABLE='CapeRain'
const INPUT_DIRS=['mac/Sources','mac/Models','mac/Shaders','mac/Resources','mac/Scene','assets']
const INPUT_FILES=[
  'mac/build.sh','mac/Info.plist','package.json','package-lock.json',
  'mac/Tools/bake.mjs','mac/Tools/export-paths.mjs','mac/Tools/simulation.js',
  'mac/Tools/fingerprint.mjs','mac/Tools/Icon.swift','mac/Tools/install.swift','mac/Tools/room-bounds.mjs','mac/Tools/compile-shader.swift'
]
const THREE_FILES=['node_modules/three/LICENSE','node_modules/three/package.json']
const REQUIRED_RESOURCES=[
  'build.json','lighting.metal','route.json','scene.json','vertices.dat','triangles.dat',
  'CapeRain.icns','THREE-LICENSE.txt','Gallery.png','Gallery.md'
]

const fail=message=>{throw Error(message)}
const lstat=path=>{try{return fs.lstatSync(path)}catch{return null}}
const rel=path=>relative(root,path)||path

function sha(file){
  const f=fs.openSync(file,'r'),sum=createHash('sha256'),buffer=Buffer.allocUnsafe(1024*1024)
  try{
    let count
    while((count=fs.readSync(f,buffer,0,buffer.length,null)))sum.update(buffer.subarray(0,count))
    return sum.digest('hex')
  }finally{fs.closeSync(f)}
}
function exec(command,args,label,options={}){
  try{
    return execFileSync(command,args,{cwd:root,encoding:'utf8',stdio:['ignore','pipe','pipe'],...options})
  }catch(error){
    const detail=String(error.stderr??error.stdout??error.message).trim()
    fail((label?label+': ':'')+detail)
  }
}
function plist(file){
  const text=exec('/usr/bin/plutil',['-convert','json','-o','-',file],`Cannot parse property list ${rel(file)}`)
  try{return JSON.parse(text)}catch{fail(`Property list is not a dictionary: ${rel(file)}`)}
}
function regularComponent(path,label){
  const parts=path.split('/')
  let current=root
  for(let i=0;i<parts.length;i++){
    current=join(current,parts[i])
    const item=lstat(current)
    if(!item)fail(`${label} is missing: ${path}`)
    if(item.isSymbolicLink())fail(`${label} must not be a symbolic link: ${rel(current)}`)
    if(i===parts.length-1){
      if(!item.isFile())fail(`${label} must be a regular file: ${path}`)
    }else if(!item.isDirectory())fail(`${label} component is not a directory: ${rel(current)}`)
  }
}
function checkInputTree(path){
  const full=join(root,path),item=lstat(full)
  if(!item)fail(`Missing build input directory: ${path}`)
  if(item.isSymbolicLink()||!item.isDirectory())fail(`Build input directory must be an ordinary directory: ${path}`)
  const stack=[full]
  while(stack.length){
    const dir=stack.pop()
    for(const entry of fs.readdirSync(dir,{withFileTypes:true})){
      const file=join(dir,entry.name),st=lstat(file)
      if(st.isSymbolicLink())fail(`Build input must not be a symbolic link: ${rel(file)}`)
      if(st.isDirectory())stack.push(file)
      else if(!st.isFile())fail(`Unexpected build input type: ${rel(file)}`)
    }
  }
}

// Follow the imports the build actually executes from three: bare 'three' and
// 'three/addons/*' from Scene/Models and the bake/route tools, then relative
// imports inside Three.js. A new addon import must enter the fingerprint.
function importsOf(file){
  const source=fs.readFileSync(file,'utf8'),specs=[],pattern=/(?:from\s*|import\s*\(?\s*)['"]([^'"]+)['"]/g
  let match
  while((match=pattern.exec(source)))specs.push(match[1])
  return specs
}
function walkScripts(dir,out=[]){
  for(const entry of fs.readdirSync(dir,{withFileTypes:true})){
    if(entry.name.startsWith('.'))continue
    const file=join(dir,entry.name)
    if(entry.isDirectory())walkScripts(file,out)
    else if(entry.isFile()&&/\.(?:m?js)$/.test(entry.name))out.push(file)
  }
  return out
}
function threeClosure(){
  const threeRoot=join(root,'node_modules/three')
  const entries=[
    ...walkScripts(join(root,'mac/Scene')),...walkScripts(join(root,'mac/Models')),
    join(root,'mac/Tools/bake.mjs'),join(root,'mac/Tools/export-paths.mjs'),join(root,'mac/Tools/simulation.js')
  ]
  const seen=new Set(),files=[]
  const add=path=>{const full=resolve(path);if(!seen.has(full)){seen.add(full);files.push(full)}}
  const addSpec=spec=>{
    if(spec==='three')add(join(threeRoot,'build/three.module.js'))
    else if(spec.startsWith('three/addons/'))add(join(threeRoot,'examples/jsm',spec.slice('three/addons/'.length)))
  }
  for(const entry of entries){
    for(const spec of importsOf(entry))if(spec==='three'||spec.startsWith('three/addons/'))addSpec(spec)
  }
  for(let i=0;i<files.length;i++){
    const file=files[i]
    if(!file.startsWith(threeRoot+sep))continue
    for(const spec of importsOf(file)){
      if(spec==='three'||spec.startsWith('three/addons/'))addSpec(spec)
      else if(spec.startsWith('.')){
        let target=resolve(dirname(file),spec)
        if(!fs.existsSync(target)&&fs.existsSync(target+'.js'))target+='.js'
        if(!fs.existsSync(target))fail(`Three.js import not found: '${spec}' from ${rel(file)}`)
        add(target)
      }
    }
  }
  return files.map(file=>relative(root,file)).sort()
}

function semverSatisfies(version,spec){
  if(spec===version)return true
  const wanted=/^([~^]?)(\d+)\.(\d+)\.(\d+)$/.exec(spec),have=/^(\d+)\.(\d+)\.(\d+)/.exec(version)
  if(!wanted||!have)return false
  const [,op,major,minor,patch]=wanted
  if(Number(have[1])!==Number(major))return false
  if(op==='^')return Number(have[2])===Number(minor)?Number(have[3])>=Number(patch):Number(have[2])>Number(minor)
  if(op==='~')return Number(have[2])===Number(minor)&&Number(have[3])>=Number(patch)
  return false
}

function versionState(){
  const errors=[]
  const readJson=file=>{try{return JSON.parse(fs.readFileSync(join(root,file),'utf8'))}catch{fail(`Cannot read ${file}`)}}
  const pkg=readJson('package.json'),lock=readJson('package-lock.json')
  const info=plist(join(root,'mac/Info.plist'))
  const lockRoot=lock.packages?.['']??{},lockThree=lock.packages?.['node_modules/three']??{}
  if(pkg.version!==lock.version)errors.push(`package.json version ${pkg.version} != package-lock ${lock.version}`)
  if(lockRoot.version&&lockRoot.version!==pkg.version)errors.push(`package-lock root version ${lockRoot.version} != package.json ${pkg.version}`)
  const short=String(info.CFBundleShortVersionString??''),build=String(info.CFBundleVersion??'')
  const shortOk=short===pkg.version||(/^\d+\.\d+\.0$/.test(String(pkg.version))&&short===String(pkg.version).replace(/\.0$/,''))
  if(!shortOk)errors.push(`Info.plist CFBundleShortVersionString '${short}' does not match package.json ${pkg.version}`)
  if(!/^\d+$/.test(build)||Number(build)<=0)errors.push(`Info.plist CFBundleVersion '${build}' must be a positive integer`)
  if(info.CFBundleIdentifier!==APP_ID)errors.push(`Info.plist CFBundleIdentifier '${info.CFBundleIdentifier}' != ${APP_ID}`)
  if(info.CFBundleExecutable!==EXECUTABLE)errors.push(`Info.plist CFBundleExecutable '${info.CFBundleExecutable}' != ${EXECUTABLE}`)
  const spec=pkg.dependencies?.three,lockSpec=lockRoot.dependencies?.three
  if(!spec)errors.push('package.json has no three dependency')
  if(spec!==lockSpec)errors.push(`package.json three '${spec}' != package-lock three '${lockSpec}'`)
  const lockVersion=lockThree.version
  if(!lockVersion)errors.push('package-lock has no node_modules/three entry')
  else{
    if(spec&&!semverSatisfies(lockVersion,spec))errors.push(`package-lock three ${lockVersion} does not satisfy package.json '${spec}'`)
    if(!lockThree.integrity)errors.push('package-lock three has no integrity hash')
  }
  let installed=null
  try{installed=JSON.parse(fs.readFileSync(join(root,'node_modules/three/package.json'),'utf8')).version}
  catch{errors.push('Cannot read node_modules/three/package.json; run npm ci')}
  if(installed&&lockVersion&&installed!==lockVersion)errors.push(`Installed three ${installed} != package-lock ${lockVersion}; run npm ci`)
  const copyright=String(info.NSHumanReadableCopyright??'')
  if(!/©\s*\d{4}/.test(copyright))errors.push(`Info.plist NSHumanReadableCopyright must be a formal copyright line with © and year: '${copyright}'`)
  return {pkg,lock,info,lockThree,installed,short,build,errors}
}
function docsVersionErrors(state){
  const errors=[]
  const stamps=[`${state.short}（${state.build}）`,`${state.short}(${state.build})`,`${state.short} (${state.build})`,`${state.pkg.version}（${state.build}）`]
  const read=file=>{try{return fs.readFileSync(join(root,file),'utf8')}catch{return null}}
  for(const [file,label] of [['README.md','README.md'],['docs/ITERATION_LOG.md','docs/ITERATION_LOG.md']]){
    const text=read(file)
    if(text!==null&&!stamps.some(stamp=>text.includes(stamp)))errors.push(`${label} does not mention ${stamps[0]}`)
  }
  return errors
}

function preflight(){
  const state=versionState()
  if(state.errors.length)fail(state.errors.join('; '))
  if(process.platform!=='darwin')fail(`Builds target macOS; host is ${process.platform}`)
  if(process.arch!=='arm64')fail(`Builds target arm64; host is ${process.arch}`)
  const nodeMajor=Number(process.versions.node.split('.')[0])
  if(!(nodeMajor>=22))fail(`Node.js 22+ is required; running ${process.versions.node}`)
  for(const dir of INPUT_DIRS)checkInputTree(dir)
  for(const file of INPUT_FILES)regularComponent(file,'Build input')
  const closure=threeClosure()
  for(const file of [...THREE_FILES,...closure])regularComponent(file,'Three.js runtime')
  for(const path of ['.mac-build','mac/Build']){
    const item=lstat(join(root,path))
    if(!item)continue
    if(item.isSymbolicLink())fail(`Refusing symbolic link: ${path}`)
    if(!item.isDirectory())fail(`Expected an ordinary directory: ${path}`)
  }
  const route=lstat(join(root,'mac/Resources/route.json'))
  if(route){
    if(route.isSymbolicLink())fail('Refusing symbolic link: mac/Resources/route.json')
    if(!route.isFile())fail('mac/Resources/route.json must be a regular file')
  }
  console.log(`Preflight OK: node ${process.versions.node}, three ${state.installed} (${closure.length} runtime files), ${INPUT_DIRS.length} input trees checked, no symlinks`)
}

function shaders(names){
  if(!names.length)fail('Usage: verify-build.mjs shaders <name>...')
  const dir=join(root,'mac/Shaders'),item=lstat(dir)
  if(!item||item.isSymbolicLink()||!item.isDirectory())fail('mac/Shaders must be an ordinary directory')
  const entries=fs.readdirSync(dir,{withFileTypes:true})
  for(const entry of entries){
    if(entry.name.endsWith('.metal')&&lstat(join(dir,entry.name)).isSymbolicLink())fail(`Shader must not be a symbolic link: mac/Shaders/${entry.name}`)
  }
  const actual=entries.filter(entry=>entry.name.endsWith('.metal')).map(entry=>entry.name.replace(/\.metal$/,''))
  const seen=new Set()
  let bytes=0
  for(const name of names){
    if(!/^[A-Za-z0-9_-]+$/.test(name))fail(`Invalid shader name: ${name}`)
    if(seen.has(name))fail(`Duplicate shader in concatenation order: ${name}`)
    seen.add(name)
    const file=join(dir,name+'.metal'),st=lstat(file)
    if(!st)fail(`Missing shader: mac/Shaders/${name}.metal`)
    if(st.isSymbolicLink())fail(`Shader must not be a symbolic link: mac/Shaders/${name}.metal`)
    if(!st.isFile()||st.size===0)fail(`Shader must be a non-empty regular file: mac/Shaders/${name}.metal`)
    bytes+=st.size
  }
  const unlisted=actual.filter(name=>!seen.has(name)).sort()
  if(unlisted.length)fail(`Shaders missing from the build order: ${unlisted.join(', ')}`)
  const absent=names.filter(name=>!actual.includes(name))
  if(absent.length)fail(`Build order lists missing shader files: ${absent.join(', ')}`)
  console.log(`Shaders OK: ${names.length} files, ${bytes} bytes in build order`)
}

function appCheck(app,expected){
  if(!app)fail('Usage: verify-build.mjs app <app-bundle> [--expected <build-id>]')
  const bundle=resolve(app),st=lstat(bundle)
  if(!st)fail(`App bundle not found: ${app}`)
  if(st.isSymbolicLink())fail(`App bundle must not be a symbolic link: ${app}`)
  if(!st.isDirectory())fail(`App bundle is not a directory: ${app}`)
  const contents=join(bundle,'Contents'),res=join(contents,'Resources')
  const walk=dir=>{
    for(const entry of fs.readdirSync(dir,{withFileTypes:true})){
      const file=join(dir,entry.name),item=lstat(file)
      if(item.isSymbolicLink())fail(`Bundle must not contain symbolic links: ${relative(bundle,file)}`)
      if(item.isDirectory())walk(file)
      else if(!item.isFile())fail(`Bundle contains an unexpected file type: ${relative(bundle,file)}`)
    }
  }
  walk(contents)
  const state=versionState()
  if(state.errors.length)fail(state.errors.join('; '))
  const info=plist(join(contents,'Info.plist'))
  if(info.CFBundleIdentifier!==APP_ID)fail(`App CFBundleIdentifier '${info.CFBundleIdentifier}' != ${APP_ID}`)
  if(info.CFBundleExecutable!==EXECUTABLE)fail(`App CFBundleExecutable '${info.CFBundleExecutable}' != ${EXECUTABLE}`)
  const short=String(info.CFBundleShortVersionString??''),build=String(info.CFBundleVersion??'')
  if(short!==state.short||build!==state.build)fail(`App version ${short}（${build}） does not match repo Info.plist ${state.short}（${state.build}）`)
  if(!/©\s*\d{4}/.test(String(info.NSHumanReadableCopyright??'')))fail('App Info.plist copyright line is not formal')
  const exe=join(contents,'MacOS',EXECUTABLE),exeSt=lstat(exe)
  if(!exeSt||exeSt.isSymbolicLink()||!exeSt.isFile())fail(`Missing executable: Contents/MacOS/${EXECUTABLE}`)
  if(!(exeSt.mode&0o111))fail(`Executable is not executable: Contents/MacOS/${EXECUTABLE}`)
  for(const name of REQUIRED_RESOURCES){
    const file=join(res,name),item=lstat(file)
    if(!item||item.isSymbolicLink()||!item.isFile()||item.size===0)fail(`Missing or empty resource: Contents/Resources/${name}`)
  }
  try{JSON.parse(fs.readFileSync(join(res,'route.json'),'utf8'))}catch{fail('Contents/Resources/route.json is not valid JSON')}
  // The indoor light-path cache is optional: without a valid certificate the
  // renderer runs the complete tracer. Make that fallback visible instead of
  // treating a bundle without room-bounds.json as fully certified.
  const certPath=join(res,'room-bounds.json'),certItem=lstat(certPath)
  if(certItem){
    if(certItem.isSymbolicLink()||!certItem.isFile()||certItem.size===0)fail('Contents/Resources/room-bounds.json must be a regular non-empty file')
    let cert
    try{cert=JSON.parse(fs.readFileSync(certPath,'utf8'))}catch{fail('Contents/Resources/room-bounds.json is not valid JSON')}
    if(cert.certified!==true)fail('Contents/Resources/room-bounds.json is not certified')
  }else{
    console.error('verify-build: warning: indoor light-path cache disabled (no room-bounds.json); full ray tracing fallback')
  }
  let manifest
  try{manifest=JSON.parse(fs.readFileSync(join(res,'build.json'),'utf8'))}catch{fail('Contents/Resources/build.json is not valid JSON')}
  if(!/^cr-[a-f0-9]{16}$/.test(manifest.id??''))fail(`build.json has an invalid build id: ${manifest.id}`)
  const exeKey=`MacOS/${EXECUTABLE}`
  if(typeof manifest.resources?.[exeKey]!=='string')fail(`build.json resources do not cover Contents/MacOS/${EXECUTABLE}; update mac/Tools/fingerprint.mjs`)
  const closure=threeClosure(),inputs=manifest.inputs??{}
  for(const path of closure){
    if(typeof inputs[path]!=='string')fail(`build.json inputs do not cover three runtime file ${path}; add it to mac/Tools/fingerprint.mjs`)
    if(inputs[path]!==sha(join(root,path)))fail(`build.json hash for ${path} does not match the installed file`)
  }
  exec('/usr/bin/codesign',['--verify','--deep','--strict',bundle],'codesign verification failed')
  const fingerprint=['mac/Tools/fingerprint.mjs','verify',bundle]
  if(expected)fingerprint.push(expected)
  const id=exec(process.env.CAPE_NODE||'node',fingerprint,'fingerprint verification failed').trim()
  if(id!==manifest.id)fail(`fingerprint reported ${id} but build.json says ${manifest.id}`)
  const reported=exec(exe,['--version'],'--version failed',{timeout:30000}).trim()
  if(reported!==id)fail(`--version reports '${reported}', expected ${id}`)
  if(expected&&id!==expected)fail(`Build changed during QA: expected ${expected}, found ${id}`)
  console.log(id)
}

function versionCheck(){
  const state=versionState(),errors=[...state.errors,...docsVersionErrors(state)]
  if(errors.length)fail(errors.join('; '))
  console.log(`Versions OK: package ${state.pkg.version}, app ${state.short}（${state.build}）, three ${state.installed}`)
}

const [mode,...rest]=process.argv.slice(2)
try{
  if(mode==='preflight')preflight()
  else if(mode==='shaders')shaders(rest)
  else if(mode==='version')versionCheck()
  else if(mode==='app'){
    let app=null,expected=''
    for(let i=0;i<rest.length;i++){
      const arg=rest[i]
      if(arg==='--expected'){
        expected=rest[++i]??''
        if(!expected)fail('--expected needs a build id')
      }else if(arg.startsWith('-'))fail(`Unknown option ${arg}`)
      else if(app===null)app=arg
      else fail(`Unexpected argument ${arg}`)
    }
    appCheck(app,expected)
  }else fail('Usage: verify-build.mjs <preflight|shaders NAMES...|app APP [--expected ID]|version>')
}catch(error){
  console.error('verify-build: '+error.message)
  process.exit(1)
}
