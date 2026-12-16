// Run from storm-villa using Node 22. This builds only the diagnostic executable.
// node mac/Tools/pass-timing.mjs .mac-build/pass-test --typecheck
// node mac/Tools/pass-timing.mjs .mac-build/pass-test --build
// EXPECTED_BUILD=cr-... .mac-build/pass-test/pass-check mac/Build/岬雨.app/Contents/Resources .mac-build/pass-result
// The generated sources have their own private command encoder wrapper.
import fs from 'node:fs'
import {createHash} from 'node:crypto'
import {dirname, join, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import {spawnSync} from 'node:child_process'

const tools = dirname(fileURLToPath(import.meta.url))
const [folder, action = '--generate', ...more] = process.argv.slice(2)
if (!folder || more.length || !['--generate','--typecheck','--build'].includes(action)) {
  throw Error('Usage: node pass-timing.mjs output-directory [--generate | --typecheck | --build]')
}
const source = fs.realpathSync(process.env.PASS_SOURCES || join(tools,'../Sources'))
fs.mkdirSync(resolve(folder), {recursive:true})
const out = fs.realpathSync(folder)
if (out === source || out === fs.realpathSync(tools) || out === fs.realpathSync(join(tools,'../Sources'))) {
  throw Error('Specify a separate temporary directory')
}
const read = name => fs.readFileSync(join(source, name+'.swift'),'utf8')
const once = (text, pattern, sub) => {
  const found = [...text.matchAll(new RegExp(pattern.source, 'gm'))]
  if (found.length !== 1) throw Error('Source changed. Expected one match for '+pattern+' but found '+found.length)
  return text.replace(new RegExp(pattern.source,'m'), sub)
}
const names = ['World','Rain','Renderer','Player','Navigation','Walk','HouseVisibility','Visibility','Upscaler','Forest','ForestPanels','ForestStill',
  'StillView','Rest','AssetCatalog','AssetValidation','Adjustments'].filter(n=>fs.existsSync(join(source,n+'.swift')))
const input = new Map(names.map(name => [name,read(name)]))
const hash = str => createHash('sha256').update(str).digest('hex')
const hashes = names.map(name=>'    "mac/Sources/'+name+'.swift":"'+hash(input.get(name))+'"')
let renderer = once(input.get('Renderer'), /^final class Renderer\s*\{/, '$&\n    var passClock:PassClock?')
renderer = once(renderer,/^ +let cmd\s*=\s*try makeFrameCommandBuffer\(sync:\s*sync\)/,
  '        guard let passClock, sync, present == nil else {throw Failure("Offscreen synchronous diagnostic only")}\n        let cmd = PassCommand(passClock,world.queue)')

// Every stage starts with an actual call, preserving all the original conditionals
// and helper functions. In split mode an empty stage never commits a command buffer.
const phases = [
  ['bend',/try world\.bendLeaves\(/],
  ['refit',/try world\.refitTrees\(/],
  ['tlas',/try world\.updateTrees\(/],
  ['rings',/let rings\s*=\s*try rain\.rings\(/],
  ['opaque',/try raster\(false\)/],
  ['gather',/try compute\(gather,/],
  ['filter',/for step\s*:\s*Int32 in /],
  ['illumination',/try compute\(illumination,/],
  ['rain',/try rain\.draw\(/],
  ['glass',/try raster\(true\)/],
  ['film',/try compute\(film,/],
  ['temporal',/try optical\(temporal,/],
  ['halation',/try optical\(lights,/],
  ['develop',/try optical\(develop,/],
  ['magnify',/try upscaler\.magnify\(cmd,to:dst\)/],
  ['copy',/try upscaler\.copy\(cmd,to:dst\)/]
]
if (renderer.includes('filmNoGlass')) phases.push(['film',/try optical\(filmNoGlass,/])
for (const [name, pattern] of phases) {
  const anchor = new RegExp('^( +)'+pattern.source)
  renderer = once(renderer, anchor, '$1try cmd.stage(.'+name+')\n$&')
}
// Wait once at frame end in counter mode. Preserve the renderer's completed-frame
// statistics below this block without reporting a synthetic global GPU time.
// The MetalFX magnify/copy calls stay outside this replacement so their stages
// are sampled; present/commit/completion are diagnostic-private here.
renderer = once(renderer,/^ +if let present \{cmd\.present\(present\)\}[\s\S]*?^ +let stats=rain\.statistics\(offset:offset\)/,
  '        try cmd.finish()\n        submitted=true\n        pending.signal()\n        previous=f.viewProj\n        frame+=1\n        if sync {\n            let stats=rain.statistics(offset:offset)')
renderer = once(renderer, /return \(cmd\.gpuEndTime-cmd\.gpuStartTime\)\*1000/, 'return 0')
renderer += '\nlet passSourceHashes = [\n'+hashes.join(',\n')+'\n]\n'

const generated = new Map([['Renderer',renderer]])
for (const [name,methods] of [['World',['bend','bendLeaves','refitTrees','updateTrees']],['Rain',['rings','draw']]]) {
  let src = input.get(name)
  for (const method of methods) {
    const entry = new RegExp('(func '+method+'\\(_ \\w+\\s*:\\s*)MTLCommandBuffer')
    src = once(src,entry,'$1PassCommand')
  }
  generated.set(name,src)
}
// The spatial filter and the final copy are split so the diagnostic can time
// them separately. `direct` supplies the raw command buffer MetalFX needs and
// brackets it with stage-boundary samples in counter mode.
let upscaler = input.get('Upscaler')
for (const method of ['encode','magnify','copy']) {
  upscaler = once(upscaler,new RegExp('(func '+method+'\\(_ cmd:\\s*)MTLCommandBuffer'),'$1PassCommand')
}
upscaler = once(upscaler,/scaler\.encode\(commandBuffer: cmd\)/,
  '_ = try cmd.direct { raw in scaler.encode(commandBuffer: raw) }')
upscaler = once(upscaler,/temporalScaler\.encode\(commandBuffer: cmd\)/,
  '_ = try cmd.direct { raw in temporalScaler.encode(commandBuffer: raw) }')
generated.set('Upscaler',upscaler)
const marker = '// Generated by pass-timing.mjs for local profiling only.\n'
for (const name of generated.keys()) {
  const path = join(out,name+'.swift')
  if (fs.existsSync(path) && !fs.readFileSync(path,'utf8').startsWith(marker)) {
    throw Error('Refusing to replace an unrelated file '+path)
  }
}
for (const [name, body] of generated) {
  const path = join(out,name+'.swift')
  const tmp = path+'.'+process.pid
  fs.writeFileSync(tmp, marker+body, {flag:'wx'})
  fs.renameSync(tmp,path)
}
console.log('Temporary diagnostic copies',out)
if (action !== '--generate') {
  const args = ['-target','arm64-apple-macos14.0','-swift-version','5','-module-cache-path',join(out,'modules')]
  if (action === '--typecheck') args.push('-typecheck')
  else args.push('-O','-whole-module-optimization','-o',join(out,'pass-check'))
  args.push(...names.map(n=>join(generated.has(n)?out:source,n+'.swift')), join(tools,'pass-check.swift'))
  const result = spawnSync('swiftc',args,{stdio:'inherit'})
  if (result.error) throw result.error
  if (result.status !== 0) process.exit(result.status ?? 1)
  for (const [name,body] of input) if (read(name)!==body) throw Error('Source changed during compile. Re-run for '+name)
  console.log(action === '--build' ? join(out,'pass-check') : 'Pass diagnostic typecheck OK')
}
