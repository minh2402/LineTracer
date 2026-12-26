"""
LineTracker reference implementation (Python mirror of the Swift core).

Every function here has a Swift twin in LineTracker/Core/. The Swift code was
written from this file, so a change to an algorithm should be made in both.
Only numpy is used.
"""
import math
import numpy as np

# ---------------------------------------------------------------- physics
G = 9.81
RHO = 1.20            # air density kg/m^3
BALL_R = 0.0335       # m
BALL_M = 0.0577       # kg
BALL_A = math.pi * BALL_R ** 2
CD = 0.55             # drag coefficient used by the fitter
KD = 0.5 * RHO * CD * BALL_A / BALL_M   # drag accel = KD * |v| * v
KL = 0.5 * RHO * BALL_A / BALL_M        # lift accel = CL * KL * |v|^2
MPS_TO_MPH = 2.236936

# ---------------------------------------------------------------- court (metres)
# origin = centre of the net on the ground, x across the court, y along it, z up
HALF_LEN = 11.885
HALF_W_DOUBLES = 5.485
HALF_W_SINGLES = 4.115
SERVICE_Y = 6.40
NET_H_CENTRE = 0.914
NET_H_POST = 1.07
POST_X = 6.40

# named keypoints the user can tap (world x, y). Near = the end nearer the camera.
KEYPOINTS = {
    "nearLeftDoubles":  (-HALF_W_DOUBLES, -HALF_LEN),
    "nearRightDoubles": ( HALF_W_DOUBLES, -HALF_LEN),
    "farRightDoubles":  ( HALF_W_DOUBLES,  HALF_LEN),
    "farLeftDoubles":   (-HALF_W_DOUBLES,  HALF_LEN),
    "nearLeftSingles":  (-HALF_W_SINGLES, -HALF_LEN),
    "nearRightSingles": ( HALF_W_SINGLES, -HALF_LEN),
    "farRightSingles":  ( HALF_W_SINGLES,  HALF_LEN),
    "farLeftSingles":   (-HALF_W_SINGLES,  HALF_LEN),
    "nearServiceLeft":  (-HALF_W_SINGLES, -SERVICE_Y),
    "nearServiceRight": ( HALF_W_SINGLES, -SERVICE_Y),
    "nearServiceT":     (0.0, -SERVICE_Y),
    "farServiceLeft":   (-HALF_W_SINGLES,  SERVICE_Y),
    "farServiceRight":  ( HALF_W_SINGLES,  SERVICE_Y),
    "farServiceT":      (0.0,  SERVICE_Y),
}


def net_height(x):
    return NET_H_CENTRE + (NET_H_POST - NET_H_CENTRE) * min(abs(x) / POST_X, 1.0)


# ---------------------------------------------------------------- small linear algebra
def solve_linear(A, b):
    """Gaussian elimination with partial pivoting. Mirrors LinAlg.solve in Swift."""
    A = [list(map(float, r)) for r in A]
    b = list(map(float, b))
    n = len(b)
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(A[r][c]))
        if abs(A[p][c]) < 1e-14:
            return None
        A[c], A[p] = A[p], A[c]
        b[c], b[p] = b[p], b[c]
        for r in range(c + 1, n):
            f = A[r][c] / A[c][c]
            if f == 0.0:
                continue
            for k in range(c, n):
                A[r][k] -= f * A[c][k]
            b[r] -= f * b[c]
    x = [0.0] * n
    for r in range(n - 1, -1, -1):
        s = b[r] - sum(A[r][k] * x[k] for k in range(r + 1, n))
        x[r] = s / A[r][r]
    return x


def least_squares(rows, rhs, ridge=0.0):
    """Solve min |Ax-b|^2 via normal equations (+ optional ridge)."""
    A = np.asarray(rows, float)
    b = np.asarray(rhs, float)
    AtA = A.T @ A + ridge * np.eye(A.shape[1])
    Atb = A.T @ b
    return solve_linear(AtA.tolist(), Atb.tolist())


# ---------------------------------------------------------------- homography
def _normaliser(pts):
    pts = np.asarray(pts, float)
    c = pts.mean(axis=0)
    d = np.mean(np.linalg.norm(pts - c, axis=1))
    s = math.sqrt(2.0) / max(d, 1e-9)
    return np.array([[s, 0, -s * c[0]], [0, s, -s * c[1]], [0, 0, 1.0]])


def homography(world_xy, image_uv):
    """Normalised DLT with h33 = 1, least squares for >= 4 points. world -> image."""
    assert len(world_xy) >= 4
    Tw = _normaliser(world_xy)
    Ti = _normaliser(image_uv)
    rows, rhs = [], []
    for (X, Y), (u, v) in zip(world_xy, image_uv):
        x, y, _ = Tw @ [X, Y, 1.0]
        uu, vv, _ = Ti @ [u, v, 1.0]
        rows.append([x, y, 1, 0, 0, 0, -uu * x, -uu * y]); rhs.append(uu)
        rows.append([0, 0, 0, x, y, 1, -vv * x, -vv * y]); rhs.append(vv)
    h = least_squares(rows, rhs)
    if h is None:
        return None
    Hn = np.array([[h[0], h[1], h[2]], [h[3], h[4], h[5]], [h[6], h[7], 1.0]])
    H = np.linalg.inv(Ti) @ Hn @ Tw
    return H / H[2, 2]


