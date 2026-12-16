// Node 22: node mac/Tools/room-bounds.mjs [--certify] [path/to/Contents/Resources]
// --certify checks the exact published boxes, never smaller replacements.
// Read-only. A segment whose TWO endpoints are in the SAME box cannot hit
// moving geometry. This says nothing about rays leaving it, static blockers,
// incident radiance, screen-space effects, or a moving shading point.
import {readFileSync, existsSync} from 'node:fs'
import {resolve, dirname} from 'node:path'
import {fileURLToPath} from 'node:url'
import {strict as assert} from 'node:assert'
import {createHash} from 'node:crypto'

const here = fileURLToPath(import.meta.url)
const defaultResources = resolve(dirname(here), '../Build/岬雨.app/Contents/Resources')
const {min, max, sqrt, fround} = Math
const wind = 1.5, rain = 2, gust = 1.0061 // Shared.weatherPulse in [-.0106, 1.006]
const pad = .04, epsilon = .003, unit = 100 // 4 cm clearance, 3 mm float guard, cm grid
const rooms = [
  {id:'lounge', lo:[.54,3.60,18.60], hi:[12.1,7.50,26]},
  {id:'court', lo:[2.5,.86,-20], hi:[15.1,7.78,-11.35]},
  {id:'wing', lo:[15.7,.86,-20], hi:[22,7.78,26]}
]
export const ROOM_BOXES = Object.freeze([
  {id:'lounge', lo:[.54,3.60,18.76], hi:[12.1,7.50,26]},
  {id:'court', lo:[2.55,.86,-19.90], hi:[15.1,7.78,-11.40]},
  {id:'wing', lo:[15.7,.86,-20], hi:[22,7.78,26]}
].map(box=>{
  Object.freeze(box.lo)
  Object.freeze(box.hi)
  return Object.freeze(box)
}))
const half = Float64Array.from({length:32768}, (_, bits) => {
  const exp = bits >> 10
  if (exp === 31) return NaN
  return ((bits & 1023) + (exp ? 1024 : 0)) * 2 ** (max(1,exp) - 25)
})

// Reproduce Forest.init's patch intervals and weighted median sector cuts.
// Ray instances can have an extra translation between two exact refits,
// even when every vertex of a particular triangle has zero flex.
function forestSectors(groups, ix, p, h) {
  const patches = [], sectors = []
  let base = 0
  for (const g of groups) {
    const start = base
    base += g.base
    if (g.rig !== 5) continue
    const n = g.count/3, suffix = new Uint32Array(n+1)
    suffix[n] = base
    for (let t=n-1; t>=0; --t) {
      const j = g.first+3*t
      suffix[t] = min(suffix[t+1],ix[j],ix[j+1],ix[j+2])
    }
    let first = g.first, low = start, high = start
    for (let t=0; t<n; t++) {
      const j = g.first+3*t, end = j+3, upper = suffix[t+1]
      high = max(high,ix[j],ix[j+1],ix[j+2])
      if (t+1<n && (end-first<6144 || high>=upper)) continue
      assert(upper>low && upper<=base && high<upper, 'Invalid forest patch')
      const leaf = g.family===4
      let x0=Infinity, y0=Infinity, z0=Infinity, x1=-Infinity, y1=-Infinity, z1=-Infinity
      let b = 0, tip = 0
      for (let i=low; i<upper; ++i) {
        const x=p[12*i], y=p[12*i+1], z=p[12*i+2]
        x0=min(x0,x); y0=min(y0,y); z0=min(z0,z)
        x1=max(x1,x); y1=max(y1,y); z1=max(z1,z)
        b=max(b,h[24*i+(leaf?21:20)] & 32767)
        if (leaf) tip=max(tip,h[24*i+22] & 32767)
      }
      const center=[fround((x0+x1)*.5),fround((y0+y1)*.5),fround((z0+z1)*.5)]
      patches.push({center,first,count:end-first,group:g,low,upper,tip:half[tip],
        bend:(leaf ? 1.25 : 1.62)*half[b], sag:leaf ? .19*half[tip] : .104*1.62*half[b]})
      first=end; low=upper
    }
  }
  function divide(list, depth) {
    const total = list.reduce((n,item) => n+item.count, 0)
    if (list.length<2 || depth===5 || total<=2300000) {
      let bend=0, sag=0
      for (const item of list) {
        bend+=item.bend*item.count
        sag+=item.sag*item.count
      }
      // Old and new wind can be opposite. Subtract two full horizontal
      // pushes. Vertical sag is non-negative, so its range is one load.
      const push = min(.19,bend/total*.55)*wind
      const dx = 2*push*gust, dy = .155*push*(gust+.0107)+1.17*rain*sag/total*.55
      assert(Number.isFinite(dx+dy), 'Invalid forest weights')
      sectors.push({dx,dy,patches:list})
      return
    }
    const extent = [0,1,2].map(k => {
      let lo=Infinity, hi=-Infinity
      for (const {center} of list) {lo=min(lo,center[k]); hi=max(hi,center[k])}
      return fround(hi-lo)
    })
    const [x,y,z]=extent, axis=x>z ? (x>y ? 0:1) : (z>y ? 2:1)
    list.sort((a,b) => a.center[axis]-b.center[axis])
    let mid=0, sum=0
    do {sum+=list[mid++].count} while (sum<Math.floor(total/2) && mid<list.length-1)
    divide(list.slice(0,mid),depth+1)
    divide(list.slice(mid),depth+1)
  }
  if (patches.length) divide(patches,0)
  return sectors
}

