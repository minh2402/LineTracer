"""Synthetic rallies for testing the LineTracker pipeline.
True flight uses drag + Magnus (same model the fitter assumes, but with a different drag
coefficient and a spin that decays, so the fitter is not handed the exact truth)."""
import math
import numpy as np
import sv_ref as sv

TRUE_CD = 0.60
TRUE_KD = 0.5 * sv.RHO * TRUE_CD * sv.BALL_A / sv.BALL_M


def true_accel(v, cl):
    s = np.linalg.norm(v)
    a = np.array([0.0, 0.0, -sv.G]) - TRUE_KD * s * v
    if s > 1e-6:
        d = v / s
        up = np.array([0, 0, 1.0]) - d[2] * d
        nu = np.linalg.norm(up)
        if nu > 1e-9:
            a += -cl * sv.KL * s * s * up / nu
    return a


def fly(p, v, cl, dt=1 / 2000, until=None, tmax=4.0, spin_decay=0.15):
    """Integrate until `until(p, v)` is true. Returns list of (t, p, v)."""
    out = [(0.0, p.copy(), v.copy())]
    t = 0.0
    while t < tmax:
        c = cl * math.exp(-spin_decay * t)
        a = true_accel(v, c)
        v = v + a * dt
        p = p + v * dt
        t += dt
        out.append((t, p.copy(), v.copy()))
        if until and until(p, v):
            break
    return out


def launch(p0, target, elev_deg, cl):
    """Find speed and azimuth so a ball launched at elev_deg lands at target (x, y)."""
    az = math.atan2(target[1] - p0[1], target[0] - p0[0])
    speed = 25.0
    for _ in range(4):
        lo, hi = 3.0, 75.0
        for _ in range(40):
            speed = 0.5 * (lo + hi)
            v = speed * np.array([math.cos(math.radians(elev_deg)) * math.cos(az),
                                  math.cos(math.radians(elev_deg)) * math.sin(az),
                                  math.sin(math.radians(elev_deg))])
            tr = fly(p0.copy(), v, cl, until=lambda p, v: p[2] <= 0)
            land = tr[-1][1]
            dist = math.hypot(land[0] - p0[0], land[1] - p0[1])
            want = math.hypot(target[0] - p0[0], target[1] - p0[1])
            if dist < want:
                lo = speed
            else:
                hi = speed
        err_az = math.atan2(target[1] - p0[1], target[0] - p0[0]) - math.atan2(land[1] - p0[1], land[0] - p0[0])
        az += err_az
    return v, tr


SHOT_TYPES = {
    # name: (elevation deg, lift coefficient, typical target depth from net)
    "flat":    (3.0, 0.02, 9.0),
    "topspin": (11.0, 0.22, 8.5),
    "slice":   (4.0, -0.14, 8.0),
    "lob":     (32.0, 0.08, 9.5),
}


def make_rally(rng, kinds, serve=True):
    """Returns (track list of (t, p), list of true shot dicts)."""
    side = -1.0  # near player starts (y negative)
    t_now = 1.0
    samples = []
    shots = []
    # serve
    if serve:
        p = np.array([rng.uniform(0.3, 1.0) * -side * 0 + 0.5, side * (sv.HALF_LEN + 0.2), 2.75])
        target = np.array([-0.8 * rng.uniform(1, 3), -side * rng.uniform(4.8, 6.0)])
        v, tr = launch(p, target, -6.0, 0.03)
        # the toss: up from the hand and back down to the contact point
        vz_toss = 5.2
        for k in range(1, 200):
            tt = k / 200 * 0.9
            z = 1.6 + vz_toss * tt - 0.5 * sv.G * tt * tt
            samples.append((t_now - 0.9 + tt, np.array([p[0], p[1], z])))
        p = np.array([p[0], p[1], 1.6 + vz_toss * 0.9 - 0.5 * sv.G * 0.81])
        shots.append({"kind": "flat", "serve": True, "speed_mph": np.linalg.norm(v) * sv.MPS_TO_MPH,
                      "t_hit": t_now, "cl": 0.03, "p0": p.copy(), "v0": v.copy()})
        t_now, p, v = _append_flight(samples, tr, t_now, shots[-1])
        side = -side
    else:
        p = np.array([0.0, side * 10.5, 1.0])
    for kind in kinds:
        # ball travels after the bounce until the receiver reaches it
        elev, cl, depth = SHOT_TYPES[kind]
        elev += rng.uniform(-1.5, 1.5)
        cl *= rng.uniform(0.8, 1.2)
        # p is the hitter's contact point (set by the previous flight)
        target = np.array([rng.uniform(-3.5, 3.5), -side * depth * rng.uniform(0.85, 1.15)])
        v, tr = launch(p, target, elev, cl)
        shots.append({"kind": kind, "serve": False, "speed_mph": np.linalg.norm(v) * sv.MPS_TO_MPH,
                      "t_hit": t_now, "cl": cl, "p0": p.copy(), "v0": v.copy()})
        t_now, p, v = _append_flight(samples, tr, t_now, shots[-1])
        side = -side
    return samples, shots