def apply_h(H, p):
    q = H @ [p[0], p[1], 1.0]
    return np.array([q[0] / q[2], q[1] / q[2]])


# ---------------------------------------------------------------- camera
def rodrigues(w):
    th = np.linalg.norm(w)
    if th < 1e-12:
        return np.eye(3)
    k = w / th
    Kx = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + math.sin(th) * Kx + (1 - math.cos(th)) * Kx @ Kx


def rot_to_vec(R):
    c = (np.trace(R) - 1) / 2
    c = max(-1.0, min(1.0, c))
    th = math.acos(c)
    if th < 1e-9:
        return np.zeros(3)
    v = np.array([R[2, 1] - R[1, 2], R[0, 2] - R[2, 0], R[1, 0] - R[0, 1]])
    s = math.sin(th)
    if abs(s) < 1e-6:          # ~180 degrees
        # fall back: axis from the largest diagonal
        i = int(np.argmax(np.diag(R)))
        a = np.sqrt(max((R[i, i] + 1) / 2, 0))
        axis = np.zeros(3); axis[i] = a
        for j in range(3):
            if j != i:
                axis[j] = R[i, j] / (2 * a)
        return axis / np.linalg.norm(axis) * th
    return v / (2 * s) * th


class Camera:
    """Pinhole camera, square pixels, principal point = image centre."""

    def __init__(self, f, cx, cy, R, t):
        self.f, self.cx, self.cy = float(f), float(cx), float(cy)
        self.R = np.asarray(R, float)
        self.t = np.asarray(t, float)

    @property
    def K(self):
        return np.array([[self.f, 0, self.cx], [0, self.f, self.cy], [0, 0, 1.0]])

    @property
    def P(self):
        return self.K @ np.hstack([self.R, self.t.reshape(3, 1)])

    @property
    def centre(self):
        return -self.R.T @ self.t

    def project(self, X):
        Xc = self.R @ X + self.t
        return np.array([self.f * Xc[0] / Xc[2] + self.cx, self.f * Xc[1] / Xc[2] + self.cy]), Xc[2]

    def ray_plane_z(self, uv, z):
        """Point where the pixel's ray meets the horizontal plane at height z."""
        d_cam = np.array([(uv[0] - self.cx) / self.f, (uv[1] - self.cy) / self.f, 1.0])
        d = self.R.T @ d_cam
        C = self.centre
        if abs(d[2]) < 1e-9:
            return None
        s = (z - C[2]) / d[2]
        if s <= 0:
            return None
        return C + s * d


def focal_from_homography(H, cx, cy, width):
    a = [H[0, j] - cx * H[2, j] for j in range(3)]
    b = [H[1, j] - cy * H[2, j] for j in range(3)]
    c = [H[2, j] for j in range(3)]
    cands = []
    den1 = c[0] * c[1]
    if abs(den1) > 1e-15:
        f2 = -(a[0] * a[1] + b[0] * b[1]) / den1
        if f2 > 0:
            cands.append((math.sqrt(f2), abs(den1)))
    den2 = c[1] ** 2 - c[0] ** 2
    if abs(den2) > 1e-15:
        f2 = (a[0] ** 2 + b[0] ** 2 - a[1] ** 2 - b[1] ** 2) / den2
        if f2 > 0:
            cands.append((math.sqrt(f2), abs(den2)))
    # keep plausible phone lenses: 30..120 degrees horizontal FOV
    fmin = (width / 2) / math.tan(math.radians(120) / 2)
    fmax = (width / 2) / math.tan(math.radians(30) / 2)
    good = [(f, w) for f, w in cands if fmin <= f <= fmax]
    if not good:
        return None
    return sum(f * w for f, w in good) / sum(w for _, w in good)


def pose_from_homography(H, f, cx, cy):
    K = np.array([[f, 0, cx], [0, f, cy], [0, 0, 1.0]])
    Ki = np.linalg.inv(K)
    h1, h2, h3 = Ki @ H[:, 0], Ki @ H[:, 1], Ki @ H[:, 2]
    lam = 2.0 / (np.linalg.norm(h1) + np.linalg.norm(h2))
    if (lam * h3)[2] < 0:       # court must be in front of the camera
        lam = -lam
    r1, r2, t = lam * h1, lam * h2, lam * h3
    r1 = r1 / np.linalg.norm(r1)
    r2 = r2 - (r1 @ r2) * r1
    r2 = r2 / np.linalg.norm(r2)
    r3 = np.cross(r1, r2)
    R = np.column_stack([r1, r2, r3])
    return R, t