// Retain only swept AABBs close enough to affect a requested room. AABB
// extrema are taken over all THREE swept vertices before any rejection.
// Every instantaneous triangle is in that convex hull, including slivers
// that enter a room while all three of their vertices remain outside.
function record(candidates, group, x0,y0,z0,x1,y1,z1) {
  for (const r of candidates) {
    if (x1<r.lo[0]-.5 || x0>r.hi[0]+.5 || z1<r.lo[2]-.5 || z0>r.hi[2]+.5 ||
        y1<r.lo[1]-.5 || y0>r.hi[1]+.5) continue
    r.obstacles.push({x0,y0,z0,x1,y1,z1,group})
  }
}

function scanPatch({low,upper,first,count,group}, {dx,dy}, candidates, ix, p, h, bytes) {
  const leaf=group.family===4
  // Independent per-vertex bounds for animateBotany. Along and across
  // are orthogonal, so rotate the two-component envelope through 360°.
  const sweep = new Float64Array(2*(upper-low))
  for (let i=low; i<upper; ++i) {
    const k=2*(i-low)
    let along, across, vertical
    if (leaf) {
      const b=half[h[24*i+21]&32767], tip=half[h[24*i+22]&32767]
      const palm=bytes[48*i+32]===6 && bytes[48*i+39]>=4
      const push=b*1.25*wind*gust
      const side=tip*.25*wind*(.41+.65*gust)*(palm?1.47:1.27)
      along=push+.035*side; across=.648*side
      vertical=.155*push+.55*side+rain*tip*(palm ? .203+.069*wind : .274)
    } else {
      const a=half[h[24*i+20]&32767]*1.62
      const push=a*wind*gust
      const flutter=a*bytes[48*i+35]/255*wind*(.107+.19*gust)
      along=push+.284*flutter; across=.973*flutter
      vertical=.119*push+.411*flutter+.104*rain*a
    }
    sweep[k]=sqrt(along*along+across*across)+dx
    sweep[k+1]=vertical+dy
  }
  for (let j=first; j<first+count; j+=3) {
    const a=ix[j], b=ix[j+1], c=ix[j+2]
    const ra=sweep[2*(a-low)], rb=sweep[2*(b-low)], rc=sweep[2*(c-low)]
    const ya=sweep[2*(a-low)+1], yb=sweep[2*(b-low)+1], yc=sweep[2*(c-low)+1]
    const ax=12*a, bx=12*b, cx=12*c
    record(candidates,group.name,
      min(p[ax]-ra,p[bx]-rb,p[cx]-rc),min(p[ax+1]-ya,p[bx+1]-yb,p[cx+1]-yc),
      min(p[ax+2]-ra,p[bx+2]-rb,p[cx+2]-rc),max(p[ax]+ra,p[bx]+rb,p[cx]+rc),
      max(p[ax+1]+ya,p[bx+1]+yb,p[cx+1]+yc),max(p[ax+2]+ra,p[bx+2]+rb,p[cx+2]+rc))
  }
}

function separation(lo,hi,b) {
  return max(lo[0]-b.x1,b.x0-hi[0],lo[1]-b.y1,b.y0-hi[1],lo[2]-b.z1,b.z0-hi[2])
}

