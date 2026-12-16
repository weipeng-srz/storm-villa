#!/bin/bash
# Compile against the same source and scene as the signed app.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-performance}"
label="${2:-$mode-$(date +%Y%m%d-%H%M%S)-$$}"
case "$mode" in
  performance|present|paired|passes|walk|walkbench|walkclip|cost) ;;
  *) echo 'Usage: bash mac/benchmark.sh [performance|present|paired|passes|walk|walkbench|walkclip|cost] [label]' >&2; exit 2 ;;
esac
[[ "$label" =~ ^[a-zA-Z0-9_-]+$ && $# -le 2 ]] || { echo 'Invalid label or arguments' >&2; exit 2; }
app="$(bash mac/Tools/app-path.sh --require)"
res="$app/Contents/Resources"
verify(){
  codesign --verify --deep --strict "$app"
  node mac/Tools/fingerprint.mjs verify "$app" "${EXPECTED_BUILD:-}"
}
id="$(verify)"
[[ "$("$app/Contents/MacOS/CapeRain" --version)" == "$id" ]]
export EXPECTED_BUILD="$id"
export CLANG_MODULE_CACHE_PATH="$PWD/.mac-build/modules"
out="$PWD/mac/Proof/$id/$label"
[[ ! -e "$out" && ! -L "$out" ]] || { echo 'Choose an unused output label.' >&2; exit 2; }
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$PWD/mac/Proof/$id"
bin="$(mktemp -d "$PWD/.mac-build/bench-XXXXXX")"
trap 'rm -rf -- "$bin"' EXIT
compiler=(swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -swift-version 5 -target arm64-apple-macos14.0 -O -whole-module-optimization)
actors=(mac/Sources/{World,AssetCatalog,AssetValidation,HouseVisibility,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Adjustments,Walk}.swift)
render=("${actors[@]}" mac/Sources/{Rain,Renderer,StillView,Visibility,Upscaler}.swift)
echo "$out"
case "$mode" in
  performance)
    "${compiler[@]}" -D CURRENT -D PROFILE "${render[@]}" mac/Tools/perf-check.swift -o "$bin/measure"
    VIEWS="${VIEWS:-1,2,3,6}" WARMUP="${WARMUP:-4}" DURATION="${DURATION:-32}" \
      W="${W:-1920}" H="${H:-1080}" LEVEL="${LEVEL:-2}" SCALE="${SCALE:-1}" \
      "$bin/measure" "$res" "$out"
    ;;
  present)
    node mac/Tools/present-check.mjs "$bin" --build
    "$bin/present-check" --self-test
    "$bin/present-check" --verify "$app"
    VIEW="${VIEW:-1}" LEVEL="${LEVEL:-2}" WARMUP="${WARMUP:-4}" DURATION="${DURATION:-30}" \
      "$bin/present-check" "$app" "$out"
    ;;
  paired)
    "${compiler[@]}" "${render[@]}" mac/Sources/Capture.swift mac/Tools/paired-check.swift -o "$bin/paired"
    CONTROL="${CONTROL:-CAPE_NO_STILL,CAPE_NO_ROOM_CACHE}" VIEWS="${VIEWS:-1,2,3,6,9,16}" \
      WARMUP_FRAMES="${WARMUP_FRAMES:-54}" PAIRS="${PAIRS:-48}" LEVEL="${LEVEL:-2}" \
      "$bin/paired" "$res" "$out"
    ;;
  passes)
    node mac/Tools/pass-timing.mjs "$bin" --build
    PASS_MODE="${PASS_MODE:-auto}" VIEWS="${VIEWS:-1,2,3,6,9}" WARMUP_FRAMES="${WARMUP_FRAMES:-30}" \
      FRAMES="${FRAMES:-60}" LEVEL="${LEVEL:-2}" "$bin/pass-check" "$res" "$out"
    ;;
  walk)
    "${compiler[@]}" "${actors[@]}" mac/Sources/Sound.swift mac/Tools/walk-audio.swift -o "$bin/audio"
    "${compiler[@]}" "${render[@]}" mac/Sources/Capture.swift mac/Tools/walk-movie.swift -o "$bin/movie"
    fps="${FPS:-30}"; w="${W:-1280}"; h="${H:-720}"
    "$bin/audio" "$res" "$bin/audio.wav" --fps "$fps" --width "$w" --height "$h"
    W="$w" H="$h" FPS="$fps" LEVEL="${LEVEL:-2}" \
      "$bin/movie" "$res" "$out" --wav "$bin/audio.wav"
    "$bin/audio" "$res" "$bin/checked.wav" --fps "$fps" --width "$w" --height "$h" --camera "$out/camera.csv"
    cmp "$bin/audio.wav" "$bin/checked.wav"
    ;;
  walkbench)
    # Continuous acceptance route: per-segment FPS / 1% Low / P95 / P99 /
    # missed frames with event and segment labels (P0 004).
    "${compiler[@]}" -D CURRENT -D PROFILE "${render[@]}" mac/Tools/walk-bench.swift -o "$bin/walkbench"
    cmd=(env ROUTE="${ROUTE:-benchmark}" W="${W:-1280}" H="${H:-720}" FPS="${FPS:-60}" LEVEL="${LEVEL:-2}" WARMUP="${WARMUP:-2}")
    for key in FROM TO DURATION SCALE RAIN WIND DAYLIGHT LIGHT EV LIGHTNING LIGHTNING_RATE HEADBOB; do
      if [[ -n "${!key:-}" ]]; then cmd+=("$key=${!key}"); fi
    done
    "${cmd[@]}" "$bin/walkbench" "$res" "$out"
    ;;
  walkclip)
    # Render a route window through walk-movie (used for worst-segment review).
    "${compiler[@]}" "${render[@]}" mac/Sources/Capture.swift mac/Tools/walk-movie.swift -o "$bin/movie"
    cmd=(env ROUTE="${ROUTE:-benchmark}" W="${W:-1280}" H="${H:-720}" FPS="${FPS:-60}" LEVEL="${LEVEL:-2}")
    for key in FROM TO DURATION SCALE RAIN WIND DAYLIGHT LIGHT EV LIGHTNING LIGHTNING_RATE HEADBOB; do
      if [[ -n "${!key:-}" ]]; then cmd+=("$key=${!key}"); fi
    done
    "${cmd[@]}" "$bin/movie" "$res" "$out"
    ;;
  cost)
    # Geometry versus pixel cost (P1 007): same level/weather, 1080p output,
    # internal 1280x720 / 1440x810 / 1920x1080 plus a 720p-output control.
    "${compiler[@]}" -D CURRENT -D PROFILE "${render[@]}" mac/Tools/perf-check.swift -o "$bin/measure"
    mkdir -p "$out"
    cost_views="${VIEWS:-1,2,3,6}"
    for spec in "0.6666667:720" "0.75:810" "1:1080"; do
      scale="${spec%%:*}"; tag="${spec##*:}"
      VIEWS="$cost_views" W="${OW:-1920}" H="${OH:-1080}" LEVEL="${LEVEL:-2}" SCALE="$scale" \
        WARMUP="${WARMUP:-2}" DURATION="${COST_DURATION:-8}" \
        RAIN="${RAIN:-1}" WIND="${WIND:-0.92}" DAYLIGHT="${DAYLIGHT:-1}" LIGHT="${LIGHT:-1}" EV="${EV:-1}" \
        "$bin/measure" "$res" "$out/scale-$tag" >/dev/null
    done
    VIEWS="$cost_views" W=1280 H=720 LEVEL="${LEVEL:-2}" SCALE=1 \
      WARMUP="${WARMUP:-2}" DURATION="${COST_DURATION:-8}" \
      RAIN="${RAIN:-1}" WIND="${WIND:-0.92}" DAYLIGHT="${DAYLIGHT:-1}" LIGHT="${LIGHT:-1}" EV="${EV:-1}" \
      "$bin/measure" "$res" "$out/scale-720-out720" >/dev/null
    node - "$out" "$cost_views" "${LEVEL:-2}" "${COST_DURATION:-8}" "$id" <<'NODE'
