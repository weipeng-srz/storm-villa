// The source hash covers the native application and the inputs to its
// geometry exporter. Validate the actual signed resources again before QA.
import fs from 'node:fs'
import {createHash} from 'node:crypto'
import {join,relative} from 'node:path'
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
function identify(file){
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
  'mac/build.sh','mac/Info.plist','node_modules/three/LICENSE','node_modules/three/package.json','package-lock.json'
])
const source=digest(inputs)
const [mode,app,expected]=process.argv.slice(2)
if(mode==='source'){
  console.log(source)
}else{
  const bundle=join(app,'Contents'),res=join(bundle,'Resources'),dest=join(res,'build.json')
  const resources=records([...filesUnder(res).filter(file=>file!==dest),join(bundle,'Info.plist')],bundle)
  const id='cr-'+digest({source,resources}).slice(0,16)
  if(mode==='write'){
    if(expected!==source)throw Error('Inputs changed while compiling. Rebuild before packaging.')
    fs.writeFileSync(dest,JSON.stringify({id,created:new Date().toISOString(),source,inputs,resources},null,2)+'\n')
  }else if(mode==='verify'){
    const manifest=JSON.parse(fs.readFileSync(dest,'utf8'))
    if(manifest.id!==id||manifest.source!==source||digest(manifest.inputs)!==source||digest(manifest.resources)!==digest(resources)){
      const diff=(a,b)=>Array.from(new Set([...Object.keys(a),...Object.keys(b)])).filter(k=>a[k]!==b[k])
      throw Error('Build is stale or modified. Run bash mac/build.sh first. Changed files '+[...diff(inputs,manifest.inputs),...diff(resources,manifest.resources)].join(', '))
    }
    if(expected && expected!==id)throw Error('Build changed during QA. Expected '+expected+', found '+id)
  }else{throw Error('Expected source, write or verify')}
  console.log(id)
}