// At fixed floor-to-ceiling height, project padded obstacles onto XZ.
// Round outwards, accumulate rectangle differences, then find the largest
// empty histogram rectangle for every row. No sampling of triangle centres.
function solve({id,lo,hi,obstacles}) {
  const w=Math.round((hi[0]-lo[0])*unit), d=Math.round((hi[2]-lo[2])*unit), stride=w+1
  const marks=new Int32Array(stride*(d+1)), heights=new Int32Array(stride), stack=new Int32Array(stride)
  const gap=pad+epsilon
  for (const b of obstacles) {
    if (separation(lo,hi,b)>gap) continue
    const x0=max(0,Math.floor((b.x0-lo[0]-gap)*unit)), x1=min(w,Math.ceil((b.x1-lo[0]+gap)*unit))
    const z0=max(0,Math.floor((b.z0-lo[2]-gap)*unit)), z1=min(d,Math.ceil((b.z1-lo[2]+gap)*unit))
    ++marks[z0*stride+x0]; --marks[z0*stride+x1]
    --marks[z1*stride+x0]; ++marks[z1*stride+x1]
  }
  let area=0, best
  for (let z=0; z<d; ++z) {
    let run=0, top=0
    for (let x=0; x<=w; ++x) {
      const k=z*stride+x
      run+=marks[k]
      marks[k]=run+(z ? marks[k-stride] : 0)
      heights[x]=(x===w || marks[k]>0) ? 0 : heights[x]+1
      while (top && heights[stack[top-1]]>heights[x]) {
        const h=heights[stack[--top]], left=top ? stack[top-1]+1 : 0
        if ((x-left)*h>area) {
          area=(x-left)*h
          best=[left,z+1-h,x,z+1]
        }
      }
      stack[top++]=x
    }
  }
  assert(best,'No safe full-height rectangle in '+id)
  const m=(start,offset) => Math.round(start*unit+offset)/unit
  return {id,lo:[m(lo[0],best[0]),lo[1],m(lo[2],best[1])],
             hi:[m(lo[0],best[2]),hi[1],m(lo[2],best[3])]}
}

function verify({id,lo,hi,obstacles}, {id:target,lo:a,hi:b}, lights) {
  assert(id===target && a.every((v,k)=>lo[k]<=v && v<b[k] && b[k]<=hi[k]),'Invalid box '+id)
  const gap=pad+epsilon, blocked=Object.create(null)
  let closest=.5, witness=null
  for (const box of obstacles) {
    if (separation(lo,hi,box)<=gap) blocked[box.group]=(blocked[box.group]||0)+1
    const s=separation(a,b,box)
    if (s<closest) {closest=s; witness=box.group}
  }
  assert(closest>=gap-1e-8,
    'Unsafe box '+id+' at '+witness+' (clearance '+(closest-epsilon).toFixed(5)+' m)')
  const inside=([x,y,z]) => x>=a[0] && x<=b[0] && y>=a[1] && y<=b[1] && z>=a[2] && z<=b[2]
  const area=(b[0]-a[0])*(b[2]-a[2]), total=(hi[0]-lo[0])*(hi[2]-lo[2])
  return {id,lo:a,hi:b,areaM2:+area.toFixed(4),coverage:+(area/total).toFixed(6),
    lights:lights.filter(inside).length,clearanceAtLeastM:Math.floor((closest-epsilon)*1000)/1000,
    nearest:witness,conflictsBeforeTrim:blocked,conflictsAfterTrim:0}
}