def calibrate(world_xy, image_uv, width, height, f_known=None, iters=30):
    """Court calibration: homography -> focal length -> pose -> LM refinement.
    Returns (Camera, H, rms_px, mirrored)."""
    world_xy = [tuple(p) for p in world_xy]
    cx, cy = width / 2.0, height / 2.0
    mirrored = False
    for attempt in range(2):
        H = homography(world_xy, image_uv)
        if H is None:
            return None
        f = f_known or focal_from_homography(H, cx, cy, width) or (width / 2) / math.tan(math.radians(70) / 2)
        R, t = pose_from_homography(H, f, cx, cy)
        cam = Camera(f, cx, cy, R, t)
        if cam.centre[2] > 0:
            break
        # the tapped corners describe a mirror image of the court: flip x and retry
        world_xy = [(-x, y) for x, y in world_xy]
        mirrored = not mirrored
    cam = refine_camera(cam, world_xy, image_uv, fix_f=f_known is not None, iters=iters)
    res = [np.linalg.norm(cam.project(np.array([x, y, 0.0]))[0] - np.asarray(uv)) for (x, y), uv in zip(world_xy, image_uv)]
    rms = math.sqrt(sum(r * r for r in res) / len(res))
    return cam, H, rms, mirrored


def _cam_from_params(p, cx, cy):
    return Camera(p[0], cx, cy, rodrigues(np.asarray(p[1:4])), np.asarray(p[4:7]))


def refine_camera(cam, world_xy, image_uv, fix_f=False, iters=30):
    p = np.concatenate([[cam.f], rot_to_vec(cam.R), cam.t])
    cx, cy = cam.cx, cam.cy

    def resid(p):
        c = _cam_from_params(p, cx, cy)
        r = []
        for (x, y), uv in zip(world_xy, image_uv):
            q, _ = c.project(np.array([x, y, 0.0]))
            r.extend([q[0] - uv[0], q[1] - uv[1]])
        # weak prior keeps f sane with only 4 points
        r.append((p[0] - cam.f) / max(cam.f, 1) * 2.0)
        return np.array(r)

    free = list(range(1, 7)) if fix_f else list(range(7))
    p = levenberg_marquardt(resid, p, free, steps=[max(cam.f * 1e-4, 1e-3)] + [1e-5] * 3 + [1e-4] * 3, iters=iters)
    return _cam_from_params(p, cx, cy)


def levenberg_marquardt(resid, p0, free, steps, iters=30, lam=1e-3):
    p = np.asarray(p0, float).copy()
    r = resid(p)
    cost = r @ r
    for _ in range(iters):
        J = np.zeros((len(r), len(free)))
        for j, idx in enumerate(free):
            dp = p.copy(); dp[idx] += steps[idx]
            J[:, j] = (resid(dp) - r) / steps[idx]
        JtJ = J.T @ J
        Jtr = J.T @ r
        improved = False
        for _ in range(8):
            A = JtJ + lam * np.diag(np.diag(JtJ) + 1e-9)
            d = solve_linear(A.tolist(), (-Jtr).tolist())
            if d is None:
                lam *= 10
                continue
            pn = p.copy()
            for j, idx in enumerate(free):
                pn[idx] += d[j]
            rn = resid(pn)
            cn = rn @ rn
            if cn < cost:
                p, r, cost = pn, rn, cn
                lam = max(lam / 3, 1e-9)
                improved = True
                break
            lam *= 10
        if not improved:
            break
        if np.max(np.abs(d)) < 1e-7:
            break
    return p


# ---------------------------------------------------------------- flight model
def ball_accel(v, cl):
    s = np.linalg.norm(v)
    a = np.array([0.0, 0.0, -G]) - KD * s * v
    if s > 1e-6:
        d = v / s
        up = np.array([0.0, 0.0, 1.0]) - d[2] * d
        nu = np.linalg.norm(up)
        if nu > 1e-9:
            a += -cl * KL * s * s * up / nu       # topspin (cl > 0) pushes the ball down
    return a


def integrate(p0, v0, cl, times, dt=1.0 / 480):
    """RK4; returns positions (and velocities) at the requested sorted times (>= 0)."""
    p = np.asarray(p0, float).copy()
    v = np.asarray(v0, float).copy()
    t = 0.0
    out_p, out_v = [], []
    for T in times:
        while t < T - 1e-12:
            h = min(dt, T - t)
            k1v = ball_accel(v, cl); k1p = v
            k2v = ball_accel(v + 0.5 * h * k1v, cl); k2p = v + 0.5 * h * k1v
            k3v = ball_accel(v + 0.5 * h * k2v, cl); k3p = v + 0.5 * h * k2v
            k4v = ball_accel(v + h * k3v, cl); k4p = v + h * k3v
            p = p + h / 6 * (k1p + 2 * k2p + 2 * k3p + k4p)
            v = v + h / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
            t += h
        out_p.append(p.copy()); out_v.append(v.copy())
    return out_p, out_v


# ---------------------------------------------------------------- tracking
class TrackerConfig:
    def __init__(self, fps, width=1920):
        s = width / 1920.0
        self.fps = fps
        self.gate_px = (60.0 * (60.0 / fps) + 25.0) * s   # how far from the prediction a detection may be
        self.max_missed = max(3, int(round(0.12 * fps)))
        self.max_init_step_px = (120.0 * (60.0 / fps) + 20.0) * s
        self.outlier_px = (6.0 + 240.0 / fps) * s
        self.triplet_tol_px = (8.0 + 300.0 / fps) * s


