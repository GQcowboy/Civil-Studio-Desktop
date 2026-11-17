import Foundation

/// Cuts a list of pieces out of boards bought in stock lengths with as little left over as it can: a
/// one-dimensional cutting stock problem with several stock lengths. Each board starts with the longest
/// piece still wanted, in whichever stock length the pieces that go with it fill best.
public enum CutOptimizer {
    /// One board bought and the pieces cut from it.
    public struct Board: Identifiable, Sendable {
        public var id: Int
        public var stock: Double
        public var cuts: [Double]
        public var kerf: Double
        /// Length taken by the pieces and the saw cuts between them.
        public var used: Double { cuts.reduce(0, +) + kerf * Double(max(cuts.count - 1, 0)) }
        public var leftover: Double { max(stock - used, 0) }
    }

    public struct Plan: Sendable {
        public var boards: [Board] = []
        /// Pieces longer than the longest stock length (never produced by the formwork takeoff, which
        /// splits runs first).
        public var unplaced: [Double] = []
        public var needed: Double { boards.reduce(0) { $0 + $1.cuts.reduce(0, +) } }
        public var purchased: Double { boards.reduce(0) { $0 + $1.stock } }
        public var waste: Double { purchased - needed }
        public var wastePercent: Double { purchased > 0 ? waste / purchased * 100 : 0 }
        /// How many boards of each stock length, longest first.
        public var byStock: [(length: Double, count: Int)] {
            var counts: [Double: Int] = [:]
            for b in boards { counts[b.stock, default: 0] += 1 }
            return counts.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
        }
    }

    public static func plan(pieces: [Double], stock: [Double], kerf: Double) -> Plan {
        var plan = Plan()
        let lengths = Array(Set(stock.filter { $0 > 0 })).sorted()
        guard let longest = lengths.last else { plan.unplaced = pieces; return plan }
        let eps = 1e-9
        var left = pieces.filter { $0 > eps }.sorted(by: >)
        plan.unplaced = left.filter { $0 > longest + eps }
        left.removeAll { $0 > longest + eps }
        // A piece that is a whole stock length is its own board.
        for p in left { if let s = lengths.first(where: { abs($0 - p) <= eps }) { plan.boards.append(Board(id: plan.boards.count + 1, stock: s, cuts: [p], kerf: kerf)) } }
        left.removeAll { p in lengths.contains { abs($0 - p) <= eps } }
        while let first = left.first {
            // Few enough left to try every way of sharing them among boards.
            if left.count <= exactLimit {
                for cuts in exact(left, stock: lengths, kerf: kerf) {
                    let total = cuts.reduce(0, +) + kerf * Double(max(cuts.count - 1, 0))
                    plan.boards.append(Board(id: plan.boards.count + 1, stock: lengths.first { $0 >= total - eps } ?? longest, cuts: cuts.sorted(by: >), kerf: kerf))
                }
                left = []
                break
            }
            left.removeFirst()
            var best: (stock: Double, picks: [Int], used: Double)?
            for s in lengths where s >= first - eps {
                // The pieces that could still go on this board, longest first; search the first few.
                let room = s - first
                var candidates: [Int] = []
                for (i, p) in left.enumerated() where p + kerf <= room + eps { candidates.append(i); if candidates.count >= 18 { break } }
                var bestPicks: [Int] = [], bestFill = 0.0
                var picks: [Int] = []
                func search(_ from: Int, _ fill: Double) {
                    if fill > bestFill + eps { bestFill = fill; bestPicks = picks }
                    guard from < candidates.count, room - fill > eps else { return }
                    for k in from..<candidates.count {
                        let p = left[candidates[k]] + kerf
                        guard fill + p <= room + eps else { continue }
                        // The same length again at the same depth leads to the same boards.
                        if k > from, abs(left[candidates[k]] - left[candidates[k - 1]]) <= eps { continue }
                        picks.append(candidates[k])
                        search(k + 1, fill + p)
                        picks.removeLast()
                    }
                }
                search(0, 0)
                let used = first + bestFill
                // Least left over as a share of the board; of equals, the shorter board.
                if best == nil || (s - used) / s < (best!.stock - best!.used) / best!.stock - 1e-9 { best = (s, bestPicks, used) }
            }
            guard let b = best else { plan.unplaced.append(first); continue }
            var cuts = [first]
            for i in b.picks.sorted(by: >) { cuts.append(left[i]); left.remove(at: i) }
            plan.boards.append(Board(id: plan.boards.count + 1, stock: b.stock, cuts: cuts.sorted(by: >), kerf: kerf))
        }
        return plan
    }