// Rain.metal generates no ray instances. Check the physical drops and
// splash meshes separately. The final pixel filter widens line endpoints
// in clip space, so this is deliberately not a screen-space visibility test.
function checkRain(read, boxes, tipMax) {
  const floats=(name,width) => {
    const data=read(name+'.f32')
    assert(data.length%(4*width)===0 && data.length>0,'Invalid '+name+' layout')
    const values=new Float32Array(data.buffer,data.byteOffset,data.length/4)
    assert(values.every(Number.isFinite),'Non-finite '+name)
    return values
  }
  const splashes=floats('splashes',7), outlets=floats('eaves',8), rings=floats('rainSeeds',5)
  let size=1
  for (let i=0; i<outlets.length; i+=8) {
    size=max(size,outlets[i+6])
    assert(outlets[i+6]>=.7 && size<=1.4 && outlets[i+7]>=0 && outlets[i+7]<=1,
      'Recalculate gutter and rim bounds')
  }
  for (let i=0; i<splashes.length; i+=7) {
    const x=splashes[i], z=splashes[i+2], wander=splashes[i+5]
    assert(wander>=0 && wander<=.06,'Unexpected splash spread')
    if (splashes[i+6]===1)
      assert(x<=8.26 && z>=-.01 && z<=8.77,'Unexpected pool source')
  }
  // rainTrace rejects both endpoints in rainInside. A segment could
  // still cut a top corner. Bound its horizontal speed and flight time
  // before and after the crossing using the two distinct exit faces.
  const shutter=s=>(.0109+.0142*s)*1.18*(1.21+.226*s)
  const horizontal=Math.hypot(2.716*2*1.19,.227*2*1.32)
  const vertical=8.12+3.82
  // Eaves can have larger drops but lower horizontal speed. Include the
  // attached gutter chord, flowing tail and post-impact spray. Leaf beads
  // use the largest flex in the *whole* mesh, not just today's render set.
  const launch=Math.hypot(.152,.045), accel=Math.hypot(.81*2,.052)
  const chord=.248*(launch+.124*accel)
  const gutter=shutter(size)*(launch+1.54*accel)
  const flutter=tipMax*.25*wind*(.41+.65*gust)
  const leaf=.0074*(3.17*flutter*1.594+.59*2*1.04)
  const shortTrace=max(chord,gutter,leaf,.0042*4)
  // Rim points (age <= 1, size <= 1.4) stay within .061 m of the
  // dry-tested contact. The pool and all foot wakes remain under x=9,
  // -1<z<10, even including the foot offset and expanding wave crown.
  const margin=.02+epsilon
  const dry={
    lounge:[.05,12.67,17.18,26.7,7.62],
    court:[.16,23.8,-20.5,-10.06,7.93],
    wing:[14.88,23.8,-20.5,26.24,7.93]
  }
  for (const {id,lo,hi} of boxes) {
    const [x0,x1,z0,z1,top]=dry[id]
    const distances=[lo[0]-x0,x1-hi[0],lo[2]-z0,z1-hi[2]].sort((a,b)=>a-b)
    const side=distances[0]-margin, height=top-hi[1]-margin
    assert(lo[0]>9 || lo[2]>10 || hi[2]<-1,'Pool wake could reach '+id)
    assert(min(side,height)>.061 && side>shortTrace+.013,'Spray or drip could reach '+id)
    // Add 3 mm physical radius. The longest streak has two outside
    // endpoints, requiring a second side exit or an exit above the roof.
    assert((side+distances[1]-margin-.006)/horizontal>shutter(1) &&
           (side-.003)/horizontal+(height-.003)/vertical>shutter(1),
           'Unresolved rain crossing in '+id)
  }
  return {contacts:splashes.length/7,outlets:outlets.length/8,ringSeeds:rings.length/5,
    worldSpaceClearanceM:margin-epsilon,screenSpaceFilterIncluded:false}
}