def _triplet(detections, i, cfg):
    """A detection at frame i that starts three roughly evenly spaced detections
    (frames i, i+a, i+a+b with a, b in 1..2). Random false detections almost never do this."""
    best = None
    n = len(detections)
    for c in detections[i]:
        for a in (1, 2):
            if i + a >= n:
                continue
            for p in detections[i + a]:
                d1 = (p[0] - c[0], p[1] - c[1])
                step = math.hypot(*d1) / a
                if step < 0.5 or step > cfg.max_init_step_px:
                    continue
                for b in (1, 2):
                    if i + a + b >= n:
                        continue
                    for q in detections[i + a + b]:
                        pred = (p[0] + d1[0] / a * b, p[1] + d1[1] / a * b)
                        err = math.hypot(q[0] - pred[0], q[1] - pred[1])
                        if err <= cfg.triplet_tol_px * b and (best is None or err < best[0]):
                            best = (err, c, (d1[0] / a, d1[1] / a))
    return best


def track(detections, cfg):
    """detections: list (per frame) of lists of (u, v). Returns list of (u,v) or None per frame.
    Constant-velocity predictor and nearest-neighbour association. When the ball is not where
    it was expected (a hit, a bounce, a lost ball) the tracker jumps to any detection that starts
    a consistent three-frame run."""
    out = [None] * len(detections)
    pos = None; vel = None; missed = 0
    for i, cands in enumerate(detections):
        if pos is not None:
            pred = pos + vel * (missed + 1)
            best, bd = None, 1e18
            for c in cands:
                d = math.hypot(c[0] - pred[0], c[1] - pred[1])
                if d < bd:
                    best, bd = c, d
            gate = cfg.gate_px * (1 + 0.5 * missed)
            if best is not None and bd <= gate:
                newp = np.asarray(best, float)
                newv = (newp - pos) / (missed + 1)
                vel = 0.5 * vel + 0.5 * newv if bd < gate * 0.5 else newv
                pos = newp; missed = 0
                out[i] = (float(newp[0]), float(newp[1]))
                continue
            missed += 1
            if missed > cfg.max_missed:
                pos = None
        trip = _triplet(detections, i, cfg) if cands else None
        if trip is not None:
            _, c, v = trip
            pos = np.asarray(c, float); vel = np.asarray(v, float); missed = 0
            out[i] = (float(c[0]), float(c[1]))
    return out


def remove_outliers(points, fps, thresh_px=None):
    """Drop isolated points that disagree with a local quadratic fit of their neighbours."""
    n = len(points)
    W = max(3, int(round(0.06 * fps)))
    thresh = thresh_px or (6.0 + 240.0 / fps)
    out = list(points)
    for i in range(n):
        if points[i] is None:
            continue
        idx = [j for j in range(max(0, i - W), min(n, i + W + 1)) if j != i and points[j] is not None]
        left = [j for j in idx if j < i]
        right = [j for j in idx if j > i]
        if len(left) < 2 or len(right) < 2:
            continue
        # a point is an outlier only if BOTH one-sided fits disagree with it (keeps kinks)
        errs = []
        for side in (left, right):
            if len(side) < 3:
                side = left + right
            ts = np.array(side, float) - i
            for k in range(2):
                ys = np.array([points[j][k] for j in side])
                c = np.polyfit(ts, ys, 2 if len(side) >= 3 else 1)
                errs.append(abs(np.polyval(c, 0.0) - points[i][k]))
        e_left = max(errs[0], errs[1]); e_right = max(errs[2], errs[3])
        if min(e_left, e_right) > thresh:
            out[i] = None
    return out


# ---------------------------------------------------------------- events
def _hinge_rss(ts, ys):
    """RSS of a plain quadratic vs a 'hinge' (velocity and acceleration may jump at t=0,
    position stays continuous). Returns (rss_quad, rss_hinge, coefficients of the hinge)."""
    ts = np.asarray(ts, float)
    tp = np.maximum(ts, 0.0)
    Aq = np.column_stack([np.ones_like(ts), ts, ts * ts])
    Ah = np.column_stack([np.ones_like(ts), ts, ts * ts, tp, tp * tp])
    out_q, out_h, coef = 0.0, 0.0, []
    for y in ys:
        y = np.asarray(y, float)
        cq = least_squares(Aq, y, ridge=1e-9)
        ch = least_squares(Ah, y, ridge=1e-9)
        if cq is None or ch is None:
            return None
        rq = y - Aq @ np.array(cq); rh = y - Ah @ np.array(ch)
        out_q += float(rq @ rq); out_h += float(rh @ rh)
        coef.append(ch)
    return out_q, out_h, coef


class EventConfig:
    window_s = 0.12          # points used on each side of a candidate event
    min_side_points = 3
    max_side_gap_s = 0.10    # an event may sit inside a detection gap this long
    chi2_threshold = 30.0    # how much better the hinge must fit, in units of noise^2
    min_turn = 0.35          # velocity change relative to speed
    suppress_s = 0.10        # keep only the strongest event inside this span
    double_bounce_s = 0.8     # two bounces on one side closer than this can't both be bounces
    hidden_hit_factor = 0.15 # a hidden hit between bounces on both sides may be this much weaker


