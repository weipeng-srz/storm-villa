// Delete only known generated paths belonging to this checkout.
// Symlinks (a top-level cache/build/proof directory, route.json, a .app entry
// or a cr-* record) are reported and skipped rather than followed or removed:
// an external link and everything it points at stay untouched. User data
// (~/Pictures, preferences) and node_modules are never touched.
import { execFileSync } from 'node:child_process'
import { lstatSync, readdirSync, readFileSync, rmSync, rmdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { join, sep } from 'node:path'

const root = fileURLToPath(new URL('../../', import.meta.url))
const rootDir = root.endsWith(sep) ? root : root + sep
const args = process.argv.slice(2)
if (args.length > 1 || (args.length && args[0] !== '--proof')) {
  throw Error('Usage: npm run clean [-- --proof]')
}
const appID = 'studio.caperain.sanctuary'
const exists = path => lstatSync(path, { throwIfNoEntry: false })
const display = path => path.startsWith(rootDir) ? path.slice(rootDir.length) : path
const skipped = []
function skip(path, why) {
  skipped.push(display(path))
  console.warn('Skipped', display(path), '-', why)
}
// Only ordinary directories are cleaned; a symlink here is reported and left
// alone so the rest of the cleanup can still proceed.
function ordinaryDir(path) {
  const item = exists(path)
  if (!item) return false
  if (item.isSymbolicLink()) { skip(path, 'symbolic link'); return false }
  if (!item.isDirectory()) throw Error('Expected an ordinary directory: ' + path)
  return true
}
const mac = join(root, 'mac')
const macInfo = exists(mac)
if (!macInfo || macInfo.isSymbolicLink() || !macInfo.isDirectory()) {
  throw Error('Cape Rain source directory missing')
}
const plistPath = join(mac, 'Info.plist')
const plistInfo = exists(plistPath)
if (!plistInfo || plistInfo.isSymbolicLink() || !plistInfo.isFile() ||
    !readFileSync(plistPath, 'utf8').includes('<string>' + appID + '</string>')) {
  throw Error('Cape Rain source directory missing')
}
const targets = []
const build = join(mac, 'Build')
const proofs = join(mac, 'Proof')
const cache = join(root, '.mac-build')
const resources = join(mac, 'Resources')
const route = join(resources, 'route.json')
if (ordinaryDir(cache)) targets.push({ path: cache, kind: 'dir' })
if (ordinaryDir(resources)) {
  const item = exists(route)
  if (item) {
    if (item.isSymbolicLink()) skip(route, 'symbolic link')
    else if (item.isFile()) targets.push({ path: route, kind: 'file' })
    else skip(route, 'not a regular file')
  }
}
if (ordinaryDir(build)) {
  for (const entry of readdirSync(build, { withFileTypes: true })) {
    if (!entry.name.endsWith('.app')) continue
    const app = join(build, entry.name)
    const item = exists(app)
    if (!item) continue
    if (item.isSymbolicLink()) { skip(app, 'symbolic link'); continue }
    if (!item.isDirectory()) continue
    const plist = join(app, 'Contents', 'Info.plist')
    let id
    try {
      id = execFileSync('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', plist], { encoding:'utf8', stdio:['ignore','pipe','pipe'] }).trim()
    } catch {
      console.warn('Skipped unrecognized bundle', entry.name)
    }
    if (id === appID) targets.push({ path: app, kind: 'dir' })
  }
}
if (args.includes('--proof') && ordinaryDir(proofs)) {
  for (const entry of readdirSync(proofs, { withFileTypes: true })) {
    if (!/^cr-[a-f0-9]{16}$/.test(entry.name)) continue
    const record = join(proofs, entry.name)
    const item = exists(record)
    if (!item) continue
    if (item.isSymbolicLink()) { skip(record, 'symbolic link'); continue }
    if (item.isDirectory()) targets.push({ path: record, kind: 'dir' })
    else skip(record, 'not a directory')
  }
}
function remove(target) {
  const item = exists(target.path)
  if (!item) return
  // Re-check immediately before deletion so a symlink swapped in after the
  // scan is never followed or removed as if it were a generated path.
  if (item.isSymbolicLink()) { skip(target.path, 'symbolic link'); return }
  if (target.kind === 'dir' && !item.isDirectory()) { skip(target.path, 'not a directory'); return }
  if (target.kind === 'file' && !item.isFile()) { skip(target.path, 'not a regular file'); return }
  if (!target.path.startsWith(rootDir)) throw Error('Refusing to remove a path outside the checkout: ' + target.path)
  rmSync(target.path, { recursive: true })
  console.log('Removed', display(target.path))
}
for (const target of targets) remove(target)
for (const path of args.includes('--proof') ? [build, proofs] : [build]) {
  const item = exists(path)
  if (item && !item.isSymbolicLink() && item.isDirectory() && !readdirSync(path).length) rmdirSync(path)
}
if (skipped.length) {
  console.warn('Preserved', skipped.length, 'symbolic link(s) or non-regular generated path(s); nothing outside the checkout was touched.')
}