// Run after the geometry and rain streams are closed. An in-memory manifest
// may replace scene.json when calling this from bake.mjs.
export function roomBounds(directory=defaultResources, {scene,certify=false}={}) {
  const file=name=>resolve(directory,name)
  const build=!scene && existsSync(file('build.json')) ? JSON.parse(readFileSync(file('build.json'))) : null
  const hashes={}
  const read=name=>{
    const bytes=readFileSync(file(name))
    hashes[name]=createHash('sha256').update(bytes).digest('hex')
    if (build) assert.equal(hashes[name],build.resources['Resources/'+name],'Package digest mismatch for '+name)
    return bytes
  }
  if (build || existsSync(file('lighting.metal'))) {
    const code=read('lighting.metal').toString('utf8')
    if (certify && code.includes('roomVolume(')) {
      // A widened box in the shader must never pass an older CPU check.
      const helper=/inline uint roomVolume\(float3 p\)\s*\{([^}]+)\}/.exec(code)?.[1].replace(/\s+/g,'')
      const vector=/float3\(([^)]+)\)/g
      const literal=t=>t.split(',').map(x=>Number(x.replace(/f$/,'')))
      const bounds=[...helper.matchAll(vector)].map(m=>literal(m[1]))
      assert.deepEqual(bounds, ROOM_BOXES.flatMap(b=>[b.lo,b.hi]), 'Shader room bounds do not match the swept boxes')
      assert.equal(helper.replace(vector,'BOX'),ROOM_BOXES.map((_,i)=>
        'if(all(p>=BOX)&&all(p<=BOX))return'+(i+1)+'u;').join('')+'return0u;', 'Unexpected shader room selection')
    }
  }
  const json=name=>JSON.parse(read(name).toString())
  const {groups,nv,ni,stride,lights=[]}=scene??json('scene.json')
  assert(Array.isArray(groups) && groups.length && Number.isSafeInteger(nv) &&
    Number.isSafeInteger(ni) && nv>0 && ni>0,'Invalid scene dimensions')
  const bytes=read('vertices.dat'), ib=read('triangles.dat')
  assert(stride===48 && bytes.length===stride*nv && ib.length===ni*4, 'Unexpected mesh format')
  const p=new Float32Array(bytes.buffer,bytes.byteOffset,bytes.length/4)
  const h=new Uint16Array(bytes.buffer,bytes.byteOffset,bytes.length/2)
  const ix=new Uint32Array(ib.buffer,ib.byteOffset,ni)
  const candidates=rooms.map(r=>({...r,obstacles:[]}))
  let base=0, first=0
  const counts={static:0,forest:0,doors:0,glassDoors:0,pool:0,ocean:0}
  for (const g of groups) {
    const {family,rig,count}=g
    assert(g.first===first && Number.isSafeInteger(count) && count%3===0 &&
      count>0 && first+count<=ni, 'Broken index stream')
    assert(Number.isSafeInteger(g.base) && g.base>0 && base+g.base<=nv, 'Broken vertex stream')
    const vegetation=family===4 || family===5
    const sliding=rig>=1 && rig<=4
    assert(Number.isInteger(rig) && (vegetation ? rig===5 : rig===0 || sliding), 'Unknown rig')
    assert([0,1,2,3,4,5,8,9,10,11].includes(family), 'Unknown mesh family')
    assert(!sliding || family===1 || family===11, 'Unexpected moving panel')
    const n=base+g.base
    for (let i=base; i<n; ++i) {
      if (h[24*i+6]!==family || !Number.isFinite(p[12*i]+p[12*i+1]+p[12*i+2]))
        throw Error('Invalid vertex '+i+' in '+g.name)
      if (vegetation && (!Number.isFinite(p[12*i+7]) || (h[24*i+20]&0x7c00)===0x7c00 ||
          (h[24*i+21]&0x7c00)===0x7c00 || (family===4 && (h[24*i+22]&0x7c00)===0x7c00)))
        throw Error('Invalid wind factors at vertex '+i+' in '+g.name)
    }
    const kind=vegetation?'forest':sliding?(g.clear?'glassDoors':'doors'):
      family===8?'pool':family===9?'ocean':'static'
    counts[kind]+=count/3
    const slide=sliding?(rig%2===0?1:-1)*(rig<=2?1.25:1.025):0
    for (let j=first; j<first+count; j+=3) {
      const a=ix[j],b=ix[j+1],c=ix[j+2]
      if (min(a,b,c)<base || max(a,b,c)>=n) throw Error('Index outside '+g.name)
      if (!sliding && family!==8 && family!==9) continue
      const x=12*a,y=12*b,z=12*c
      if (family===9) {
        // Ocean.waveSwell: summing the absolute 11 band envelopes gives
        // <12.04 m vertically plus <1.03 m blown spray. Allow 15 m.
        assert(max(p[x+1],p[y+1],p[z+1])+15<.86-pad-epsilon,'Swell too high')
        continue
      }
      // Infinity pool waves and wakes only change world Y. Leave it unbounded.
      record(candidates,g.name,min(p[x],p[y],p[z])+min(slide,0),
        family===8?-Infinity:min(p[x+1],p[y+1],p[z+1]),min(p[x+2],p[y+2],p[z+2]),
        max(p[x],p[y],p[z])+max(slide,0),family===8?Infinity:max(p[x+1],p[y+1],p[z+1]),
        max(p[x+2],p[y+2],p[z+2]))
    }
    first+=count; base=n
  }
  assert(first===ni && base===nv, 'Incomplete manifest')
  const sectors=forestSectors(groups,ix,p,h)
  let scanned=0, tipMax=0
  for (const sector of sectors) for (const patch of sector.patches) {
    scanPatch(patch,sector,candidates,ix,p,h,bytes)
    scanned+=patch.count/3
    tipMax=max(tipMax,patch.tip)
  }
  assert(scanned===counts.forest, 'Incomplete foliage scan')
  const boxes=candidates.map((r,k)=>verify(r,certify?ROOM_BOXES[k]:solve(r),lights))
  const precipitation=checkRain(read,boxes,tipMax)
  return {certified:certify,build:build?.id??null,hashes,
    vertices:nv,triangles:ni/3,groups:groups.length,counts,sectors:sectors.length,
    limits:{wind:2,foliageWind:wind,rain,gust,clearanceM:pad,floatGuardM:epsilon,gridM:1/unit},
    precipitation,boxes}
}

if (process.argv[1] && resolve(process.argv[1])===here) {
  try {
    const args=process.argv.slice(2)
    const certify=args[0]==='--certify'
    if (certify) args.shift()
    if (args.length>1 || args[0]?.startsWith('-'))
      throw Error('Usage: node room-bounds.mjs [--certify] [path/to/Contents/Resources]')
    console.log(JSON.stringify(roomBounds(args[0],{certify}),null,2))
  } catch (error) {
    console.error('Room bounds: '+error.message)
    process.exitCode=1
  }
}