def _append_flight(samples, tr, t_now, shot):
    """Add the pre-bounce flight, bounce it, fly to the receiver. Returns new (t, contact point, v)."""
    for (t, p, v) in tr:
        samples.append((t_now + t, p))
    t_b = t_now + tr[-1][0]
    shot["t_bounce"] = t_b
    shot["bounce_xy"] = (tr[-1][1][0], tr[-1][1][1])
    pb, vb = tr[-1][1].copy(), tr[-1][2].copy()
    pb[2] = 0.0
    kind = shot["kind"]
    ez = {"topspin": 0.80, "slice": 0.62, "flat": 0.72, "lob": 0.75}[kind]
    eh = {"topspin": 0.78, "slice": 0.70, "flat": 0.74, "lob": 0.70}[kind]
    vb = np.array([vb[0] * eh, vb[1] * eh, -vb[2] * ez])
    ydir = math.copysign(1, vb[1])
    # receiver contacts the ball when it is falling at about 1 m, or reaches the baseline area
    tr2 = fly(pb, vb, shot["cl"] * 0.3, until=lambda p, v: (v[2] < 0 and p[2] < 1.0) or abs(p[1]) > sv.HALF_LEN + 1.5, tmax=2.5)
    for (t, p, v) in tr2[1:]:
        samples.append((t_b + t, p))
    t_end = t_b + tr2[-1][0]
    p_end = tr2[-1][1].copy()
    p_end[2] = max(p_end[2], 0.4)
    return t_end, p_end, tr2[-1][2]


def corner_camera(width=3840, height=2160, hfov_deg=78.0, pos=(-7.0, -19.0, 4.0), look=(0.0, 0.0, 0.0)):
    f = (width / 2) / math.tan(math.radians(hfov_deg) / 2)
    C = np.array(pos, float)
    L = np.array(look, float)
    zc = L - C; zc /= np.linalg.norm(zc)
    xc = np.cross(zc, np.array([0, 0, 1.0])); xc /= np.linalg.norm(xc)   # image right
    yc = np.cross(zc, xc)                                              # image down
    R = np.vstack([xc, yc, zc])
    t = -R @ C
    return sv.Camera(f, width / 2, height / 2, R, t)


def render_detections(samples, cam, fps, rng, noise_px=1.5, miss=0.1, false_rate=0.05, width=1920, height=1080, hit_times=(), occl_s=0.03):
    """Sample the ball path at the frame rate and turn it into noisy detections per frame."""
    times = np.array([s[0] for s in samples])
    t_end = times[-1]
    n = int(t_end * fps)
    det = []
    truth = []
    for i in range(n):
        t = i / fps
        k = np.searchsorted(times, t)
        k = min(max(k, 1), len(times) - 1)
        a, b = samples[k - 1], samples[k]
        w = (t - a[0]) / max(b[0] - a[0], 1e-9)
        P = a[1] + w * (b[1] - a[1])
        uv, depth = cam.project(P)
        truth.append(uv)
        cands = []
        m = miss
        if any(abs(t - th) < occl_s for th in hit_times):
            m = 0.7            # racquet and body hide the ball around contact
        if depth > 0 and 0 <= uv[0] < width and 0 <= uv[1] < height and rng.random() > m:
            cands.append((uv[0] + rng.normal(0, noise_px), uv[1] + rng.normal(0, noise_px)))
        if rng.random() < false_rate:
            cands.append((rng.uniform(0, width), rng.uniform(0, height)))
        det.append(cands)
    return det, truth


def tapped_corners(cam, rng, tap_noise_px=2.0, names=("nearLeftDoubles", "nearRightDoubles", "farRightDoubles", "farLeftDoubles")):
    world = [sv.KEYPOINTS[nm] for nm in names]
    img = []
    for (x, y) in world:
        uv, _ = cam.project(np.array([x, y, 0.0]))
        img.append((uv[0] + rng.normal(0, tap_noise_px), uv[1] + rng.normal(0, tap_noise_px)))
    return world, img