def _event_stats(points, idx_arr, i, fps, W, lo_bound, hi_bound, cfg):
    """Hinge test at frame i using points strictly between the neighbouring events."""
    lo = np.searchsorted(idx_arr, max(i - W, lo_bound))
    hi = np.searchsorted(idx_arr, min(i + W, hi_bound), side="right")
    win = idx_arr[lo:hi]
    win = win[(win > lo_bound) | (lo_bound < 0)]
    win = win[(win < hi_bound) | (hi_bound >= 10 ** 9)]
    left = win[win < i]; right = win[win > i]
    here = 1 if points[i] is not None else 0
    if len(left) + here < cfg.min_side_points or len(right) + here < cfg.min_side_points:
        return None
    if len(left) == 0 or len(right) == 0:
        return None
    if (i - left.max() > cfg.max_side_gap_s * fps + 1) or (right.min() - i > cfg.max_side_gap_s * fps + 1):
        return None
    ts = (win - i) / fps
    r = _hinge_rss(ts, [[points[j][0] for j in win], [points[j][1] for j in win]])
    if r is None:
        return None
    rq, rh, coef = r
    vl = np.array([coef[0][1], coef[1][1]])
    vr = vl + np.array([coef[0][3], coef[1][3]])
    pos = np.array([coef[0][0], coef[1][0]])
    dof = max(len(win) * 2 - 10, 1)
    return dict(gain=rq - rh, rh=rh, dof=dof, vl=vl, vr=vr, uv=pos)


