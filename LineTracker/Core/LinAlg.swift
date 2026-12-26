import Foundation

// Small, dependency-free linear algebra used by calibration, tracking and shot fitting.
// Mirrors Tools/reference/sv_ref.py (solve_linear, least_squares, Camera maths).

struct Vec2: Codable, Equatable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    var length: Double { (x * x + y * y).squareRoot() }
    func distance(to o: Vec2) -> Double { (self - o).length }
}

struct Vec3: Codable, Equatable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    static let zero = Vec3(0, 0, 0)

    static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    static func * (s: Double, a: Vec3) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }

    func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    func cross(_ o: Vec3) -> Vec3 { Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
    var length: Double { dot(self).squareRoot() }
    var normalized: Vec3 { let l = length; return l > 1e-15 ? self / l : self }
    subscript(i: Int) -> Double {
        get { i == 0 ? x : (i == 1 ? y : z) }
        set { if i == 0 { x = newValue } else if i == 1 { y = newValue } else { z = newValue } }
    }
}

/// Row-major 3x3 matrix.
struct Mat3: Codable, Equatable {
    var m: [Double]   // 9 values, row-major

    init(_ m: [Double]) { precondition(m.count == 9); self.m = m }
    init(rows r0: Vec3, _ r1: Vec3, _ r2: Vec3) { m = [r0.x, r0.y, r0.z, r1.x, r1.y, r1.z, r2.x, r2.y, r2.z] }
    init(columns c0: Vec3, _ c1: Vec3, _ c2: Vec3) { m = [c0.x, c1.x, c2.x, c0.y, c1.y, c2.y, c0.z, c1.z, c2.z] }
    static let identity = Mat3([1, 0, 0, 0, 1, 0, 0, 0, 1])

    subscript(r: Int, c: Int) -> Double {
        get { m[r * 3 + c] }
        set { m[r * 3 + c] = newValue }
    }

    func column(_ c: Int) -> Vec3 { Vec3(self[0, c], self[1, c], self[2, c]) }
    func row(_ r: Int) -> Vec3 { Vec3(self[r, 0], self[r, 1], self[r, 2]) }

    static func * (a: Mat3, v: Vec3) -> Vec3 { Vec3(a.row(0).dot(v), a.row(1).dot(v), a.row(2).dot(v)) }

    static func * (a: Mat3, b: Mat3) -> Mat3 {
        var out = [Double](repeating: 0, count: 9)
        for r in 0..<3 { for c in 0..<3 {
            var s = 0.0
            for k in 0..<3 { s += a[r, k] * b[k, c] }
            out[r * 3 + c] = s
        } }
        return Mat3(out)
    }

    static func * (a: Mat3, s: Double) -> Mat3 { Mat3(a.m.map { $0 * s }) }
    static func + (a: Mat3, b: Mat3) -> Mat3 { Mat3(zip(a.m, b.m).map { $0 + $1 }) }

    var transposed: Mat3 { Mat3(columns: row(0), row(1), row(2)) }
    var trace: Double { self[0, 0] + self[1, 1] + self[2, 2] }

    var determinant: Double {
        self[0, 0] * (self[1, 1] * self[2, 2] - self[1, 2] * self[2, 1])
            - self[0, 1] * (self[1, 0] * self[2, 2] - self[1, 2] * self[2, 0])
            + self[0, 2] * (self[1, 0] * self[2, 1] - self[1, 1] * self[2, 0])
    }

    var inverse: Mat3? {
        let d = determinant
        if abs(d) < 1e-300 { return nil }
        let a = self
        let inv: [Double] = [
            (a[1, 1] * a[2, 2] - a[1, 2] * a[2, 1]) / d,
            (a[0, 2] * a[2, 1] - a[0, 1] * a[2, 2]) / d,
            (a[0, 1] * a[1, 2] - a[0, 2] * a[1, 1]) / d,
            (a[1, 2] * a[2, 0] - a[1, 0] * a[2, 2]) / d,
            (a[0, 0] * a[2, 2] - a[0, 2] * a[2, 0]) / d,
            (a[0, 2] * a[1, 0] - a[0, 0] * a[1, 2]) / d,
            (a[1, 0] * a[2, 1] - a[1, 1] * a[2, 0]) / d,
            (a[0, 1] * a[2, 0] - a[0, 0] * a[2, 1]) / d,
            (a[0, 0] * a[1, 1] - a[0, 1] * a[1, 0]) / d,
        ]
        return Mat3(inv)
    }
}