const fs=require('node:fs'), path=require('node:path')
const [out,views,level,duration,build]=process.argv.slice(2)
const tags={in720:'scale-720',in810:'scale-810',in1080:'scale-1080',out720:'scale-720-out720'}
const runs={}
for(const [tag,dir] of Object.entries(tags)){
  const file=path.join(out,dir,'perf.json')
  const p=JSON.parse(fs.readFileSync(file,'utf8'))
  const viewRows={}
  for(const s of p.segments)viewRows[s.view]={name:s.name,wall:s.summary.wallMs.mean,gpu:s.summary.gpuMs.mean}
  runs[tag]={dir,inputWidth:p.inputWidth,inputHeight:p.inputHeight,outputWidth:p.width,outputHeight:p.height,
    inputMpx:p.inputWidth*p.inputHeight/1e6,outputMpx:p.width*p.height/1e6,scale:p.scale,
    wallMs:p.summary.wallMs.mean,gpuMs:p.summary.gpuMs.mean,fps:p.summary.fps,low1:p.summary.onePercentLowFps,
    frames:p.summary.frames,seconds:p.summary.wallSeconds,views:viewRows,weather:p.settings??null,
    level:p.quality,build:p.build}
}
const near=(a,b)=>Math.abs(a-b)<=Math.max(1e-6,Math.abs(b)*1e-9)
function fit2(points){ // y = a + b*x
  const n=points.length,mx=points.reduce((s,p)=>s+p.x,0)/n,my=points.reduce((s,p)=>s+p.y,0)/n
  let sxx=0,sxy=0
  for(const p of points){sxx+=(p.x-mx)**2;sxy+=(p.x-mx)*(p.y-my)}
  const b=sxy/sxx,a=my-b*mx
  let ss=0,st=0,max=0
  for(const p of points){const e=p.y-(a+b*p.x);ss+=e*e;st+=(p.y-my)**2;max=Math.max(max,Math.abs(e))}
  return {fixedMs:a,perMpxMs:b,r2:st>0?1-ss/st:1,maxAbsResidualMs:max,
    predict:x=>a+b*x}
}
function fit3(points){ // y = c0 + c1*in + c2*out (normal equations)
  const A=[[0,0,0],[0,0,0],[0,0,0]],B=[0,0,0]
  for(const p of points){
    const v=[1,p.inp,p.out]
    for(let i=0;i<3;i++){B[i]+=v[i]*p.y;for(let j=0;j<3;j++)A[i][j]+=v[i]*v[j]}
  }
  for(let i=0;i<3;i++){
    let pivot=i
    for(let r=i+1;r<3;r++)if(Math.abs(A[r][i])>Math.abs(A[pivot][i]))pivot=r
    if(Math.abs(A[pivot][i])<1e-12)return null
    ;[A[i],A[pivot]]=[A[pivot],A[i]];[B[i],B[pivot]]=[B[pivot],B[i]]
    for(let r=0;r<3;r++)if(r!==i){const f=A[r][i]/A[i][i];for(let c=i;c<3;c++)A[r][c]-=f*A[i][c];B[r]-=f*B[i]}
  }
  const [c0,c1,c2]=B.map((v,i)=>v/A[i][i])
  let max=0,ss=0,my=0
  for(const p of points)my+=p.y;my/=points.length
  let st=0
  for(const p of points){const e=p.y-(c0+c1*p.inp+c2*p.out);max=Math.max(max,Math.abs(e));ss+=e*e;st+=(p.y-my)**2}
  return {fixedMs:c0,perInputMpxMs:c1,perOutputMpxMs:c2,r2:st>0?1-ss/st:1,maxAbsResidualMs:max,
    predict:(inp,out)=>c0+c1*inp+c2*out}
}
const note=`# 降低分辨率后仍不变的阶段（固定成本）与每百万像素成本
`
const all=runs
const internal=[{x:runs.in720.inputMpx,y:runs.in720.wallMs},{x:runs.in810.inputMpx,y:runs.in810.wallMs},{x:runs.in1080.inputMpx,y:runs.in1080.wallMs}]
const internalGpu=internal.map((p,i)=>({x:p.x,y:[runs.in720.gpuMs,runs.in810.gpuMs,runs.in1080.gpuMs][i]}))
const wallFit=fit2(internal), gpuFit=fit2(internalGpu)
const pred810=wallFit.predict(runs.in810.inputMpx)
const pred810gpu=gpuFit.predict(runs.in810.inputMpx)
const three=fit3([
  {inp:runs.in720.inputMpx,out:runs.in720.outputMpx,y:runs.in720.wallMs},
  {inp:runs.in810.inputMpx,out:runs.in810.outputMpx,y:runs.in810.wallMs},
  {inp:runs.in1080.inputMpx,out:runs.in1080.outputMpx,y:runs.in1080.wallMs},
  {inp:runs.out720.inputMpx,out:runs.out720.outputMpx,y:runs.out720.wallMs},
])
const out720Pred=three?three.predict(runs.out720.inputMpx,runs.out720.outputMpx):null
const perView=Object.keys(runs.in1080.views).map(view=>{
  const pt=key=>({x:runs[key].inputMpx,y:runs[key].views[view]?.wall??NaN})
  const p720=pt('in720'),p810=pt('in810'),p1080=pt('in1080')
  const f=fit2([p720,p810,p1080])
  const g=fit2([{x:p720.x,y:runs.in720.views[view]?.gpu??NaN},{x:p810.x,y:runs.in810.views[view]?.gpu??NaN},{x:p1080.x,y:runs.in1080.views[view]?.gpu??NaN}])
  return {view,index:Number(view),name:runs.in1080.views[view]?.name,wallMs:p1080.y,gpuMs:runs.in1080.views[view]?.gpu,
    fixedMs:f.fixedMs,perMpxMs:f.perMpxMs,r2:f.r2,predicted810Ms:f.predict(p810.x),measured810Ms:p810.y,
    gpuFixedMs:g.fixedMs,gpuPerMpxMs:g.perMpxMs}
})
const result={schema:1,tool:'perf-check-cost',build,created:new Date().toISOString(),level:Number(level),
  requestedSeconds:Number(duration),views:views.split(',').map(Number),
  runs,model:{
    internalFit:{formula:'wallMs = fixedMs + perInputMpxMs * inputMpx (1080p output fixed)',...wallFit,
      gpu:{formula:'gpuMs = fixedMs + perInputMpxMs * inputMpx (1080p output fixed)',...gpuFit},
      predicted810Ms:pred810,measured810Ms:runs.in810.wallMs,deviation810Ms:runs.in810.wallMs-pred810,
      deviation810Pct:100*(runs.in810.wallMs-pred810)/runs.in810.wallMs,
      predicted810GpuMs:pred810gpu,measured810GpuMs:runs.in810.gpuMs,deviation810GpuMs:runs.in810.gpuMs-pred810gpu},
    inputOutputFit:three?{formula:'wallMs = fixedMs + perInputMpxMs * inputMpx + perOutputMpxMs * outputMpx',...three,
      predicted720OutMs:out720Pred,measured720OutMs:runs.out720.wallMs}:null,
    perView},
  method:[
    'Same level, weather and views; output 1920x1080 except the out720 control (1280x720 output, 1280x720 internal).',
    'Wall mean is the contiguous frame interval including simulation, encoding, GPU wait and drain; GPU mean is the command-buffer interval.',
    'Least squares over megapixels. fixedMs is the cost that does not change with internal resolution (CPU encode, output-resolution passes, synchronisation).',
    'predicted810Ms is obtained from the 720p and 1080p points only; measured810Ms is the independent 810p run.',
    'Stage-level attribution still requires pass-check, which currently only measures native scale; use per-view fixedMs here to spot views dominated by resolution-independent work.'
  ]}
