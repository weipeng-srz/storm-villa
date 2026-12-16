#!/usr/bin/env python3
"""CPU-only comparison of fixed CapeRain views. Requires Python 3.9+, Pillow and NumPy.

Supply one or two capture folders with capture.json and native PNGs. All paths
are relative to the caller. No project checkout or build cache is required.

  python3 aa-check.py A/lenses B/lenses --out results --require-stamp --require-poses
  python3 aa-check.py A/frozen B/frozen --views 1,6,dew --frames 1:12 --out motion
  python3 aa-check.py --self-test

Motion clips (009) are walk-movie outputs recorded with PNG=1:
  ROUTE=benchmark FROM=52 TO=60 W=1280 H=720 FPS=30 LEVEL=2 PNG=1 \
    bash mac/benchmark.sh walkclip motion-A
  ... same for motion-B with another build/level ...
  python3 aa-check.py A/motion-B A/motion-B?  # see below
  python3 aa-check.py A/motion B/motion --motion --motion-frames 30:239 --out motion-cmp
  python3 aa-check.py A/motion --motion --out motion-self
Camera poses, weather, route window and output size are aligned before any
motion metric is reported. Temporal metrics per clip: mean absolute frame
change, sign-reversal flicker, edge (window frames/leaf tips) and bright
(water highlight arcs) flicker, gradient/detail energy (rain/detail loss).
A/B metrics: per-frame difference and B/A edge, detail and bright ratios,
with guardrail flags (detail loss, blur, ghosting, flicker increase).

The default is the intersection of supported named views. View 19 changed pose
and is excluded. Compare recorded camera matrices when present. Older manifests
without poses are marked named-only unless --require-poses is used.
If a lens changes, recalibrate its 1440x810 reference coordinates below.
Compare phase_rms_px and jump_pct (lower is smoother) with 10-90% edge width,
local contrast and valid coverage. The guarded score penalizes widening above
1.6 px. A low foliage extrema rate alone cannot distinguish blur from AA.
Temporal rows measure consecutive STEPS=1 frames. Freeze the clock to isolate
drift from wind and rain. Spatial metrics use the last selected frame.
Outputs are metrics.json with source hashes and metrics.tsv with B minus A.
"""
import argparse
import csv
import hashlib
from io import BytesIO
import json
import sys
from collections import defaultdict
from pathlib import Path

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("aa-check needs Python 3.9+, NumPy and Pillow")

# Coordinates on a 1440x810 pixel-centre grid. Vertical profiles use (y,x).
# kind h / v, start & end, polarity (+1 dark to light), minimum contrast, half span
LINES = {
 "1": [("roof", "h", (981,157.5,1420,140.5), -1, 9, 2.5)],
 "6": [("sill", "h", (634,529.62,854,552.33), 1, 22, 2.3)],
 "stairs": [("upper_nosing", "h", (678,473.5,1370,412.05), -1, 6, 1.13),
            ("lower_nosing", "h", (678,501.12,1370,444.66), -1, 6, 2.2)],
 "courtGlass": [
  ("cantilever", "h", (560,134.5,1135,203.5), -1, 14, 2.0),
  ("cove_outer_edge", "h", (290,211,427,222), 1, 60, 1.5)],
 "poolRake": [
  ("step_upper", "h", (1093,261.12,1324,271.47), 1, 8, 1.3),
  ("step_lower", "h", (1093,289.25,1324,303.2), 1, 8, 1.3)],
 "insideSea": [
  ("sill", "h", (286,578,817,538.5), 1, 24, 3.2),
  ("left_jamb", "v", (98,231.5,408,244.5), -1, 15, 2.5),
  ("centre_jamb", "v", (114,598.8,500,602.5), 1, 16, 2.6),
  ("ceiling_edge", "h", (65,8,1081,68.8), 1, 40, 1.2)],
 "20": [("gym_header", "h", (246,105,415,137.5), 1, 12, 1.4)],
}
# Exclude known physical mullions from the terrace light. The cove on courtGlass
# is deliberately between two mullions, so no exclusions are needed there.
LIGHTS = {
 "6":[("window_LED",(460,121.2,1390,21.0),[])],
 "1":[("upper_side_LED",(1323,186,1402,171),[(1350,1356)])],
 "courtGlass":[("lounge_side_LED",(886,335,1037,306),[]),
               ("lounge_front_LED",(294,213.5,425,224),[])],
 "insideSea":[("ceiling_LED",(65,9,1081,70),[])],
}
# Leaves, texture and water controls. Exclude the reassigned viewpoint 19.
PATCHES = {
 "6":[("sill_mask","architecture",(630,516,859,561)),("stone_wall","texture",(139,129,338,367))],
 "stairs":[("step_mask","architecture",(671,413,1335,596)),("lamina","leaf",(28,12,598,392))],
 "1":[("palm","leaf",(582,337,746,455)),("roof_trees","leaf",(1103,22,1356,136)),
      ("garden_shadow","leaf",(1026,639,1307,734)),
      ("pool","water",(551,620,828,780)),("roof_mask","architecture",(1114,147,1375,180))],
 "poolRake":[("coast_palm","leaf",(538,132,687,286)),("stair_mask","architecture",(1100,251,1324,311))],
 "courtGlass":[("soffit_detail","texture",(222,163,416,189)),
               ("jamb_mask","architecture",(230,223,278,507))],
 "insideSea":[("silhouette","leaf",(293,88,580,285)),("floor_detail","texture",(308,626,566,747)),
              ("sill_mask","architecture",(301,523,588,602))],
 "20":[("garden","leaf",(689,183,886,303))],
 "dew":[("lamina","leaf",(414,407,1039,722))],
 "3":[("near_palm","leaf",(998,79,1417,353)),("far_palm","leaf",(115,459,384,677))],
 "2":[("pool","water",(169,509,706,779))],
 "palm":[("palm","leaf",(381,28,943,503))],
 "fig":[("greenery","leaf",(477,19,1018,368))],
 "border":[("greenery","leaf",(23,77,717,389))],
 "bluff":[("greenery","leaf",(270,135,803,599))],
 "orchid":[("palm","leaf",(146,3,618,205))],
}
VIEWS = list(dict.fromkeys([*LINES, *LIGHTS, *PATCHES]))
DEFAULTS = {"DT":.016,"TIME":4.735,"WIND":.92,"RAIN":1,"EV":1,"LIGHT":1,"DAYLIGHT":1,
            "FREEZE":0,"ANGLE":-25.53973,"CLOUDS":.87,"SWELL":1,"MIST":1,"HOUR":18.5,"FOV":55.2}
