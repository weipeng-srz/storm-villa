// Delete only known generated paths belonging to this checkout.
// Don't follow a symlinked output directory or touch user photographs.
import { execFileSync } from 'node:child_process'
import { lstatSync, readdirSync, readFileSync, rmSync, rmdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'

const root = fileURLToPath(new URL('../../', import.meta.url))
const args = process.argv.slice(2)
if (args.length > 1 || (args.length && args[0] !== '--proof')) {
  throw Error('Usage: npm run clean [-- --proof]')
}
const appID = 'studio.caperain.sanctuary'
const exists = path => lstatSync(path, { throwIfNoEntry: false })
function folder(path) {
  const item = exists(path)
  if (!item) return false
  if (!item.isDirectory()) throw Error('Expected an ordinary directory: ' + path)
  return true
}
const mac = join(root, 'mac')
if (!folder(mac) || !readFileSync(join(mac, 'Info.plist'), 'utf8').includes('<string>'+appID+'</string>')) {
  throw Error('Cape Rain source directory missing')
}
const targets = []
const build = join(mac, 'Build')
const proofs = join(mac, 'Proof')
const cache = join(root, '.mac-build')
const route = join(mac, 'Resources', 'route.json')
if (folder(cache)) targets.push(cache)
if (folder(join(mac, 'Resources')) && exists(route)?.isFile()) targets.push(route)
if (folder(build)) {
  for (const entry of readdirSync(build, { withFileTypes: true })) {
    if (!entry.isDirectory() || !entry.name.endsWith('.app')) continue
    const app = join(build, entry.name)
    const plist = join(app, 'Contents', 'Info.plist')
    let id
    try {
      id = execFileSync('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', plist], { encoding:'utf8', stdio:['ignore','pipe','pipe'] }).trim()
    } catch {
      console.warn('Skipped unrecognized bundle', entry.name)
    }
    if (id === appID) targets.push(app)
  }
}
if (args.includes('--proof') && folder(proofs)) {
  for (const entry of readdirSync(proofs, { withFileTypes: true })) {
    if (entry.isDirectory() && /^cr-[a-f0-9]{16}$/.test(entry.name)) targets.push(join(proofs, entry.name))
  }
}
for (const target of targets) {
  rmSync(target, { recursive:true })
  console.log('Removed',target.slice(root.length))
}
for (const path of args.includes('--proof') ? [build,proofs] : [build]) {
  if (folder(path) && !readdirSync(path).length) rmdirSync(path)
}