    /// How many pieces are shared out exactly; more than this and the longest are placed greedily first.
    static let exactLimit = 13

    /// The cheapest way to cut a handful of pieces: every split of them into boards is tried (a subset
    /// goes on the shortest stock length that holds it), and the split that buys the least length wins,
    /// with fewer boards breaking ties.
    static func exact(_ pieces: [Double], stock lengths: [Double], kerf: Double) -> [[Double]] {
        let m = pieces.count
        guard m > 0 else { return [] }
        let size = 1 << m, eps = 1e-9
        var sum = [Double](repeating: 0, count: size)
        for mask in 1..<size {
            let low = mask & -mask
            sum[mask] = sum[mask ^ low] + pieces[low.trailingZeroBitCount]
        }
        // The stock length a subset takes, or infinity when no board holds it.
        var fit = [Double](repeating: .infinity, count: size)
        for mask in 1..<size {
            let need = sum[mask] + kerf * Double(mask.nonzeroBitCount - 1)
            if let s = lengths.first(where: { $0 >= need - eps }) { fit[mask] = s }
        }
        var cost = [Double](repeating: .infinity, count: size), boards = [Int](repeating: 0, count: size), choice = [Int](repeating: 0, count: size)
        cost[0] = 0
        for mask in 1..<size {
            let low = mask & -mask, rest = mask ^ low
            var sub = rest
            while true {
                let group = sub | low
                if fit[group].isFinite, cost[mask ^ group].isFinite {
                    let c = fit[group] + cost[mask ^ group], b = boards[mask ^ group] + 1
                    if c < cost[mask] - eps || (abs(c - cost[mask]) <= eps && b < boards[mask]) { cost[mask] = c; boards[mask] = b; choice[mask] = group }
                }
                if sub == 0 { break }
                sub = (sub - 1) & rest
            }
        }
        var out: [[Double]] = []
        var mask = size - 1
        while mask != 0, choice[mask] != 0 {
            let group = choice[mask]
            out.append((0..<m).filter { group & (1 << $0) != 0 }.map { pieces[$0] })
            mask ^= group
        }
        return out
    }

    /// What it takes with no thought: every piece from the shortest stock board that holds it.
    public static func naivePurchase(pieces: [Double], stock: [Double]) -> Double {
        let lengths = stock.sorted()
        return pieces.reduce(0) { total, p in total + (lengths.first { $0 >= p - 1e-9 } ?? p) }
    }

    /// The boards a straight run of form is made of, end to end: full stock lengths with the last one cut
    /// to fit, in the combination of lengths that overshoots the run least. A last piece shorter than
    /// `minimumPiece` is evened out with the board before it. A run within `slack` of a set of whole boards
    /// takes those boards as they are (nobody buys a 14 to make a form an eighth of an inch longer than a 12).
    public static func pieces(forRun length: Double, stock: [Double], minimumPiece: Double, slack: Double = 0) -> [Double] {
        let lengths = Array(Set(stock.filter { $0 > 0 })).sorted(by: >)
        guard let longest = lengths.first, length > 1e-9 else { return [] }
        let eps = 1e-9
        var out: [Double] = []
        // Whole longest boards until what is left is under two of them.
        var tail = length
        while tail >= 2 * longest + slack - eps { out.append(longest); tail -= longest }
        // The tail from one to three boards: least overshoot, then fewest boards.
        var best: (boards: [Double], over: Double)?
        func consider(_ boards: [Double]) {
            let over = max(boards.reduce(0, +) - tail, 0)
            guard boards.reduce(0, +) >= tail - slack - eps else { return }
            if best == nil || over < best!.over - eps || (abs(over - best!.over) <= eps && boards.count < best!.boards.count) { best = (boards, over) }
        }
        for (i, a) in lengths.enumerated() {
            consider([a])
            for (j, b) in lengths.enumerated() where j >= i {
                consider([a, b])
                for (k, c) in lengths.enumerated() where k >= j { consider([a, b, c]) }
            }
        }
        guard var boards = best?.boards else { return out + [tail] }
        // The shortest of them is the one cut to fit.
        boards.sort(by: >)
        let last = min(tail - boards.dropLast().reduce(0, +), boards[boards.count - 1])
        boards[boards.count - 1] = last
        if last < minimumPiece - eps, boards.count >= 2 {
            let pair = (boards[boards.count - 2] + last) / 2
            boards[boards.count - 2] = pair; boards[boards.count - 1] = pair
        }
        return out + boards.filter { $0 > eps }
    }
}

