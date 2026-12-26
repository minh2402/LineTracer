import numpy as np, math, sys, json
from multiprocessing import Pool
import sv_ref as sv, sim
W,Hh=3840,2160
def one(args):
    seed,fps,noise=args
    rng=np.random.default_rng(seed)
    cam=sim.corner_camera()
    world,img=sim.tapped_corners(cam,rng,tap_noise_px=4.0)
    est,H,rms,mir=sv.calibrate(world,img,W,Hh)
    kinds=list(rng.choice(["flat","topspin","slice","lob"],size=5,p=[.25,.35,.25,.15]))
    samples,shots=sim.make_rally(rng,kinds)
    det,truth=sim.render_detections(samples,cam,fps,rng,noise_px=noise,width=W,height=Hh,hit_times=[s["t_hit"] for s in shots])
    pts,events,fs=sv.analyse(det,fps,est,width=W)
    tol=max(3,int(round(0.06*fps)))
    rows=[]
    used=set()
    for s in shots:
        hf=round(s["t_hit"]*fps)
        m=[x for x in fs if abs(x["hit_frame"]-hf)<=tol and id(x) not in used]
        if m:
            x=m[0]; used.add(id(x))
            rows.append(dict(kind=s["kind"],serve=s["serve"],true_mph=s["speed_mph"],est_mph=x["features"]["speed_mph"],pred=x["type"],cl=x["features"]["cl"],true_cl=s["cl"]))
        else:
            rows.append(dict(kind=s["kind"],serve=s["serve"],true_mph=s["speed_mph"],est_mph=None,pred=None))
    extra=len(fs)-len(used)
    return dict(seed=seed,fps=fps,noise=noise,rows=rows,extra=extra,f_err=(est.f-cam.f)/cam.f)
if __name__=="__main__":
    fps=int(sys.argv[1]); noise=float(sys.argv[2]); n=int(sys.argv[3])
    with Pool(4) as p: res=p.map(one,[(s,fps,noise) for s in range(100,100+n)])
    json.dump(res,open(f"eval_{fps}_{noise}.json","w"))
    rows=[r for x in res for r in x["rows"]]
    found=[r for r in rows if r["pred"] is not None]
    print(f"fps {fps} noise {noise}px rallies {n}: shots {len(rows)} found {len(found)} ({100*len(found)/len(rows):.0f}%), extra shots {sum(x['extra'] for x in res)}")
    errs=np.array([(r["est_mph"]-r["true_mph"])/r["true_mph"] for r in found])
    print("  speed error: median %.1f%%, mean abs %.1f%%, 90th pct abs %.1f%%"%(100*np.median(errs),100*np.mean(abs(errs)),100*np.percentile(abs(errs),90)))
    for k in ["flat","topspin","slice","lob"]:
        sub=[r for r in found if r["kind"]==k and not r["serve"]]
        if sub:
            from collections import Counter
            c=Counter(r["pred"] for r in sub)
            print(f"  {k:8s} n={len(sub):3d} correct {100*c[k]/len(sub):.0f}%  {dict(c)}")
    sv_=[r for r in found if r["serve"]]
    if sv_: print("  serves n=%d speed err mean abs %.1f%%"%(len(sv_),100*np.mean([abs(r['est_mph']-r['true_mph'])/r['true_mph'] for r in sv_])))
    print("  focal err mean abs %.1f%%"%(100*np.mean([abs(x['f_err']) for x in res])))
