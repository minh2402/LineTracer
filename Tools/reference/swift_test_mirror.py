# Python mirror of LineTrackerTests to check the Swift tests' expectations hold.
import numpy as np, math
import sv_ref as sv, sim
cam=sim.corner_camera()
rng=np.random.default_rng(1)
def taps(noise):
    world=[sv.KEYPOINTS[n] for n in ["nearLeftDoubles","nearRightDoubles","farRightDoubles","farLeftDoubles"]]
    return world,[tuple(cam.project(np.array([x,y,0.]))[0]+rng.normal(0,noise,2)) for x,y in world]
w,i=taps(3); est,_,rms,mir=sv.calibrate(w,i,3840,2160)
print("calib f err %.2f%% C %s rms %.2f"%(100*(est.f-cam.f)/cam.f, est.centre.round(2), rms))
w,i=taps(2); est2,_,_,_=sv.calibrate(w,i,3840,2160,f_known=cam.f)
print("known fov f %.2f vs %.2f C %s"%(est2.f,cam.f,est2.centre.round(2)))
w,i=taps(2); cal,_,_,_=sv.calibrate(w,i,3840,2160)
def fit_syn(v0,cl,p0=(1,-12,1),fps=120,noise=1.5):
    p0=np.array(p0,float); v0=np.array(v0,float)
    tb=0
    while tb<3:
        tb+=1/960
        if sv.integrate(p0,v0,cl,[tb])[0][0][2]<=0: break
    n=int(tb*fps); times=[k/fps for k in range(1,n+1)]
    ps,_=sv.integrate(p0,v0,cl,times)
    obs=[(t,*(cam.project(p)[0]+rng.normal(0,noise,2))) for t,p in zip(times,ps)]
    buv=cam.project(sv.integrate(p0,v0,cl,[tb])[0][0])[0]
    fit=sv.fit_shot(cal,obs,tb,buv,1.0)
    f=sv.shot_features(fit)
    return fit,f,np.linalg.norm(v0)*sv.MPS_TO_MPH
for name,v0,cl in [("topspin",(-1,29,5.5),0.22),("slice",(0.5,26,1.8),-0.14),("lob",(0,14,11),0.05),("flat",(0,38,2.4),0.02)]:
    fit,f,tm=fit_syn(v0,cl)
    print(name,"true %.1f est %.1f (%.1f%%) cl %.3f apex %.2f launch %.1f clr %s -> %s"%(tm,f["speed_mph"],100*(f["speed_mph"]-tm)/tm,fit["cl"],f["apex_m"],f["launch_deg"],f["net_clearance_m"],sv.classify_shot(f)))
# event test
fps=120.; p=np.array([0.5,-12,1.]); v=np.array([-0.5,27,5.]); cl=0.2
path=[]; phase=0; frame=0; bf=hf=0
while frame<400:
    ps,vs=sv.integrate(p,v,0.1 if phase==2 else cl,[1/fps]); p=ps[0]; v=vs[0]; frame+=1
    if phase==0 and p[2]<=0: p[2]=0; v=np.array([v[0]*.75,v[1]*.75,-v[2]*.72]); phase=1; bf=frame
    if phase==1 and v[2]<0 and p[2]<1.0: v=np.array([0.5,-26,4.]); phase=2; hf=frame
    if phase==2 and p[2]<=0: break
    path.append(p.copy())
pts=[None]+[tuple(cam.project(q)[0]+rng.normal(0,1.5,2)) for q in path]
ev=sv.detect_events(pts,fps,cal)
print("true bounce",bf,"hit",hf,"detected",[(e["frame"],e["kind"]) for e in ev])