WEATHER = {"rain":"RAIN","wind":"WIND","windAngle":"ANGLE","clouds":"CLOUDS","swell":"SWELL",
           "mist":"MIST","hour":"HOUR","daylight":"DAYLIGHT","lamplight":"LIGHT"}
# Keep tolerances below the subpixel displacements the edge tests measure.
# Positions are metres, angles radians and the vertical field of view degrees.
POSE_LIMITS = {"position":1e-6,"yaw":1e-6,"pitch":1e-6,"roll":1e-6,
               "zoom":1e-6,"verticalFovDegrees":1e-4,"viewProjection":1e-5}

def require(test, message):
    if not test:
        raise ValueError(message)

def check_poses(inputs,views,strict):
    for meta in inputs:
        poses=meta["poses"]
        if poses is None:
            require(not strict,"Missing camera poses in "+meta["path"])
            continue
        for view in views:
            pose=poses.get(view)
            require(isinstance(pose,dict),f"Missing camera pose {view} in {meta['path']}")
            for field in POSE_LIMITS:
                values=np.asarray(pose.get(field))
                shape={"position":(3,),"viewProjection":(16,)}.get(field,())
                require(values.shape==shape and values.dtype.kind in "fiu" and np.isfinite(values).all(),
                        f"Invalid camera {view}.{field} in {meta['path']}")
            require(pose["zoom"]>0 and 0<pose["verticalFovDegrees"]<180,
                    f"Invalid field of view for camera {view}")
            matrix=np.asarray(pose["viewProjection"],dtype=float).reshape(4,4)
            require(np.linalg.matrix_rank(matrix)==4,f"Singular camera matrix for {view}")
        meta["poses"]={v:poses[v] for v in views}
    if len(inputs)==2:
        a,b=inputs
        require(np.isclose(a["settings"]["FOV"],b["settings"]["FOV"],atol=1e-4,rtol=0),
                "Camera FOV differs")
    if any(m["poses"] is None for m in inputs):
        return "named-only"
    if len(inputs)==1:
        return "recorded"
    for v in views:
        changed=[k for k,limit in POSE_LIMITS.items()
                 if not np.allclose(a["poses"][v][k],b["poses"][v][k],rtol=0,atol=limit)]
        require(not changed,f"Camera pose differs for {v}: {', '.join(changed)}")
    return "matched"

def q(a, p=.5):
    return float(np.quantile(a,p)) if len(a) else None

def pct(x):
    return float(100*np.mean(x)) if np.size(x) else None

def robust_fit(x,y):
    # Reject spurious transitions from drops or texture, not genuine stair steps.
    keep=np.ones(len(x),bool)
    for _ in range(3):
        if keep.sum()<16: break
        m,b=np.polyfit(x[keep],y[keep],1)
        residual=y-(m*x+b)
        keep=np.abs(residual-np.median(residual))<max(.64,3.5*np.median(abs(residual)))
    return keep

def coordinates(shape, line, vertical=False):
    width = shape[0] if vertical else shape[1]
    scale = width/(810 if vertical else 1440)
    a,b,c,d=line
    x=np.arange(round(a*scale),round(c*scale))
    base_x=(x+.5)/scale-.5
    expect=(b+(base_x-a)*(d-b)/(c-a)+.5)*scale-.5
    return scale,x,expect,base_x

def profile_metrics(x, prof, origin, direction, minimum, radius, predicted):
    """Select a single monotone transition crossing at 50% locally measured contrast."""
    n=len(x); row=np.arange(n)
    grid=np.arange(prof.shape[1])[None,:]+origin[:,None]
    dist=grid-predicted[:,None]
    def flank(sign):
        # Three outer samples for a wide step, one/two for narrow stair nosings.
        width=min(.76,max(.5,radius*.26))
        near=np.abs(dist-sign*radius)<=width
        return np.sum(near*prof,axis=1)/np.maximum(1,near.sum(1))
    pre,post=flank(-1),flank(1)
    contrast=direction*(post-pre)
    normalized=(prof-pre[:,None])*direction/np.maximum(contrast[:,None],1)
    normalized=np.clip(normalized,0,1)
    a,b=normalized[:,:-1],normalized[:,1:]
    rise=b-a
    mid=(a<=.5)&(b>=.5)&(rise>.055)
    costs=np.where(mid,abs(dist[:,:-1]+.5)-.15*np.minimum(rise,1),np.inf)
    idx=costs.argmin(1)
    def crossing(level, side):
        can=(a<=level)&(b>=level)&(rise>.001)
        location=grid[:,:-1]+np.clip((level-a)/np.maximum(rise,.001),0,1)
        ii=np.arange(can.shape[1])[None,:]
        if side<0: can &= ii<=idx[:,None]
        if side>0: can &= ii>=idx[:,None]
        k=np.argmin(np.where(can,abs(ii-idx[:,None]),np.inf),axis=1)
        return np.where(can.any(1),location[row,k],np.nan)
    pos=grid[row,idx]+(.5-a[row,idx])/np.maximum(.001,rise[row,idx])
    width=crossing(.9,1)-crossing(.1,-1)
    good=(contrast>=minimum)&mid.any(1)&(abs(pos-predicted)<=max(.94,radius*.88))
    samples=np.flatnonzero(good)
    if len(samples)>20:
        good[samples[~robust_fit(x[samples],pos[samples])]]=False
    h=good&np.isfinite(width)&(width>0)
    result={"profiles":n,"valid":int(good.sum()),"valid_pct":pct(good),
            "contrast_Y":q(contrast[good]),"width10_90_px":q(width[h]),
            "transition_gain":q(np.minimum(1.,rise[row,idx][good]))}
    if good.sum()<max(24,n*.30):
        return {**result,"status":"weak_alignment_or_contrast"},good,pos
    m,b0=np.polyfit(x[good],pos[good],1)
    fit=m*x+b0
    residual=(pos-fit)/np.hypot(m,1)
    phases=np.floor((fit%1)*8).astype(int)
    cells=[np.median(residual[good&(phases==j)]) for j in range(8) if (good&(phases==j)).sum()>=3]
    adjacent=good[:-1]&good[1:]&(np.diff(x)==1)
    increments=np.diff(residual)[adjacent]
    result.update(line_drift_px=q(abs(fit[good]-predicted[good])),phase_bins=len(cells),
                  span_px=float(np.ptp(fit[good])),jump_pct=pct(abs(increments)>.55),
                  residual_p95_px=q(abs(residual[good]),.95))
    if len(cells)<7 or result["span_px"]<1.8 or len(increments)<16:
        return {**result,"status":"insufficient_phases"},good,pos
    bias=float(np.std(cells))
    # A single-sample step has 1/sqrt(12) px RMS quantisation error.
    width50=result["width10_90_px"]
    # A one-pixel box-integrated ideal step has at most 1.6px 10-90% width.
    # Keep both measurements. Broad transitions can have low phase error by blur.
    score=float(100*np.clip(1-bias*np.sqrt(12),0,1))
    status="mixed_edges" if result["residual_p95_px"]>.95 or good.mean()<.45 else "ok"
    result.update(status=status,phase_rms_px=bias,
                  straight_AA=score if status=="ok" else None,
                  AA_with_width_guard=score*min(1,(1.6/width50)**2) if status=="ok" and width50 else None)
    return result,good,pos