/// The formwork a set of concrete edges takes: boards, stakes and fasteners, with a cut list.
public enum FormworkBuilder {
    /// The edge of one hardscape to form.
    public struct Edge: Sendable {
        public var owner: String
        /// The perimeter ring (open: the last point joins the first).
        public var ring: [Point3D]
        /// How thick the concrete is at the edge: the height the form holds.
        public var thickness: Double
        public init(owner: String, ring: [Point3D], thickness: Double) { self.owner = owner; self.ring = ring; self.thickness = thickness }
    }

    public enum RunKind: String, Sendable { case straight = "Straight", curved = "Curved" }

    /// A stretch of form between corners (or one curve).
    public struct Run: Identifiable, Sendable {
        public var id: Int
        public var owner: String
        public var kind: RunKind
        /// Length along the slope.
        public var length: Double
        public var thickness: Double
        /// The boards stacked on edge, bottom up (one, unless the slab is taller than any board); for a
        /// curve, the flexible form.
        public var boards: [String]
        /// The pieces each row of boards is made of, end to end.
        public var pieces: [Double]
        public var stakes: Int
        public var stakeLength: Double
        public var start: Point3D
        public var end: Point3D
    }

    /// The boards of one size to buy, and how to cut them.
    public struct Lumber: Identifiable, Sendable {
        public var id: String { board.name }
        public var board: FormBoard
        public var plan: CutOptimizer.Plan
        /// What buying each piece on its own would take, for comparison.
        public var naivePurchase: Double
    }

    public struct Takeoff: Sendable {
        public var template: FormworkTemplate
        public var runs: [Run] = []
        public var lumber: [Lumber] = []
        /// Stakes by length, longest first.
        public var stakes: [(length: Double, count: Int)] = []
        public var fasteners = 0
        /// Curved form: total length, and pieces of the flexible form's stock length.
        public var flexibleLength = 0.0
        public var flexiblePieces = 0
        /// Form length in all, along the slope.
        public var formLength = 0.0
        /// Form contact area: length times the concrete thickness.
        public var contactArea = 0.0
        /// Edge length shared by two of the hardscapes, formed once.
        public var sharedLength = 0.0
        public var warnings: [String] = []

        public var stakeCount: Int { stakes.reduce(0) { $0 + $1.count } }
        public var lumberPurchased: Double { lumber.reduce(0) { $0 + $1.plan.purchased } }
        public var lumberNeeded: Double { lumber.reduce(0) { $0 + $1.plan.needed } }
        public var lumberWaste: Double { lumberPurchased - lumberNeeded }
        public var wastePercent: Double { lumberPurchased > 0 ? lumberWaste / lumberPurchased * 100 : 0 }
        public var naivePurchase: Double { lumber.reduce(0) { $0 + $1.naivePurchase } }
    }

    /// The boards a form of a given height is made of: the shortest board that is tall enough (a board may
    /// stand up to `allowance` short of the slab, as a 2x4 forms a 4 inch walk), else the stack of two or
    /// three that overshoots least.
    public static func boards(forHeight h: Double, template t: FormworkTemplate, allowance: Double) -> [FormBoard] {
        if let name = t.fixedBoard, let b = t.boards.first(where: { $0.name == name }) {
            return Array(repeating: b, count: max(1, Int(((h - allowance) / max(b.height, 1e-9)).rounded(.up))))
        }
        let sorted = t.boards.sorted { $0.height < $1.height }
        guard !sorted.isEmpty else { return [] }
        if let one = sorted.first(where: { $0.height >= h - allowance }) { return [one] }
        var best: (boards: [FormBoard], total: Double)?
        func consider(_ stack: [FormBoard]) {
            let total = stack.reduce(0) { $0 + $1.height }
            guard total >= h - allowance else { return }
            if best == nil || stack.count < best!.boards.count || (stack.count == best!.boards.count && total < best!.total) { best = (stack, total) }
        }
        for (i, a) in sorted.enumerated() { for b in sorted[i...] { consider([a, b]) } }
        if best == nil { for (i, a) in sorted.enumerated() { for (j, b) in sorted.enumerated() where j >= i { for c in sorted[j...] { consider([a, b, c]) } } } }
        if let b = best { return b.boards.sorted { $0.height > $1.height } }
        let tallest = sorted[sorted.count - 1]
        return Array(repeating: tallest, count: max(1, Int((h / tallest.height).rounded(.up))))
    }