fs.writeFileSync(path.join(out,'cost-fit.json'),JSON.stringify(result,null,2)+'\n')
const pct=x=>`${x>=0?'+':''}${x.toFixed(2)}`
let md=`# 几何成本与像素成本拟合（cost）

构建 ${build} · ${new Date().toISOString()} · 画质 ${level} · 机位 ${views} · 每档实测 ${duration} s，1080p 输出。
同一画质与天气，分别以 1280×720、1440×810、1920×1080 内部尺寸渲染到 1080p 输出，另加 1280×720→1280×720 对照。

## 测量点

| 运行 | 内部 | 输出 | 平均墙钟 ms | 平均 GPU ms | FPS | 1% Low |
|---|---|---:|---:|---:|---:|---:|
`
for(const [tag,label] of [['in720','内部 720p → 输出 1080p'],['in810','内部 810p → 输出 1080p'],['in1080','内部 1080p → 输出 1080p'],['out720','内部 720p → 输出 720p']]){
  const r=runs[tag]
  md+=`| ${label} | ${r.inputWidth}×${r.inputHeight} | ${r.outputWidth}×${r.outputHeight} | ${r.wallMs.toFixed(2)} | ${r.gpuMs.toFixed(2)} | ${r.fps.toFixed(2)} | ${r.low1==null?'—':r.low1.toFixed(2)} |\n`
}
md+=`
## 内部像素模型（1080p 输出）

\`\`\`
墙钟 ms = ${wallFit.fixedMs.toFixed(3)} + ${wallFit.perMpxMs.toFixed(3)} × 内部百万像素    (R²=${wallFit.r2.toFixed(4)}, 最大残差 ${wallFit.maxAbsResidualMs.toFixed(2)} ms)
GPU  ms = ${gpuFit.fixedMs.toFixed(3)} + ${gpuFit.perMpxMs.toFixed(3)} × 内部百万像素    (R²=${gpuFit.r2.toFixed(4)}, 最大残差 ${gpuFit.maxAbsResidualMs.toFixed(2)} ms)
\`\`\`

- 降分辨率后仍不变的固定成本（墙钟）：**${wallFit.fixedMs.toFixed(2)} ms/帧**，占 1080p 平均帧时间 ${(100*wallFit.fixedMs/runs.in1080.wallMs).toFixed(1)}%；GPU 固定部分 ${gpuFit.fixedMs.toFixed(2)} ms（占 ${(100*gpuFit.fixedMs/runs.in1080.gpuMs).toFixed(1)}%）。
- 每百万内部像素的墙钟成本 ${wallFit.perMpxMs.toFixed(3)} ms/Mpx；GPU 成本 ${gpuFit.perMpxMs.toFixed(3)} ms/Mpx。
- 用 720p 与 1080p 两点预测 810p：墙钟 ${pred810.toFixed(2)} ms，实测 ${runs.in810.wallMs.toFixed(2)} ms，偏差 ${pct(runs.in810.wallMs-pred810)} ms；GPU 预测 ${pred810gpu.toFixed(2)} ms，实测 ${runs.in810.gpuMs.toFixed(2)} ms，偏差 ${pct(runs.in810.gpuMs-pred810gpu)} ms。
- 720p 相对 1080p 的提速：墙钟 ${(runs.in1080.wallMs/runs.in720.wallMs).toFixed(2)}×，GPU ${(runs.in1080.gpuMs/runs.in720.gpuMs).toFixed(2)}×。
`
if(three){
  md+=`
## 输入与输出像素联合模型（含 720p 输出对照）

\`\`\`
墙钟 ms = ${three.fixedMs.toFixed(3)} + ${three.perInputMpxMs.toFixed(3)} × 内部百万像素 + ${three.perOutputMpxMs.toFixed(3)} × 输出百万像素
(R²=${three.r2.toFixed(4)}, 最大残差 ${three.maxAbsResidualMs.toFixed(2)} ms；720p 输出实测 ${runs.out720.wallMs.toFixed(2)} ms，模型预测 ${out720Pred.toFixed(2)} ms)
\`\`\`

## 分机位固定成本（720p/810p/1080p 三点拟合）

| 机位 | 名称 | 1080p 墙钟 ms | 固定 ms | 每 Mpx ms | R² | 810p 预测 ms | 810p 实测 ms | GPU 固定 ms |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
`
  for(const v of perView){
    md+=`| ${v.index} | ${v.name??''} | ${(v.wallMs??NaN).toFixed(2)} | ${v.fixedMs.toFixed(2)} | ${v.perMpxMs.toFixed(3)} | ${v.r2.toFixed(3)} | ${v.predicted810Ms.toFixed(2)} | ${(v.measured810Ms??NaN).toFixed(2)} | ${v.gpuFixedMs.toFixed(2)} |\n`
  }
}
md+=`
## 判读

- 固定成本占比越高，单纯降内部渲染分辨率带来的提速越小；这时应优先压缩 CPU 编码、输出分辨率阶段和同步等待，而不是继续降低内部像素。
- 分机位固定成本高且 810p 预测偏差小的机位，其成本主要不随内部像素变化；预测与实测偏差明显（>5% 或 >1 ms）说明该机位对分辨率/超分路径存在非线性开销，需要谨慎外推。
- 本拟合给出总固定成本；阶段级拆分（哪一段不随分辨率变化）仍需 pass-check 的分阶段计时（当前 pass-check 仅支持原生比例）。原始数据见 [cost-fit.json](cost-fit.json) 与各 \`scale-*\` 子目录。
`
fs.writeFileSync(path.join(out,'cost-fit.md'),md)
// Top-level meta: derived from the 1080p run's meta, marked as the cost mode.
const base=JSON.parse(fs.readFileSync(path.join(out,'scale-1080','meta.json'),'utf8'))
const meta={...base,tool:'perf-check-cost',created:result.created,
  measurement:{...(base.measurement??{}),mode:'cost',
    subRuns:Object.fromEntries(Object.entries(runs).map(([k,r])=>[k,{dir:tags[k],inputWidth:r.inputWidth,inputHeight:r.inputHeight,
      outputWidth:r.outputWidth,outputHeight:r.outputHeight,scale:r.scale,level:r.level}]))},
  workDir:out}
fs.writeFileSync(path.join(out,'meta.json'),JSON.stringify(meta,null,2)+'\n')
console.log('Saved',path.join(out,'cost-fit.md'),path.join(out,'cost-fit.json'))
console.log(`fixed ${wallFit.fixedMs.toFixed(2)} ms (${(100*wallFit.fixedMs/runs.in1080.wallMs).toFixed(1)}% of 1080p), per Mpx ${wallFit.perMpxMs.toFixed(3)} ms, 810p deviation ${pct(runs.in810.wallMs-pred810)} ms`)
NODE
    ;;
esac
# Every measurement output carries a meta.json binding build, scene fingerprint,
# actual resolution, quality, weather and feature switches (P1 008). Tools
# write their own; pass-check and present-check outputs are finalized here.
node mac/Tools/fingerprint.mjs context "$app" --finalize "$out"
verify > "$out/verified-build.txt"
echo "Verified $id · $out"