def line_metrics(im, spec):
    name,axis,line,sign,threshold,radius=spec
    s,x,expect,_=coordinates(im.shape,line,axis=="v")
    arr=im if axis=="h" else im.T
    span=max(4,int(np.ceil(s*radius))+2)
    origin=np.rint(expect).astype(int)-span
    grid=origin[:,None]+np.arange(span*2+1)[None,:]
    require(grid.min()>=0 and grid.max()<arr.shape[0],"Line outside image: "+name)
    strips=arr[grid,x[:,None]].astype(float)
    report,good,pos=profile_metrics(x,strips,origin,sign,threshold,max(radius*s,1.13),expect)
    return report,(good,pos)

def light_signal(im,spec):
    name,line,exclude=spec
    scale,x,expect,base=coordinates(im.shape,line)
    keep=np.ones(len(x),bool)
    for lo,hi in exclude: keep &= (base<lo)|(base>hi)
    x=x[keep]; expect=expect[keep]
    r=max(2,round(2.25*scale)); outer=max(r+3,round(5.25*scale))
    centre=np.rint(expect).astype(int)
    strips=im[centre[:,None]+np.arange(-outer,outer+1)[None,:],x[:,None]]
    level=np.max(strips[:,outer-r:outer+r+1],axis=1)
    side=max(2,round(2*scale))
    base=np.maximum(np.median(strips[:,:side],axis=1),np.median(strips[:,-side:],axis=1))
    return x,level-base

def light_metrics(im,spec):
    x,excess=light_signal(im,spec)
    lit=excess>15
    longest=gap=0
    for i,on in enumerate(lit):
        if i and x[i]-x[i-1]>1:gap=0
        gap=0 if on else gap+1
        longest=max(longest,gap)
    diff=np.abs(np.diff(excess))[np.diff(x)==1]
    return {"status":"ok","profiles":len(x),"lit":int(lit.sum()),"LED_coverage_pct":pct(lit),
            "longest_gap_px":longest,"column_jump_Y":float(diff.mean()),"peak_above_flank_Y":q(excess),
            "lit_p90_Y":q(excess,.9),"line_energy_Y":float(np.mean(np.maximum(excess,0)))}

def crop(im,roi):
    x0,y0,x1,y1=[round(z*im.shape[1]/1440) for z in roi]
    return im[y0:y1,x0:x1]

def patch_metrics(p):
    c=p[1:-1,1:-1]
    u,d,l,r=p[:-2,1:-1],p[2:,1:-1],p[1:-1,:-2],p[1:-1,2:]
    asym=np.abs(c-.25*(u+d+l+r))
    span=np.maximum.reduce([c,u,d,l,r])-np.minimum.reduce([c,u,d,l,r])
    edge=span>=16
    # One-pixel reversals along an axis are a spatial alias indicator in fine
    # foliage. Real leaflet tips can have the same signature.
    def extreme(a,b):
        return ((a-c)*(b-c)>0)&(np.minimum(abs(a-c),abs(b-c))>=16)
    spikes=extreme(u,d)|extreme(l,r)
    grad=.5*np.hypot(d-u,r-l)
    return {"status":"ok","pixels":int(c.size),"edge_density_pct":pct(edge),
            "extrema16_pct":pct(spikes),"edge_extrema_pct":pct(spikes[edge]),
            "gradient_p95_Y":q(grad.ravel(),.95),"contrast_p95_Y":q(span.ravel(),.95),
            "detail_p95_Y":q(asym.ravel(),.95),"spot24_pct":pct(c-.25*(u+d+l+r)>24),
            "mean_Y":float(c.mean()),"median_Y":q(c.ravel()),"dark5_pct":pct(c<=5)}