    public static func takeoff(edges: [Edge], template t: FormworkTemplate, metric: Bool) -> Takeoff {
        var out = Takeoff(template: t)
        let allowance = metric ? 0.019 : 0.75 / 12
        let straight = 1.0   // degrees: less of a bend than this is no bend

        // Edges shared by two hardscapes are formed once, on the first (the thicker of the two heights).
        struct Key: Hashable { var a: [Int]; var b: [Int] }
        func q(_ p: Point3D) -> [Int] { [Int((p.x * 1000).rounded()), Int((p.y * 1000).rounded())] }
        func key(_ a: Point3D, _ b: Point3D) -> Key { let x = q(a), y = q(b); return x.lexicographicallyPrecedes(y) ? Key(a: x, b: y) : Key(a: y, b: x) }
        var seen: [Key: (edge: Int, thickness: Double)] = [:]
        var formed: [[Bool]] = []
        var heights: [[Double]] = []
        for (ei, e) in edges.enumerated() {
            var f = [Bool](repeating: true, count: e.ring.count), h = [Double](repeating: e.thickness, count: e.ring.count)
            for i in e.ring.indices {
                let a = e.ring[i], b = e.ring[(i + 1) % e.ring.count]
                let k = key(a, b)
                if let first = seen[k], first.edge != ei {
                    f[i] = false
                    out.sharedLength += a.plan.distance(to: b.plan)
                    if e.thickness > first.thickness, let j = edges[first.edge].ring.indices.first(where: { key(edges[first.edge].ring[$0], edges[first.edge].ring[($0 + 1) % edges[first.edge].ring.count]) == k }) { heights[first.edge][j] = e.thickness }
                } else { seen[k] = (ei, e.thickness) }
                h[i] = e.thickness
            }
            formed.append(f); heights.append(h)
        }

        var piecesByBoard: [String: [Double]] = [:]
        var boardByName: [String: FormBoard] = [:]
        var stakeCounts: [Double: Int] = [:]
        let stakeLengths = t.stake.lengths.sorted()

        func length3D(_ a: Point3D, _ b: Point3D) -> Double { let d = a.plan.distance(to: b.plan); return (d * d + (b.z - a.z) * (b.z - a.z)).squareRoot() }
        func deflection(_ a: Point3D, _ b: Point3D, _ c: Point3D) -> Double {
            let u = b.plan - a.plan, v = c.plan - b.plan
            guard u.length > 1e-12, v.length > 1e-12 else { return 0 }
            let cosine = max(-1, min(1, u.normalized.dot(v.normalized)))
            return acos(cosine) * 180 / .pi
        }

        for (ei, e) in edges.enumerated() where e.ring.count >= 2 {
            let n = e.ring.count
            // Chains of formed segments: the whole ring, or what is left between shared edges.
            var chains: [(points: [Point3D], heights: [Double], closed: Bool)] = []
            if formed[ei].allSatisfy({ $0 }) {
                chains.append((e.ring, heights[ei], true))
            } else if let gap = formed[ei].firstIndex(of: false) {
                var pts: [Point3D] = [], hs: [Double] = []
                for step in 1...n {
                    let i = (gap + step) % n
                    if formed[ei][i] {
                        if pts.isEmpty { pts.append(e.ring[i]) }
                        pts.append(e.ring[(i + 1) % n]); hs.append(heights[ei][i])
                    } else if !pts.isEmpty { chains.append((pts, hs, false)); pts = []; hs = [] }
                }
                if !pts.isEmpty { chains.append((pts, hs, false)) }
            }
            for chain in chains {
                let pts = chain.points
                let count = chain.closed ? pts.count : pts.count - 1      // segments
                guard count >= 1 else { continue }
                func point(_ i: Int) -> Point3D { pts[chain.closed ? ((i % pts.count) + pts.count) % pts.count : i] }
                // The bend at the start of each segment (none at the ends of an open chain).
                var bend = [Double](repeating: 180, count: count + 1)
                for i in 0...count {
                    if !chain.closed, i == 0 || i == count { continue }
                    bend[i] = deflection(point(i - 1), point(i), point(i + 1))
                }
                func curved(_ i: Int) -> Bool {
                    let len = point(i).plan.distance(to: point(i + 1).plan)
                    guard len <= t.curveChord else { return false }
                    let a = bend[i], b = bend[(i + 1) > count ? count : i + 1]
                    return (a > straight && a <= t.cornerAngle) || (b > straight && b <= t.cornerAngle)
                }
                let isCurved = (0..<count).map(curved)
                // A run ends at a corner, where a curve meets a straight, and at a gentle bend between straights.
                func breaks(at i: Int) -> Bool {
                    if !chain.closed, i == 0 || i == count { return true }
                    let before = isCurved[((i - 1) % count + count) % count], after = isCurved[i % count]
                    if bend[i] > t.cornerAngle { return true }
                    if before != after { return true }
                    return !before && bend[i] > straight
                }
                var starts = (0..<count).filter { breaks(at: $0) }
                if starts.isEmpty { starts = [0] }
                for (si, s) in starts.enumerated() {
                    let endIndex = si + 1 < starts.count ? starts[si + 1] : (chain.closed ? starts[0] + count : count)
                    guard endIndex > s else { continue }
                    var length = 0.0, height = 0.0
                    for i in s..<endIndex { length += length3D(point(i), point(i + 1)); height = max(height, chain.heights[i % count]) }
                    guard length > 1e-9 else { continue }
                    let kind: RunKind = isCurved[s % count] ? .curved : .straight
                    var names: [String] = [], pieces: [Double] = [], stakes = 0, formHeight = height
                    if kind == .straight {
                        let stack = boards(forHeight: height, template: t, allowance: allowance)
                        if stack.isEmpty { out.warnings.append("The template has no boards."); continue }
                        names = stack.map(\.name)
                        formHeight = max(height, stack.reduce(0) { $0 + $1.height })
                        pieces = CutOptimizer.pieces(forRun: length, stock: t.stockLengths, minimumPiece: t.minimumPiece, slack: metric ? 0.012 : 0.04)
                        for b in stack { piecesByBoard[b.name, default: []] += pieces; boardByName[b.name] = b }
                        stakes = max(2, Int((length / max(t.stakeSpacing, 1e-6) - 1e-9).rounded(.up)) + 1)
                        if t.stakeAtJoints { stakes += max(pieces.count - 1, 0) }
                    } else {
                        names = [t.flexibleForm]
                        out.flexibleLength += length
                        stakes = max(2, Int((length / max(t.curveStakeSpacing, 1e-6) - 1e-9).rounded(.up)) + 1)
                    }
                    let want = formHeight + t.stakeEmbedment
                    let stakeLength = stakeLengths.first { $0 >= want - 1e-9 } ?? stakeLengths.last ?? want
                    if let longestStake = stakeLengths.last, want > longestStake + 1e-9, !out.warnings.contains(where: { $0.hasPrefix("The longest stake") }) {
                        out.warnings.append("The longest stake is shorter than the form height plus the embedment for some forms.")
                    }
                    stakeCounts[stakeLength, default: 0] += stakes
                    out.formLength += length
                    out.contactArea += length * height
                    out.runs.append(Run(id: out.runs.count + 1, owner: e.owner, kind: kind, length: length, thickness: height, boards: names, pieces: pieces, stakes: stakes, stakeLength: stakeLength, start: point(s), end: point(endIndex)))
                }
            }
        }
        for (name, pieces) in piecesByBoard.sorted(by: { (boardByName[$0.key]?.height ?? 0) < (boardByName[$1.key]?.height ?? 0) }) {
            guard let b = boardByName[name] else { continue }
            let plan = CutOptimizer.plan(pieces: pieces, stock: t.stockLengths, kerf: t.kerf)
            out.lumber.append(Lumber(board: b, plan: plan, naivePurchase: CutOptimizer.naivePurchase(pieces: pieces, stock: t.stockLengths)))
        }
        out.stakes = stakeCounts.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
        out.fasteners = out.stakeCount * max(t.fastenersPerStake, 0)
        if out.flexibleLength > 0, t.flexibleLength > 0 { out.flexiblePieces = Int((out.flexibleLength / t.flexibleLength - 1e-9).rounded(.up)) }
        return out
    }
}