def _localise(points, idx_arr, i, fps, W, bnd, cfg):
    """Slide the kink across one fixed set of points and keep the best-fitting place."""
    lo_b, hi_b = bnd
    lo = np.searchsorted(idx_arr, max(i - W, lo_b + 1))
    hi = np.searchsorted(idx_arr, min(i + W, hi_b - 1), side="right")
    win = idx_arr[lo:hi]
    if len(win) < 2 * cfg.min_side_points:
        return i
    best, best_rss = i, None
    half = max(2, W // 2)
    for k in range(i - half, i + half + 1):
        nl = int(np.sum(win < k)) + (1 if points[k] is not None else 0) if 0 <= k < len(points) else 0
        nr = int(np.sum(win > k))
        if nl < cfg.min_side_points or nr < cfg.min_side_points:
            continue
        r = _hinge_rss((win - k) / fps, [[points[j][0] for j in win], [points[j][1] for j in win]])
        if r is None:
            continue
        if best_rss is None or r[1] < best_rss:
            best, best_rss = k, r[1]
    return best


def detect_events(points, fps, cam, cfg=EventConfig):
    """Find hits and bounces as kinks in the image path, strongest first.
    Each new event limits the windows of its neighbours, so two events close together
    (a bounce and the return just after it) are both found. Returns list of dicts."""
    n = len(points)
    W = max(4, int(round(cfg.window_s * fps)))
    idx = [i for i in range(n) if points[i] is not None]
    if len(idx) < 2 * cfg.min_side_points:
        return []
    idx_arr = np.array(idx)
    cands = set(idx)
    for a, b in zip(idx[:-1], idx[1:]):
        if 1 < b - a <= cfg.max_side_gap_s * fps:
            cands.update(range(a + 1, b))
    cands = sorted(cands)
    found = []
    sup = max(2, int(round(cfg.suppress_s * fps)))

    def bounds(i):
        lo = max([e for e in found if e < i], default=-1)
        hi = min([e for e in found if e > i], default=10 ** 9)
        return lo, hi

    stats = {i: _event_stats(points, idx_arr, i, fps, W, -1, 10 ** 9, cfg) for i in cands}
    # noise estimate from the hinge residuals (robust median)
    rs = [s["rh"] / s["dof"] for s in stats.values() if s is not None]
    if not rs:
        return []
    sig2 = max(float(np.median(rs)), 0.25)

    def score(s):
        if s is None:
            return -1.0
        turn = np.linalg.norm(s["vr"] - s["vl"]) / (0.5 * (np.linalg.norm(s["vl"]) + np.linalg.norm(s["vr"])) + 1e-6)
        if turn < cfg.min_turn:
            return -1.0
        return s["gain"] / sig2

    scores = {i: score(s) for i, s in stats.items()}
    while True:
        best = max((i for i in cands if all(abs(i - e) > sup for e in found)), key=lambda i: scores[i], default=None)
        if best is None or scores[best] < cfg.chi2_threshold:
            break
        picked = best
        best = _localise(points, idx_arr, picked, fps, W, bounds(picked), cfg)
        if any(abs(best - e) <= 1 for e in found):
            scores[best] = -1.0; scores[picked] = -1.0
            continue
        found.append(best)
        stats[best] = _event_stats(points, idx_arr, best, fps, W, *bounds(best), cfg)
        if stats[best] is None:
            found.remove(best); scores[best] = -1.0; scores[picked] = -1.0; continue
        # recompute the neighbours whose windows now end at this event
        for i in cands:
            if abs(i - best) <= W + sup and i != best:
                lo, hi = bounds(i)
                stats[i] = _event_stats(points, idx_arr, i, fps, W, lo, hi, cfg)
                scores[i] = score(stats[i])
    out = []
    for i in sorted(found):
        s = stats[i]
        kind = classify_event(s["uv"], s["vl"], s["vr"], cam)
        bc = bounce_consistency(s["uv"], s["vl"], s["vr"], cam)
        out.append({"frame": i, "kind": kind, "uv": tuple(s["uv"]), "score": scores[i],
                    "vl": s["vl"], "vr": s["vr"], "bres": bc[0] if bc else 9.0})
    # two bounces on the same side close together: the worse-fitting one was a low hit
    for a, b in zip(out[:-1], out[1:]):
        if a["kind"] == "bounce" and b["kind"] == "bounce" and (b["frame"] - a["frame"]) < cfg.double_bounce_s * fps:
            if _court_side(cam, a["uv"]) == _court_side(cam, b["uv"]):
                (a if a["bres"] > b["bres"] else b)["kind"] = "hit"
    # a ball that bounces on one side and then on the other was hit in between:
    # if that hit was hidden (racquet, body, far court), put it at the strongest kink between them
    k = 0
    while k + 1 < len(out):
        a, b = out[k], out[k + 1]
        if a["kind"] == "bounce" and b["kind"] == "bounce":
            sa = _court_side(cam, a["uv"]); sb = _court_side(cam, b["uv"])
            if sa is not None and sb is not None and sa != sb:
                lo, hi = a["frame"] + sup, b["frame"] - sup
                best = None
                for i in cands:
                    if lo < i < hi:
                        st = _event_stats(points, idx_arr, i, fps, W, a["frame"], b["frame"], cfg)
                        sc = score(st)
                        if st is not None and sc > cfg.chi2_threshold * cfg.hidden_hit_factor and (best is None or sc > best[0]):
                            best = (sc, i, st)
                if best is not None:
                    sc, i, st = best
                    out.insert(k + 1, {"frame": i, "kind": "hit", "uv": tuple(st["uv"]), "score": sc,
                                       "vl": st["vl"], "vr": st["vr"], "bres": 9.0})
        k += 1
    return out


def _court_side(cam, uv):
    G0 = cam.ray_plane_z(uv, 0.0)
    if G0 is None:
        return None
    return 1 if G0[1] >= 0 else -1


def world_image_jacobian(cam, X):
    """d(u,v)/d(x,y,z) at world point X."""
    J = np.zeros((2, 3))
    base, _ = cam.project(X)
    for k in range(3):
        d = np.zeros(3); d[k] = 1e-3
        q, _ = cam.project(X + d)
        J[:, k] = (q - base) / 1e-3
    return J


BOUNCE_EH = 0.75     # horizontal speed kept through a bounce (typical)
BOUNCE_EZ = 0.72     # vertical speed kept through a bounce (typical)
BOUNCE_MAX_RESIDUAL = 0.25
BOUNCE_MAX_RESIDUAL_FALLING = 0.35


def bounce_consistency(uv, vl, vr, cam):
    """How well the image velocities before/after fit a bounce at the ground point under uv.
    Solves for one world velocity v (before) with v_after = (eh vx, eh vy, -ez vz).
    Returns (relative residual, vz before, ground point) or None."""
    G0 = cam.ray_plane_z(uv, 0.0)
    if G0 is None:
        return None
    J = world_image_jacobian(cam, np.array([G0[0], G0[1], 0.0]))
    D = np.diag([BOUNCE_EH, BOUNCE_EH, -BOUNCE_EZ])
    rows = [list(J[0]), list(J[1]), list(J[0] @ D), list(J[1] @ D)]
    rhs = [vl[0], vl[1], vr[0], vr[1]]
    v = least_squares(rows, rhs, ridge=1e-9)
    if v is None:
        return None
    pred = np.array(rows) @ np.array(v)
    res = np.linalg.norm(pred - np.array(rhs)) / (np.linalg.norm(vl) + np.linalg.norm(vr) + 1e-6)
    return res, v[2], G0


def classify_event(uv, vl, vr, cam):
    """Hit or bounce. A bounce happens on the ground inside (or just outside) the court, the ball
    was falling, and the velocity after is the velocity before with its vertical part reversed
    and both parts reduced. Anything else is a hit."""
    bc = bounce_consistency(uv, vl, vr, cam)
    if bc is None:
        return "hit"
    res, vz, G0 = bc
    in_court = abs(G0[0]) <= HALF_W_DOUBLES + 1.5 and abs(G0[1]) <= HALF_LEN + 2.0
    if in_court and (res <= BOUNCE_MAX_RESIDUAL or (res <= BOUNCE_MAX_RESIDUAL_FALLING and vz < 0)):
        return "bounce"
    return "hit"


# ---------------------------------------------------------------- shot fitting
def fit_shot(cam, obs, t_bounce, uv_bounce, hit_height_prior=1.0, sigma_px=2.0, iters=25, start_prior=None, start_sigma=0.3):
    """obs: list of (t, u, v) with t relative to the hit (t >= 0).
    Fits start position, start velocity and lift coefficient of a drag + Magnus flight
    that is on the ground at t_bounce. Returns dict or None."""
    if len(obs) < 5:
        return None
    B = cam.ray_plane_z(uv_bounce, 0.0) if uv_bounce is not None else None
    # initial guess: start on the ray of the first observation at prior height
    P0 = cam.ray_plane_z(obs[0][1:], hit_height_prior)
    if start_prior is not None:
        P0 = np.asarray(start_prior, float)
    if P0 is None:
        P0 = cam.ray_plane_z(obs[0][1:], 0.0)
        if P0 is None:
            return None
    t0 = obs[0][0]
    tb = t_bounce if t_bounce is not None else obs[-1][0]
    if B is None:
        B = cam.ray_plane_z(obs[-1][1:], 0.3)
        if B is None:
            return None
    dur = max(tb - t0, 1e-3)
    vh = (B[:2] - P0[:2]) / dur * 1.12        # drag makes the start faster than the average
    vz = (B[2] * 0 - P0[2] + 0.5 * G * dur * dur) / dur if t_bounce is not None else 0.0
    # back the start up to t = 0 (the hit)
    p_start = np.array([P0[0] - vh[0] * t0, P0[1] - vh[1] * t0, P0[2] - vz * t0])
    params = np.array([p_start[0], p_start[1], p_start[2], vh[0], vh[1], vz, 0.0])
    times = [o[0] for o in obs]
    all_times = sorted(set(times + ([tb] if t_bounce is not None else [])))

    def resid(p):
        ps, _ = integrate(p[0:3], p[3:6], p[6], all_times)
        pos = dict(zip(all_times, ps))
        r = []
        for (t, u, v) in obs:
            q, depth = cam.project(pos[t])
            if depth <= 0.1:
                r.extend([1e3, 1e3]); continue
            r.extend([(q[0] - u) / sigma_px, (q[1] - v) / sigma_px])
        if t_bounce is not None:
            Pb = pos[tb]
            r.append(Pb[2] / 0.03)
        if start_prior is not None:
            for k in range(3):
                r.append((p[k] - start_prior[k]) / start_sigma)
        else:
            r.append((p[2] - hit_height_prior) / 1.2)  # weak prior on contact height
        r.append(p[6] / 0.6)                            # weak prior: spin is not extreme
        return np.array(r)

    steps = [1e-3, 1e-3, 1e-3, 1e-3, 1e-3, 1e-3, 1e-4]
    p = levenberg_marquardt(resid, params, list(range(7)), steps, iters=iters)
    r = resid(p)
    n_obs = len(obs)
    rms_px = math.sqrt(float(np.mean((r[:2 * n_obs] * sigma_px) ** 2)))
    return {"p0": p[0:3], "v0": p[3:6], "cl": p[6], "rms_px": rms_px, "t_bounce": tb, "has_bounce": t_bounce is not None}


def fit_rebound(cam, obs, bounce_xy, sigma_px=2.0, iters=20):
    """After the bounce: start is fixed on the ground at the bounce point, fit velocity and spin.
    obs times are relative to the bounce. Returns dict or None."""
    if len(obs) < 4:
        return None
    B = np.array([bounce_xy[0], bounce_xy[1], 0.0])
    P1 = cam.ray_plane_z(obs[-1][1:], 0.8)
    if P1 is None:
        return None
    T = max(obs[-1][0], 1e-3)
    v_guess = np.array([(P1[0] - B[0]) / T, (P1[1] - B[1]) / T, (0.8 + 0.5 * G * T * T) / T])
    times = [o[0] for o in obs]

    def resid(p):
        ps, _ = integrate(B, p[0:3], p[3], times)
        r = []
        for (t, u, v), P in zip(obs, ps):
            q, depth = cam.project(P)
            if depth <= 0.1:
                r.extend([1e3, 1e3]); continue
            r.extend([(q[0] - u) / sigma_px, (q[1] - v) / sigma_px])
        r.append(p[3] / 0.5)
        return np.array(r)

    p = levenberg_marquardt(resid, np.array([*v_guess, 0.0]), [0, 1, 2, 3], [1e-3, 1e-3, 1e-3, 1e-4], iters=iters)
    v = p[0:3]
    return {"v": v, "cl": p[3], "angle_deg": math.degrees(math.atan2(v[2], math.hypot(v[0], v[1]))),
            "speed": float(np.linalg.norm(v)), "B": B}


def shot_features(fit):
    p0, v0, cl = fit["p0"], fit["v0"], fit["cl"]
    tb = fit["t_bounce"]
    n = max(10, int(tb * 240))
    ts = [tb * k / n for k in range(n + 1)]
    ps, _ = integrate(p0, v0, cl, ts)
    apex = max(p[2] for p in ps)
    clearance = None
    for a, b in zip(ps[:-1], ps[1:]):
        if a[1] == b[1]:
            continue
        if (a[1] <= 0 < b[1]) or (a[1] >= 0 > b[1]):
            s = a[1] / (a[1] - b[1])
            x = a[0] + s * (b[0] - a[0]); z = a[2] + s * (b[2] - a[2])
            clearance = z - net_height(x)
            break
    path = sum(np.linalg.norm(b - a) for a, b in zip(ps[:-1], ps[1:]))
    speed = np.linalg.norm(v0)
    vh = math.hypot(v0[0], v0[1])
    return {
        "speed_mph": speed * MPS_TO_MPH,
        "avg_mph": path / max(tb, 1e-3) * MPS_TO_MPH,
        "apex_m": apex,
        "net_clearance_m": clearance,
        "launch_deg": math.degrees(math.atan2(v0[2], vh)),
        "cl": cl,
        "contact_height_m": p0[2],
        "bounce_xy": (ps[-1][0], ps[-1][1]),
        "start_xy": (p0[0], p0[1]),
    }


class ShotRules:
    lob_apex_m = 4.5
    lob_apex_with_angle_m = 3.5
    lob_launch_deg = 15.0
    topspin_cl = 0.10
    slice_cl = -0.05
    topspin_clearance_m = 1.2      # a high, fast arc over the net hints at topspin
    topspin_clearance_cl = 0.04


def classify_shot(feat, rules=ShotRules):
    apex = feat["apex_m"]; launch = feat["launch_deg"]; cl = feat["cl"]
    clr = feat["net_clearance_m"]
    if apex >= rules.lob_apex_m or (launch >= rules.lob_launch_deg and apex >= rules.lob_apex_with_angle_m):
        return "lob"
    if cl >= rules.topspin_cl:
        return "topspin"
    if clr is not None and clr >= rules.topspin_clearance_m and cl >= rules.topspin_clearance_cl:
        return "topspin"
    if cl <= rules.slice_cl:
        return "slice"
    return "flat"


# ---------------------------------------------------------------- whole pipeline
def analyse(detections, fps, cam, width=1920):
    cfg = TrackerConfig(fps, width)
    pts = track(detections, cfg)
    pts = remove_outliers(pts, fps, cfg.outlier_px)
    events = detect_events(pts, fps, cam)
    shots = build_shots(pts, events, fps, cam)
    return pts, events, shots


def without_tosses(hits, events, fps, cam):
    """Drop the ball toss before a serve, which looks like a hit. Mirrors withoutTosses in MatchAnalyzer.swift."""
    def is_toss(k, nxt):
        a, b = events[k], events[nxt]
        if b["frame"] - a["frame"] >= 1.2 * fps or any(e["kind"] == "bounce" for e in events[k:nxt]):
            return False
        G = cam.ray_plane_z(b["uv"], 2.6)
        if G is None or abs(G[1]) <= HALF_LEN - 1.5:
            return False
        _, depth = cam.project(np.array([G[0], G[1], 2.6]))
        d = math.hypot(a["uv"][0] - b["uv"][0], a["uv"][1] - b["uv"][1])
        return d < 3 * cam.f / max(depth, 1)
    kept = []
    for a, k in enumerate(hits):
        after_pause = not kept or events[k]["frame"] - events[kept[-1]]["frame"] > 3 * fps
        if after_pause and a + 1 < len(hits) and is_toss(k, hits[a + 1]):
            continue
        kept.append(k)
    return kept


def build_shots(pts, events, fps, cam):
    """Turn events into shots. Shots are fitted in order: the flight after each bounce is
    fitted too, and where it reaches the next hit gives that shot a start point."""
    shots = []
    hits = without_tosses([k for k, e in enumerate(events) if e["kind"] == "hit"], events, fps, cam)
    start_prior = None
    for a, k in enumerate(hits):
        e = events[k]
        end_frame = events[hits[a + 1]]["frame"] if a + 1 < len(hits) else len(pts)
        bounce = next((ev for ev in events[k + 1:] if ev["kind"] == "bounce" and ev["frame"] < end_frame), None)
        last = bounce["frame"] if bounce else end_frame - 1
        frames = [i for i in range(e["frame"] + 1, last + 1) if pts[i] is not None]
        if bounce is None:
            frames = [i for i in frames if i < end_frame - 2]
        prior, start_prior = start_prior, None
        if len(frames) < 5:
            continue
        t0 = e["frame"] / fps
        obs = [((i / fps) - t0, pts[i][0], pts[i][1]) for i in frames]
        tb = (bounce["frame"] / fps - t0) if bounce else None
        ub = bounce["uv"] if bounce else None
        prior_h = 1.0
        G0 = cam.ray_plane_z(e["uv"], 2.6)
        is_serve = prior is None and G0 is not None and abs(G0[1]) > HALF_LEN - 1.5 and \
            (a == 0 or e["frame"] - events[hits[a - 1]]["frame"] > 3 * fps)
        if is_serve:
            prior_h = 2.6
        fit = fit_shot(cam, obs, tb, ub, hit_height_prior=prior_h, start_prior=prior)
        if fit is None:
            continue
        feat = shot_features(fit)
        rebound = None
        if bounce is not None:
            rframes = [i for i in range(bounce["frame"] + 1, end_frame - 1) if pts[i] is not None]
            tbb = bounce["frame"] / fps
            robs = [((i / fps) - tbb, pts[i][0], pts[i][1]) for i in rframes]
            rebound = fit_rebound(cam, robs, feat["bounce_xy"])
            if rebound is not None and a + 1 < len(hits):
                t_next = events[hits[a + 1]]["frame"] / fps - tbb
                if 0 < t_next < 2.5:
                    ps, _ = integrate(rebound["B"], rebound["v"], rebound["cl"], [t_next])
                    start_prior = ps[0]
        feat["rebound_deg"] = rebound["angle_deg"] if rebound else None
        shots.append({"hit_frame": e["frame"], "bounce_frame": bounce["frame"] if bounce else None,
                      "fit": fit, "features": feat, "type": classify_shot(feat), "serve": is_serve})
    return shots