def readmeta(path):
    meta=path/"capture.json"
    require(meta.is_file(),"Missing "+str(meta))
    raw=meta.read_bytes()
    m=json.loads(raw)
    stamp=path/"verified-build.txt"
    if stamp.exists():require(stamp.read_text().strip()==m["build"],"Mismatched build stamp "+str(path))
    require(isinstance(m["angles"],list) and len(set(m["angles"]))==len(m["angles"]),
            "Expected a list of unique camera names in "+str(meta))
    require(m["width"]*9==m["height"]*16 and m["width"]>=960,"Need 16:9 native frames at least 960 px wide")
    options=m.get("options",{})
    require(isinstance(options,dict),"Invalid options in "+str(meta))
    require("poses" not in m or isinstance(m["poses"],dict),"Invalid poses in "+str(meta))
    weather=m.get("weather",{})
    require(isinstance(weather,dict),"Invalid weather in "+str(meta))
    settings={k:float(options.get(k,v)) for k,v in DEFAULTS.items()}
    for field,key in WEATHER.items():
        if field in weather:
            value=float(weather[field])
            require(key not in options or np.isclose(settings[key],value,rtol=0,atol=1e-4),
                    f"{key} conflicts with weather.{field} in {meta}")
            settings[key]=value
    settings.update(scale=float(m.get("scale",options.get("SCALE",1))),quality=int(m["quality"]),samples=int(m["samples"]))
    # Keep newer weather and lens switches in the comparison even if this
    # version predates a particular option. Never assume its default.
    known=DEFAULTS.keys() | {"W","H","N","LEVEL","SCALE","STEPS","JPG"}
    extras={k:v for k,v in options.items() if k not in known}
    require(all(np.isfinite(v) for v in settings.values()),"Non-finite capture setting")
    return {"path":str(path.resolve()),"build":m["build"],"driver":m.get("captureDriver"),"gpu":m.get("gpu"),
            "stamp":stamp.exists(),"steps":str(options.get("STEPS","0"))=="1","angles":m["angles"],
            "poses":m.get("poses"),"weather":weather,
            "width":m["width"],"height":m["height"],"input_width":m.get("inputWidth",m["width"]),
            "input_height":m.get("inputHeight",m["height"]),"settings":settings,"other_options":extras,
            "manifest_sha256":hashlib.sha256(raw).hexdigest()}

def readimage(m,view,index=None,levels=None):
    name=view+("-%03d"%index if index is not None else "")+".png"
    path=Path(m["path"])/name
    raw=path.read_bytes()
    m.setdefault("png_sha256",{})[name]=hashlib.sha256(raw).hexdigest()
    with Image.open(BytesIO(raw)) as p:
        require(p.format=="PNG","PNG required: "+str(path))
        require(p.size==(m["width"],m["height"]),"Size mismatch "+str(path))
        rgb=np.asarray(p.convert("RGB"))
        y=rgb@np.array([.2126,.7152,.0722],np.float32)
        if levels is not None:
            # Display codes, not a measurement of unclipped scene radiance.
            hits=(rgb>=254).sum(axis=2,dtype=np.uint8)
            levels.update(status="ok",any_channel254_pct=pct(hits>0),
                          two_channels254_pct=pct(hits>=2),white254_pct=pct(hits==3),
                          dark5_pct=pct(y<=5),mean_Y=float(y.mean()))
        return y

def temporal(m,v,start,end,last_image):
    require(1<=start<end<=m["settings"]["samples"],"Invalid frame range")
    prev=prior=None
    shape=defaultdict(list); lights=defaultdict(list)
    diffs=defaultdict(list); pulses=defaultdict(list); flow=defaultdict(list)
    patches=PATCHES.get(v,[])
    for i in range(start,end+1):
        im=last_image if i==end else readimage(m,v,i)
        cur={name:crop(im,roi).copy() for name,_,roi in patches}
        for spec in LIGHTS.get(v,[]):
            lights[spec[0]].append(light_signal(im,spec)[1])
        lines={spec[0]:line_metrics(im,spec)[1] for spec in LINES.get(v,[])}
        if prev is not None:
            for name,patch in cur.items():
                d=patch-prev[name]
                diffs[name].append(abs(d).ravel())
                if prior is not None:
                    e=prev[name]-prior[name]
                    pulses[name].append(((e*d<0)&(np.minimum(abs(e),abs(d))>32)).mean())
            for name,(a,b) in lines.items():
                good,pos=previous_lines[name]
                keep=a&good
                if keep.sum()>=max(24,len(a)*.3):
                    movement=(b-pos)[keep]
                    flow[name].append(float(np.median(movement)))
                    shape[name].append(q(abs(movement),.95))
        prior,prev=prev,cur
        previous_lines=lines
    out={}
    for name,levels in lights.items():
        signal=np.stack(levels)
        lit=signal>15
        flips=lit[:-1]!=lit[1:]
        coverage=100*lit.mean(axis=1)
        change=np.abs(np.diff(signal,axis=0))
        out[name]={"status":"ok","pairs":end-start,"LED_state_flip_pct":pct(flips),
                   "LED_min_coverage_pct":float(coverage.min()),"LED_max_coverage_pct":float(coverage.max()),
                   "LED_mean_abs_dY":float(change.mean()),"LED_peak_abs_dY":float(change.max())}
    for name,ds in diffs.items():
        a=np.concatenate(ds)
        out[name]={"status":"ok","pairs":len(ds),"mean_abs_dY":float(a.mean()),
                   "p95_abs_dY":q(a,.95),"peak_abs_dY":float(a.max()),
                   "gt8_pct":pct(a>8),"gt32_pct":pct(a>32),
                   "reversal32_pct":100*float(np.mean(pulses[name])) if pulses[name] else None}
    for spec in LINES.get(v,[]):
        name=spec[0];d=flow[name]
        out[name]={"status":"ok" if len(d)==end-start else "weak_alignment_or_contrast",
                   "pairs":len(d),"max_line_motion_px":max(map(abs,d),default=None),
                   "worst_p95_local_motion_px":max(shape[name],default=None)}
    return out

def analyze(m,views,frames):
    out={}
    for v in views:
        levels={}
        im=readimage(m,v,frames[1] if frames else None,levels)
        out[(v,"levels","frame")]=levels
        for spec in LINES.get(v,[]):
            out[(v,"line",spec[0])]=line_metrics(im,spec)[0]
        for spec in LIGHTS.get(v,[]):
            out[(v,"LED",spec[0])]=light_metrics(im,spec)
        for name,kind,roi in PATCHES.get(v,[]):
            out[(v,kind,name)]=patch_metrics(crop(im,roi))
        if frames:
            for name,vals in temporal(m,v,*frames,im).items():
                if (v,"line",name) in out and out[(v,"line",name)]["status"]!="ok":
                    vals["status"]=out[(v,"line",name)]["status"]
                out[(v,"temporal",name)]=vals
    return out