enum LinAlg {
    /// Gaussian elimination with partial pivoting. A is n x n (row-major arrays). Nil if singular.
    static func solve(_ Ain: [[Double]], _ bin: [Double]) -> [Double]? {
        var A = Ain
        var b = bin
        let n = b.count
        guard A.count == n else { return nil }
        for c in 0..<n {
            var p = c
            var best = abs(A[c][c])
            for r in (c + 1)..<max(n, c + 1) where r < n {
                if abs(A[r][c]) > best { best = abs(A[r][c]); p = r }
            }
            if best < 1e-14 { return nil }
            if p != c { A.swapAt(c, p); b.swapAt(c, p) }
            let piv = A[c][c]
            if c + 1 < n {
                for r in (c + 1)..<n {
                    let f = A[r][c] / piv
                    if f == 0 { continue }
                    for k in c..<n { A[r][k] -= f * A[c][k] }
                    b[r] -= f * b[c]
                }
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            if r + 1 < n { for k in (r + 1)..<n { s -= A[r][k] * x[k] } }
            x[r] = s / A[r][r]
        }
        return x
    }

    /// Least squares min |A x - b|^2 via normal equations, with optional ridge.
    static func leastSquares(_ rows: [[Double]], _ rhs: [Double], ridge: Double = 0) -> [Double]? {
        guard let n = rows.first?.count, n > 0 else { return nil }
        var AtA = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        var Atb = [Double](repeating: 0, count: n)
        for (row, y) in zip(rows, rhs) {
            for i in 0..<n {
                let ri = row[i]
                if ri == 0 { continue }
                Atb[i] += ri * y
                for j in i..<n { AtA[i][j] += ri * row[j] }
            }
        }
        for i in 0..<n {
            AtA[i][i] += ridge
            for j in 0..<i { AtA[i][j] = AtA[j][i] }
        }
        return solve(AtA, Atb)
    }

    /// Rodrigues: rotation vector -> matrix.
    static func rotation(from w: Vec3) -> Mat3 {
        let th = w.length
        if th < 1e-12 { return .identity }
        let k = w / th
        let K = Mat3([0, -k.z, k.y, k.z, 0, -k.x, -k.y, k.x, 0])
        return Mat3.identity + K * sin(th) + (K * K) * (1 - cos(th))
    }

    /// Matrix -> rotation vector.
    static func rotationVector(from R: Mat3) -> Vec3 {
        let c = max(-1.0, min(1.0, (R.trace - 1) / 2))
        let th = acos(c)
        if th < 1e-9 { return .zero }
        let s = sin(th)
        if abs(s) < 1e-6 {
            // close to 180 degrees: take the axis from the largest diagonal entry
            var i = 0
            if R[1, 1] > R[i, i] { i = 1 }
            if R[2, 2] > R[i, i] { i = 2 }
            let a = max((R[i, i] + 1) / 2, 0).squareRoot()
            var axis = Vec3.zero
            axis[i] = a
            for j in 0..<3 where j != i { axis[j] = R[i, j] / (2 * a) }
            return axis.normalized * th
        }
        let v = Vec3(R[2, 1] - R[1, 2], R[0, 2] - R[2, 0], R[1, 0] - R[0, 1])
        return v / (2 * s) * th
    }

    /// Fit y = c0 + c1 t + c2 t^2 (or a line when there are fewer than 4 points).
    static func polyFit(_ ts: [Double], _ ys: [Double], degree: Int) -> [Double]? {
        let rows = ts.map { t -> [Double] in (0...degree).map { pow(t, Double($0)) } }
        return leastSquares(rows, ys, ridge: 1e-12)
    }

    static func polyEval(_ c: [Double], _ t: Double) -> Double {
        var s = 0.0
        var p = 1.0
        for k in c { s += k * p; p *= t }
        return s
    }

    static func median(_ xs: [Double]) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        let n = s.count
        return n % 2 == 1 ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2])
    }
}

/// Levenberg–Marquardt with forward-difference Jacobian. Mirrors levenberg_marquardt in the reference.
enum LevenbergMarquardt {
    static func minimize(_ p0: [Double], free: [Int], steps: [Double], iterations: Int = 30,
                         residuals: ([Double]) -> [Double]) -> [Double] {
        var p = p0
        var r = residuals(p)
        var cost = r.reduce(0) { $0 + $1 * $1 }
        var lambda = 1e-3
        let nf = free.count
        for _ in 0..<iterations {
            // Jacobian columns for the free parameters
            var J = [[Double]](repeating: [Double](repeating: 0, count: nf), count: r.count)
            for (j, idx) in free.enumerated() {
                var dp = p
                dp[idx] += steps[idx]
                let rj = residuals(dp)
                for i in 0..<r.count { J[i][j] = (rj[i] - r[i]) / steps[idx] }
            }
            var JtJ = [[Double]](repeating: [Double](repeating: 0, count: nf), count: nf)
            var Jtr = [Double](repeating: 0, count: nf)
            for i in 0..<r.count {
                let row = J[i]
                for a in 0..<nf {
                    if row[a] == 0 { continue }
                    Jtr[a] += row[a] * r[i]
                    for b in a..<nf { JtJ[a][b] += row[a] * row[b] }
                }
            }
            for a in 0..<nf { for b in 0..<a { JtJ[a][b] = JtJ[b][a] } }

            var improved = false
            var lastStep: [Double] = []
            for _ in 0..<8 {
                var A = JtJ
                for a in 0..<nf { A[a][a] += lambda * (JtJ[a][a] + 1e-9) }
                guard let d = LinAlg.solve(A, Jtr.map { -$0 }) else { lambda *= 10; continue }
                var pn = p
                for (j, idx) in free.enumerated() { pn[idx] += d[j] }
                let rn = residuals(pn)
                let cn = rn.reduce(0) { $0 + $1 * $1 }
                if cn < cost {
                    p = pn; r = rn; cost = cn
                    lambda = max(lambda / 3, 1e-9)
                    improved = true
                    lastStep = d
                    break
                }
                lambda *= 10
            }
            if !improved { break }
            if (lastStep.map { abs($0) }.max() ?? 0) < 1e-7 { break }
        }
        return p
    }
}