def selftest():
    # Analytical 1-D sample values. No source image is filtered.
    x=np.arange(773)
    centre=4.1+x*.071
    start=np.floor(centre).astype(int)-6
    off=start[:,None]+np.arange(13)[None,:]-centre[:,None]
    def test(ramp):
        return profile_metrics(x,20+175*ramp,start,1,20,3.6,centre)[0]
    out={"point":test((off>=0).astype(float)), "coverage":test(np.clip(off+.5,0,1)),
         "soft":test(np.clip(off/4+.5,0,1)), "flat":test(np.zeros_like(off))}
    require(out["point"]["straight_AA"]<10 and out["coverage"]["straight_AA"]>60,"Phase sensitivity failed")
    require(out["soft"]["width10_90_px"]>out["coverage"]["width10_90_px"]+1,"Edge width test failed")
    require(out["soft"]["AA_with_width_guard"]<out["coverage"]["AA_with_width_guard"],"Blur guard failed")
    require(out["flat"]["status"]!="ok","Flat region must have no line score")
    print(json.dumps(out,indent=2))


# ---------------------------------------------------------------------------
# Motion clips (P1 009). Clips come from walk-movie with PNG=1 and a route
# window; every output frame is frames/NNNNN.png with a matching camera.csv
# row. A and B must have aligned cameras, weather, route window and output
# size before their pixels are compared.
def readmotion(path):
    root=Path(path)
    walk_file=root/"walk.json"
    require(walk_file.is_file(),"Missing walk.json in "+str(root))
    raw=walk_file.read_bytes()
    w=json.loads(raw)
    require(w.get("framePngDirectory")=="frames","Motion clip needs walk-movie PNG=1 output (frames directory) in "+str(root))
    camera=root/w.get("camera","camera.csv")
    require(camera.is_file(),"Missing camera.csv in "+str(root))
    with camera.open() as file: rows=list(csv.DictReader(file))
    count=int(w["frames"])
    require(len(rows)==count,f"camera.csv has {len(rows)} rows, walk.json says {count} frames")
    require(count>=3,"A motion clip needs at least 3 frames")
    for i,row in enumerate(rows):
        require(int(row["frame"])==i,f"camera.csv frame index mismatch at row {i}")
    folder=root/"frames"
    require(folder.is_dir(),"Missing frames directory in "+str(root))
    frames=[]
    for i in range(count):
        name=f"{i:05d}.png"
        png=folder/name
        require(png.is_file(),f"Missing motion frame {png}")
        frames.append(png)
    weather={k:float(v) for k,v in (w.get("weather") or {}).items()}
    return {"path":str(root.resolve()),"manifest":w,"manifest_sha256":hashlib.sha256(raw).hexdigest(),
            "camera_sha256":hashlib.sha256(camera.read_bytes()).hexdigest(),"camera":rows,
            "frames":frames,"width":int(w["width"]),"height":int(w["height"]),
            "fps":float(w["outputFramesPerSecond"]),"build":str(w.get("build")),"route":w.get("route","movie"),
            "from":float(w.get("routeFromSeconds",0)),"to":float(w.get("routeToSeconds",w.get("durationSeconds",0))),
            "quality":int(w["quality"]),"renderScale":float(w.get("renderScale",1)),
            "headBob":bool(w.get("headBob",True)),"lightning":bool(w.get("lightning",False)),
            "exposure":float(w.get("exposure",1)),"weather":weather}

def _motion_setting(c):
    return (c["route"],round(c["from"],4),round(c["to"],4),c["width"],c["height"],round(c["fps"],4),
            c["quality"],round(c["renderScale"],5),c["headBob"],c["lightning"],round(c["exposure"],5),
            tuple(sorted(c["weather"].items())))

def motion_frame_metrics(rgb,levels=None):
    y=rgb@np.array([.2126,.7152,.0722],np.float32)
    gx=(y[1:-1,2:]-y[1:-1,:-2])*.5
    gy=(y[2:,1:-1]-y[:-2,1:-1])*.5
    grad=np.sqrt(gx*gx+gy*gy)
    detail=np.abs(y[1:-1,1:-1]-.25*(y[:-2,1:-1]+y[2:,1:-1]+y[1:-1,:-2]+y[1:-1,2:]))
    bright=y>200
    if levels is not None:
        levels.update(status="ok",mean_Y=float(y.mean()),mean_grad=float(grad.mean()),
                      detail=float(detail.mean()),bright_pct=100*float(bright.mean()),
                      edge_pct=100*float((grad>=30).mean()))
    return {"y":y,"grad_map":grad,"detail_map":detail,"bright_map":bright,
            "mean_Y":float(y.mean()),"mean_grad":float(grad.mean()),"detail":float(detail.mean()),
            "bright_pct":100*float(bright.mean()),"edge_pct":100*float((grad>=30).mean())}

def motion_temporal(cur,prev,prior):
    d=cur["y"]-prev["y"]
    out={"mean_abs_dY":float(np.abs(d).mean()),"p95_abs_dY":float(q(np.abs(d).ravel(),.95))}
    if prior is not None:
        e=prev["y"]-prior["y"]
        rev=(e*d<0)&(np.minimum(np.abs(e),np.abs(d))>32)
        out["reversal_pct"]=100*float(rev.mean())
        edge=prev["grad_map"]>=30
        out["edge_reversal_pct"]=100*float(rev[1:-1,1:-1][edge].mean()) if edge.any() else None
        bright=prev["bright_map"]|cur["bright_map"]
        out["bright_reversal_pct"]=100*float(rev[bright].mean()) if bright.any() else None
        if bright.any(): out["bright_mean_abs_dY"]=float(np.abs(d[bright]).mean())
        else: out["bright_mean_abs_dY"]=None
    else:
        out.update(reversal_pct=None,edge_reversal_pct=None,bright_reversal_pct=None,bright_mean_abs_dY=None)
    return out

def motion_run(args):
    paths=[p for p in (args.source,args.candidate) if p]
    require(paths and args.out,"Provide one or two motion clip directories and --out")
    require(not args.frames,"Use --motion-frames for motion clips, not --frames")
    clips=[readmotion(p) for p in paths]
    a=clips[0]; b=clips[1] if len(clips)>1 else None
    warnings=[]
    for c in clips:
        require(c["width"]>=320 and c["width"]*9==c["height"]*16,"Motion clips need 16:9 output at least 320 px wide")
    skip=max(0,int(args.skip or 0))
    require(skip<len(a["frames"])-2,"--skip leaves fewer than 3 frames for temporal metrics")
    if args.motion_frames:
        first,last=map(int,args.motion_frames.split(":"))
        require(len(args.motion_frames.split(":"))==2 and 0<=first<last<len(a["frames"]),"Invalid --motion-frames")
        indexes=list(range(first,last+1))
    else:
        indexes=list(range(len(a["frames"])))
    require(len(indexes)-skip>=3,"Motion range leaves fewer than 3 frames after --skip")
    if b:
        require(len(b["frames"])==len(a["frames"]),f"Frame count differs: {len(a['frames'])} vs {len(b['frames'])}")
        require((a["width"],a["height"])==(b["width"],b["height"]),"Output dimensions differ. Recapture; do not resize.")
        if a["build"]!=b["build"]:
            if args.require_same_build: require(False,f"Different builds: {a['build']} vs {b['build']}")
            warnings.append(f"different builds grouped: {a['build']} -> {b['build']}")
        sa,sb=_motion_setting(a),_motion_setting(b)
        if sa!=sb:
            names=("route","from","to","width","height","fps","quality","renderScale","headBob","lightning","exposure","weather")
            diff=[names[i] for i,(x,y) in enumerate(zip(sa,sb)) if x!=y]
            if args.require_same_build: require(False,"Clip settings differ: "+", ".join(diff))
            warnings.append("settings differ: "+", ".join(diff))
            require(args.allow_settings,"Different clip settings (camera/weather alignment): "+", ".join(diff))
        cols=(("x_m",1e-3),("y_m",1e-3),("z_m",1e-3),("yaw_rad",1e-4),("pitch_rad",1e-4),("roll_rad",1e-4),
              ("zoom",1e-4),("walk_s",1e-3),("pts_s",1e-6))
        for i,(ra,rb) in enumerate(zip(a["camera"],b["camera"])):
            for col,tol in cols:
                require(abs(float(ra[col])-float(rb[col]))<=tol,
                        f"Camera/route mismatch at frame {i}: {col} {ra[col]} vs {rb[col]} (re-align route window and weather)")
    frames_per_index=[len(a["frames"])]
    result_frames=[]
    sums=[]
    for c in clips:
        sums.append(defaultdict(float))
    temporal_pairs=0
    prev=[None,None]; prior=[None,None]
    diff_metrics=defaultdict(list)
    for i in indexes:
        rgb=[]
        img={"frame":i}
        for k,c in enumerate(clips):
            with Image.open(c["frames"][i]) as im:
                require(im.format=="PNG" and im.size==(c["width"],c["height"]),f"Invalid motion PNG {c['frames'][i]}")
                arr=np.asarray(im.convert("RGB"),dtype=np.float32)
            rgb.append(arr)
            cur=motion_frame_metrics(arr)
            enter=sums[k]
            enter["frames"]+=1
            enter["mean_Y"]+=cur["mean_Y"];enter["mean_grad"]+=cur["mean_grad"]
            enter["detail"]+=cur["detail"];enter["bright_pct"]+=cur["bright_pct"];enter["edge_pct"]+=cur["edge_pct"]
            key="A" if k==0 else "B"
            img[key]={"mean_Y":cur["mean_Y"],"mean_grad":cur["mean_grad"],"detail":cur["detail"],
                      "bright_pct":cur["bright_pct"],"edge_pct":cur["edge_pct"]}
            if prev[k] is not None:
                t=motion_temporal(cur,prev[k],prior[k])
                img[key].update(t)
                if i>=skip:
                    temporal_pairs+=1 if k==0 else 0
                    enter["temporal_frames"]+=1
                    for name,val in t.items():
                        if val is not None: enter["t_"+name]+=val
            prior[k],prev[k]=prev[k],cur
        if b:
            dy=np.abs(rgb[0]-rgb[1])
            dmax=np.max(np.abs(rgb[0]-rgb[1]),axis=2)
            ga,gb=float(prev[0]["grad_map"].mean()),float(prev[1]["grad_map"].mean())
            da,db=float(prev[0]["detail_map"].mean()),float(prev[1]["detail_map"].mean())
            ba,bb=float(prev[0]["bright_pct"]),float(prev[1]["bright_pct"])
            dm={"frame":i,"mean_abs_dY":float(dy.mean()),"p95_abs_dY":float(q(dy.ravel(),.95)),
                "p99_max_channel":float(q(dmax.ravel(),.99)),"changed24_pct":100*float((dmax>24).mean()),
                "grad_ratio":gb/ga if ga>1e-6 else None,"detail_ratio":db/da if da>1e-6 else None,
                "bright_ratio":bb/ba if ba>1e-6 else None}
            img["B_minus_A"]=dm
            for name in ("mean_abs_dY","p95_abs_dY","p99_max_channel","changed24_pct"):
                diff_metrics[name].append(dm[name])
            if ga>1e-6 and da>1e-6 and ba>1e-6 and i>=skip:
                diff_metrics["grad_ratio"].append(gb/ga)
                diff_metrics["detail_ratio"].append(db/da)
                diff_metrics["bright_ratio"].append(bb/ba)
            sums[0]["ab_"+ "changed24_pct"]+=dm["changed24_pct"]/max(1,len(indexes))
        result_frames.append(img)
    clip_summary=[]
    for k,c in enumerate(clips):
        e=sums[k]; n=max(1,int(e["frames"])); t=max(1,int(e["temporal_frames"]))
        clip_summary.append({
            "role":"A" if k==0 else "B","path":c["path"],"build":c["build"],
            "frames":n,"temporal_frames":int(e["temporal_frames"]),
            "mean_Y":e["mean_Y"]/n,"mean_grad":e["mean_grad"]/n,"detail":e["detail"]/n,
            "bright_pct":e["bright_pct"]/n,"edge_pct":e["edge_pct"]/n,
            "temporal_mean_abs_dY":e["t_mean_abs_dY"]/t if e["temporal_frames"] else None,
            "temporal_reversal_pct":e["t_reversal_pct"]/t if e["temporal_frames"] else None,
            "temporal_edge_reversal_pct":e["t_edge_reversal_pct"]/t if e["temporal_frames"] else None,
            "temporal_bright_mean_abs_dY":e["t_bright_mean_abs_dY"]/t if e["temporal_frames"] else None,
            "temporal_bright_reversal_pct":e["t_bright_reversal_pct"]/t if e["temporal_frames"] else None})
    summary={"temporal_pairs":temporal_pairs,"clips":clip_summary}
    if b:
        mean_diff=float(np.mean(diff_metrics["mean_abs_dY"]))
        p95=float(np.mean(diff_metrics["p95_abs_dY"]))
        p99=float(np.mean(diff_metrics["p99_max_channel"]))
        changed=float(np.mean(diff_metrics["changed24_pct"]))
        grad_ratio=float(np.mean(diff_metrics["grad_ratio"])) if diff_metrics["grad_ratio"] else None
        detail_ratio=float(np.mean(diff_metrics["detail_ratio"])) if diff_metrics["detail_ratio"] else None
        bright_ratio=float(np.mean(diff_metrics["bright_ratio"])) if diff_metrics["bright_ratio"] else None
        ca,cb=clip_summary
        temporal_ratio=None
        if ca["temporal_mean_abs_dY"] and cb["temporal_mean_abs_dY"] and ca["temporal_mean_abs_dY"]>1e-6:
            temporal_ratio=cb["temporal_mean_abs_dY"]/ca["temporal_mean_abs_dY"]
        flags=[]
        if grad_ratio is not None and grad_ratio<0.90: flags.append("edge-detail-loss")
        if detail_ratio is not None and detail_ratio<0.90: flags.append("detail-loss")
        if temporal_ratio is not None and temporal_ratio>1.15: flags.append("ghosting-increase")
        if ca["temporal_reversal_pct"] is not None and cb["temporal_reversal_pct"] is not None:
            if cb["temporal_reversal_pct"]>ca["temporal_reversal_pct"]*1.25+0.005: flags.append("flicker-increase")
        if ca["temporal_bright_mean_abs_dY"] and cb["temporal_bright_mean_abs_dY"]:
            if cb["temporal_bright_mean_abs_dY"]>ca["temporal_bright_mean_abs_dY"]*1.25+0.5: flags.append("bright-arc-flicker")
        if changed>1.0: flags.append("frame-difference")
        summary["A_vs_B"]={"mean_abs_dY":mean_diff,"mean_p95_abs_dY":p95,"mean_p99_max_channel":p99,
                           "mean_changed24_pct":changed,"grad_ratio":grad_ratio,"detail_ratio":detail_ratio,
                           "bright_ratio":bright_ratio,"temporal_ratio":temporal_ratio,
                           "thresholds":{"grad_ratio_min":0.90,"detail_ratio_min":0.90,"temporal_ratio_max":1.15,
                                         "reversal_increase":1.25,"changed24_pct_max":1.0},
                           "flags":flags,"ok":not flags}
    build_groups=defaultdict(list)
    for c in clips: build_groups[c["build"]].append(c["path"])
    inputs=[{k:c[k] for k in ("path","build","route","from","to","fps","width","height","quality",
                               "renderScale","headBob","lightning","exposure","weather","manifest_sha256","camera_sha256")} for c in clips]
    result={"mode":"motion","inputs":inputs,"warnings":warnings,"build_groups":dict(sorted(build_groups.items())),
            "same_build":len(build_groups)<=1,"frames":[indexes[0],indexes[-1]],"skipped":skip,
            "alignment":{"camera_columns":[c for c,_ in (("x_m",0),("y_m",0),("z_m",0),("yaw_rad",0),("pitch_rad",0),("roll_rad",0),("zoom",0),("walk_s",0))],
                         "camera_tolerances":{"position":1e-3,"angles":1e-4,"walk_s":1e-3,"pts_s":1e-6},
                         "weather_aligned":True},
            "summary":summary,"frames_detail":result_frames,
            "tool_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest()}
    dest=args.out
    require(all(Path(c["path"]) not in [dest.resolve(),*dest.resolve().parents] for c in clips),"Separate report and frame directories")
    dest.mkdir(parents=True,exist_ok=True)
    (dest/"motion.json").write_text(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
    with (dest/"motion.tsv").open("w") as file:
        w=csv.writer(file,delimiter="\t")
        w.writerow(["frame","side","metric","value"])
        for item in result_frames:
            for side in ("A","B","B_minus_A"):
                for k,v in item.get(side,{}).items():
                    clean=round(v,6) if isinstance(v,float) else v
                    w.writerow([item["frame"],side,k,clean])
    print(f"wrote {dest}, motion frames {indexes[0]}..{indexes[-1]}, clips {len(clips)}",file=sys.stderr)
    for warning in warnings:print("Warning: "+warning,file=sys.stderr)
    for c in clip_summary:
        print(f"{c['role']} {c['build']} mean_dY={c['temporal_mean_abs_dY'] if c['temporal_mean_abs_dY'] is None else round(c['temporal_mean_abs_dY'],3)} "
              f"reversal={c['temporal_reversal_pct'] if c['temporal_reversal_pct'] is None else round(c['temporal_reversal_pct'],4)}% "
              f"edge_rev={c['temporal_edge_reversal_pct'] if c['temporal_edge_reversal_pct'] is None else round(c['temporal_edge_reversal_pct'],4)}% "
              f"bright_dY={c['temporal_bright_mean_abs_dY'] if c['temporal_bright_mean_abs_dY'] is None else round(c['temporal_bright_mean_abs_dY'],3)} "
              f"grad={c['mean_grad']:.2f} detail={c['detail']:.2f}")
    if b:
        v=summary["A_vs_B"]
        fmt=lambda x: "-" if x is None else f"{x:.4g}"
        print("A->B mean_abs_dY",fmt(v["mean_abs_dY"]),"changed24_pct",fmt(v["mean_changed24_pct"]),
              "grad_ratio",fmt(v["grad_ratio"]),"detail_ratio",fmt(v["detail_ratio"]),
              "bright_ratio",fmt(v["bright_ratio"]),"temporal_ratio",fmt(v["temporal_ratio"]),
              "flags",",".join(v["flags"]) or "none")

def run():
    p=argparse.ArgumentParser(description=__doc__,formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("source",nargs="?",type=Path)
    p.add_argument("candidate",nargs="?",type=Path)
    p.add_argument("--views",help="Comma-separated fixed viewpoints")
    p.add_argument("--frames",help="Inclusive range, for example 1:12, from STEPS=1 captures")
    p.add_argument("--allow-settings",action="store_true",help="Report differing settings, never bypass camera or output size checks")
    p.add_argument("--require-stamp",action="store_true",help="Require verified-build.txt matching each capture manifest")
    p.add_argument("--require-poses",action="store_true",help="Reject legacy captures without camera records")
    p.add_argument("--require-same-build",action="store_true",help="Reject inputs from different build ids (otherwise group and warn)")
    p.add_argument("--motion",action="store_true",help="Compare walk-movie PNG=1 motion clips frame by frame (009)")
    p.add_argument("--motion-frames",help="Inclusive 0-based output frame range for motion clips, for example 30:149")
    p.add_argument("--skip",type=int,default=0,help="Leading motion frames excluded from temporal metrics (history warm-up)")
    p.add_argument("--out",type=Path)
    p.add_argument("--self-test",action="store_true")
    args=p.parse_args()
    if args.self_test:return selftest()
    if args.motion:return motion_run(args)
    require(args.source and args.out,"Provide a capture directory and --out directory")
    inputs=[readmeta(d) for d in (args.source,args.candidate) if d]
    common=[v for v in VIEWS if all(v in m["angles"] for m in inputs)]
    views=[v.strip() for v in args.views.split(",")] if args.views else common
    require(views and all(v in common for v in views),"Expected common supported viewpoints: "+",".join(common))
    require(len(set(views))==len(views),"Duplicate viewpoint")
    pose_status=check_poses(inputs,views,args.require_poses)
    frames=None
    if args.frames:
        frames=tuple(map(int,args.frames.split(":")))
        require(len(frames)==2,"--frames requires first:last")
    warnings=[]
    build_groups=defaultdict(list)
    for m in inputs: build_groups[m["build"]].append(m["path"])
    build_notes=[]
    if len(build_groups)>1:
        detail="; ".join(f"{k}: {', '.join(v)}" for k,v in sorted(build_groups.items()))
        if args.require_same_build: require(False,"Different builds (grouped): "+detail)
        build_notes.append("different builds grouped: "+detail)
    if len(inputs)==2:
        a,b=inputs
        require((a["width"],a["height"])==(b["width"],b["height"]),"Output dimensions differ. Recapture; do not resize.")
        for k,v in a["settings"].items():
            if not np.isclose(v,b["settings"][k]):warnings.append(f"{k}: {v} vs {b['settings'][k]}")
        for k in ("input_width","input_height","gpu","other_options"):
            if a[k]!=b[k]:warnings.append(f"{k}: {a[k]} vs {b[k]}")
        require(not warnings or args.allow_settings,"Different capture settings: "+", ".join(warnings))
    warnings.extend(build_notes)
    for m in inputs:
        require(m["stamp"] or not args.require_stamp,"Missing verified-build.txt in "+m["path"])
        if frames:
            require(1<=frames[0]<frames[1]<=m["settings"]["samples"],"Incorrect frame range")
            require(m["steps"],"Frame mode requires STEPS=1")
            require(m["settings"]["DT"]>0,"DT=0 is photographic integration rather than a real-time sequence")
        m["omitted_angles"]=[v for v in m["angles"] if v not in views]
    data=[analyze(m,views,frames) for m in inputs]
    rows=[]
    for key in data[0]:
        r={"view":key[0],"class":key[1],"region":key[2],"A":data[0][key]}
        if len(data)>1:
            r["B"]=data[1][key]
            if r["A"]["status"]=="ok" and r["B"]["status"]=="ok":
                r["B_minus_A"]={k:r["B"][k]-v for k,v in r["A"].items() if isinstance(v,(float,int)) and r["B"].get(k) is not None}
        rows.append(r)
    result={"inputs":inputs,"warnings":warnings,"views":views,"frames":frames,"pose_status":pose_status,
            "pose_tolerances":POSE_LIMITS,"build_groups":dict(sorted(build_groups.items())),
            "same_build":len(build_groups)<=1,
            "tool_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),"rows":rows}
    dest=args.out
    require(all(Path(m["path"]) not in [dest.resolve(),*dest.resolve().parents] for m in inputs),"Separate report and image directories")
    dest.mkdir(parents=True,exist_ok=True)
    (dest/"metrics.json").write_text(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
    with (dest/"metrics.tsv").open("w") as file:
        w=csv.writer(file,delimiter="\t")
        w.writerow(["view","category","region","metric","A","B","B_minus_A"])
        clean=lambda z:round(z,6) if isinstance(z,float) else z
        for r in rows:
            for k in dict.fromkeys([*r["A"],*r.get("B",{})]):
                w.writerow([r["view"],r["class"],r["region"],k]+[clean(r.get(t,{}).get(k)) for t in ("A","B","B_minus_A")])
    print(f"wrote {dest}, poses {pose_status}, views {','.join(views)}, {len(rows)} regions",file=sys.stderr)
    for warning in warnings:print("Settings differ: "+warning,file=sys.stderr)
    columns={"line":["AA_with_width_guard","phase_rms_px","jump_pct","width10_90_px","valid_pct"],
             "levels":["any_channel254_pct","two_channels254_pct","dark5_pct","mean_Y"],
             "LED":["LED_coverage_pct","longest_gap_px","column_jump_Y","peak_above_flank_Y"],
             "temporal":["mean_abs_dY","gt32_pct","reversal32_pct","max_line_motion_px","worst_p95_local_motion_px",
                         "LED_state_flip_pct","LED_peak_abs_dY"]}
    print("view category region | A [-> B]")
    for r in rows:
        fmt=lambda z:"-" if z is None else f"{z:.4g}" if isinstance(z,float) else str(z)
        vals=[]
        for k in ["status"]+columns.get(r["class"],["edge_extrema_pct","gradient_p95_Y","contrast_p95_Y"]):
            if k not in r["A"]:continue
            if k=="status" and all(t.get("status")=="ok" for t in [r["A"],r.get("B",r["A"])]):continue
            vals.append(k+"="+"->".join(fmt(r[t].get(k)) for t in ("A","B") if t in r))
        print(r["view"],r["class"],r["region"],"|",*vals)

if __name__=="__main__":
    try:run()
    except (OSError,ValueError,KeyError,TypeError) as error:
        sys.exit("aa: "+str(error))
