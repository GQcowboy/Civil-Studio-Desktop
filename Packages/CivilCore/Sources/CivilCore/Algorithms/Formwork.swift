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
    /// An edge to form: the rim of a hardscape or of an island in it, or one face of a curb.
    public struct Edge: Sendable {
        public var owner: String
        /// The edge's points in order; `closed` joins the last to the first.
        public var ring: [Point3D]
        public var closed: Bool
        /// How thick the concrete is at the edge: the height the form holds.
        public var thickness: Double
        /// Which pour it belongs to (hardscapes in the order chosen), for reusing forms from one pour on the next.
        public var pour: Int
        public init(owner: String, ring: [Point3D], thickness: Double, closed: Bool = true, pour: Int = 0) { self.owner = owner; self.ring = ring; self.thickness = thickness; self.closed = closed; self.pour = pour }
    }

    public enum RunKind: String, Sendable { case straight = "Straight", curved = "Curved" }

    /// A stretch of form between corners (or one curve).
    public struct Run: Identifiable, Sendable {
        public var id: Int
        public var owner: String
        public var pour: Int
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
        /// Form length set in all, and how much of it earlier pours' boards supply.
        public var set: Double
        public var reused: Double
        public var cost: Double?
    }

    public struct Takeoff: Sendable {
        public var template: FormworkTemplate
        public var runs: [Run] = []
        public var lumber: [Lumber] = []
        /// Stakes by length, longest first.
        public var stakes: [(length: Double, count: Int)] = []
        /// Stakes driven in all (more than are bought when forms are reused).
        public var stakesSet = 0
        public var fasteners = 0
        /// Curved form: total length set, the length to buy, and pieces of the flexible form's stock length.
        public var flexibleLength = 0.0
        public var flexiblePieces = 0
        /// Form length in all, along the slope.
        public var formLength = 0.0
        /// Form contact area: length times the concrete thickness.
        public var contactArea = 0.0
        /// Edge length where two of the edges run together, formed once.
        public var sharedLength = 0.0
        public var pours = 1
        public var warnings: [String] = []

        public var stakeCount: Int { stakes.reduce(0) { $0 + $1.count } }
        public var lumberPurchased: Double { lumber.reduce(0) { $0 + $1.plan.purchased } }
        /// Board length the purchase is cut into.
        public var lumberNeeded: Double { lumber.reduce(0) { $0 + $1.plan.needed } }
        /// Board length set over every pour.
        public var lumberSet: Double { lumber.reduce(0) { $0 + $1.set } }
        public var lumberReused: Double { lumber.reduce(0) { $0 + $1.reused } }
        public var lumberWaste: Double { lumberPurchased - lumberNeeded }
        public var wastePercent: Double { lumberPurchased > 0 ? lumberWaste / lumberPurchased * 100 : 0 }
        public var naivePurchase: Double { lumber.reduce(0) { $0 + $1.naivePurchase } }
        /// What it all costs, when the template prices any of it.
        public var cost: Double? {
            let t = template
            var total = 0.0, priced = false
            for l in lumber { if let c = l.cost { total += c; priced = true } }
            if t.stakeCost > 0 { total += Double(stakeCount) * t.stakeCost; priced = true }
            if t.fastenerCost > 0 { total += Double(fasteners) * t.fastenerCost; priced = true }
            if t.flexibleCost > 0, flexiblePieces > 0 { total += Double(flexiblePieces) * t.flexibleLength * t.flexibleCost; priced = true }
            return priced ? total : nil
        }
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

    /// One piece of an edge, formed or not.
    struct Piece { var a: Point3D; var b: Point3D; var formed: Bool; var height: Double }

    /// The edges as pieces, with whatever runs along an earlier edge marked as not formed: where two
    /// edges lie on the same line, the stretch they share is formed once, on the first, at the taller of
    /// the two heights. They need not share their ends.
    static func pieces(of edges: [Edge], shared: inout Double) -> [[Piece]] {
        var all: [[Piece]] = []
        for e in edges {
            var list: [Piece] = []
            let n = e.ring.count
            for i in 0..<(e.closed ? n : max(n - 1, 0)) where e.ring[i].plan.distance(to: e.ring[(i + 1) % n].plan) > 1e-9 {
                list.append(Piece(a: e.ring[i], b: e.ring[(i + 1) % n], formed: true, height: e.thickness))
            }
            all.append(list)
        }
        let tol = 0.01
        for ei in all.indices where ei > 0 {
            var refined: [Piece] = []
            for piece in all[ei] {
                let a = piece.a.plan, b = piece.b.plan
                let d = b - a, len = d.length
                let u = d.normalized
                // The stretches of this piece that lie along a piece of an earlier edge.
                var covered: [(Double, Double)] = []
                for ej in 0..<ei {
                    for (k, other) in all[ej].enumerated() where other.formed {
                        let c = other.a.plan, e2 = other.b.plan
                        let offC = abs((c.x - a.x) * u.dy - (c.y - a.y) * u.dx), offE = abs((e2.x - a.x) * u.dy - (e2.y - a.y) * u.dx)
                        guard offC <= tol, offE <= tol else { continue }
                        let tc = ((c.x - a.x) * u.dx + (c.y - a.y) * u.dy), te = ((e2.x - a.x) * u.dx + (e2.y - a.y) * u.dy)
                        let lo = max(0, min(tc, te)), hi = min(len, max(tc, te))
                        guard hi - lo > tol else { continue }
                        covered.append((lo, hi))
                        if piece.height > other.height { all[ej][k].height = piece.height }
                    }
                }
                guard !covered.isEmpty else { refined.append(piece); continue }
                covered.sort { $0.0 < $1.0 }
                var merged: [(Double, Double)] = []
                for c in covered { if let last = merged.last, c.0 <= last.1 + tol { merged[merged.count - 1].1 = max(last.1, c.1) } else { merged.append(c) } }
                func at(_ t: Double) -> Point3D {
                    let f = len > 0 ? t / len : 0
                    return Point3D(x: piece.a.x + (piece.b.x - piece.a.x) * f, y: piece.a.y + (piece.b.y - piece.a.y) * f, z: piece.a.z + (piece.b.z - piece.a.z) * f)
                }
                var from = 0.0
                for (lo, hi) in merged {
                    if lo - from > tol { refined.append(Piece(a: at(from), b: at(lo), formed: true, height: piece.height)) }
                    refined.append(Piece(a: at(lo), b: at(hi), formed: false, height: piece.height))
                    shared += hi - lo
                    from = hi
                }
                if len - from > tol { refined.append(Piece(a: at(from), b: at(len), formed: true, height: piece.height)) }
            }
            all[ei] = refined
        }
        return all
    }

    public static func takeoff(edges: [Edge], template t: FormworkTemplate, metric: Bool) -> Takeoff {
        var out = Takeoff(template: t)
        let allowance = metric ? 0.019 : 0.75 / 12
        let straight = 1.0   // degrees: less of a bend than this is no bend
        let pieceLists = pieces(of: edges, shared: &out.sharedLength)
        let pours = Array(Set(edges.map(\.pour))).sorted()
        out.pours = max(pours.count, 1)

        // Board pieces, stakes and curved form, pour by pour.
        var piecesByBoard: [String: [Int: [Double]]] = [:]
        var boardByName: [String: FormBoard] = [:]
        var stakesByPour: [Int: [Double: Int]] = [:]
        var flexibleByPour: [Int: Double] = [:]
        let stakeLengths = t.stake.lengths.sorted()

        func length3D(_ a: Point3D, _ b: Point3D) -> Double { let d = a.plan.distance(to: b.plan); return (d * d + (b.z - a.z) * (b.z - a.z)).squareRoot() }
        func deflection(_ a: Point3D, _ b: Point3D, _ c: Point3D) -> Double {
            let u = b.plan - a.plan, v = c.plan - b.plan
            guard u.length > 1e-12, v.length > 1e-12 else { return 0 }
            let cosine = max(-1, min(1, u.normalized.dot(v.normalized)))
            return acos(cosine) * 180 / .pi
        }

        for (ei, e) in edges.enumerated() {
            let list = pieceLists[ei]
            guard !list.isEmpty else { continue }
            // Chains of formed pieces: the whole edge, or what is left between shared stretches.
            var chains: [(points: [Point3D], heights: [Double], closed: Bool)] = []
            if e.closed, list.allSatisfy(\.formed) {
                chains.append((list.map(\.a), list.map(\.height), true))
            } else {
                // A closed edge is walked from just after a gap, so no chain is split across its start.
                var order = Array(list.indices)
                if e.closed, let gap = list.firstIndex(where: { !$0.formed }) { order = Array(order[(gap + 1)...] + order[...gap]) }
                var pts: [Point3D] = [], hs: [Double] = []
                for i in order {
                    let piece = list[i]
                    // A gap between pieces (an open edge's pieces always join) also ends a chain.
                    if piece.formed, let last = pts.last, last.plan.distance(to: piece.a.plan) > 1e-6 { chains.append((pts, hs, false)); pts = []; hs = [] }
                    if piece.formed {
                        if pts.isEmpty { pts.append(piece.a) }
                        pts.append(piece.b); hs.append(piece.height)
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
                    let a = bend[i], b = bend[min(i + 1, count)]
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
                        for b in stack { piecesByBoard[b.name, default: [:]][e.pour, default: []] += pieces; boardByName[b.name] = b }
                        stakes = max(2, Int((length / max(t.stakeSpacing, 1e-6) - 1e-9).rounded(.up)) + 1)
                        if t.stakeAtJoints { stakes += max(pieces.count - 1, 0) }
                    } else {
                        names = [t.flexibleForm]
                        flexibleByPour[e.pour, default: 0] += length
                        out.flexibleLength += length
                        stakes = max(2, Int((length / max(t.curveStakeSpacing, 1e-6) - 1e-9).rounded(.up)) + 1)
                    }
                    let want = formHeight + t.stakeEmbedment
                    let stakeLength = stakeLengths.first { $0 >= want - 1e-9 } ?? stakeLengths.last ?? want
                    if let longestStake = stakeLengths.last, want > longestStake + 1e-9, !out.warnings.contains(where: { $0.hasPrefix("The longest stake") }) {
                        out.warnings.append("The longest stake is shorter than the form height plus the embedment for some forms.")
                    }
                    stakesByPour[e.pour, default: [:]][stakeLength, default: 0] += stakes
                    out.stakesSet += stakes
                    out.formLength += length
                    out.contactArea += length * height
                    out.runs.append(Run(id: out.runs.count + 1, owner: e.owner, pour: e.pour, kind: kind, length: length, thickness: height, boards: names, pieces: pieces, stakes: stakes, stakeLength: stakeLength, start: point(s), end: point(endIndex)))
                }
            }
        }

        let reuse = t.reuseForms && pours.count > 1
        for (name, byPour) in piecesByBoard.sorted(by: { (boardByName[$0.key]?.height ?? 0) < (boardByName[$1.key]?.height ?? 0) }) {
            guard let b = boardByName[name] else { continue }
            let everything = pours.flatMap { byPour[$0] ?? [] }
            var buy = everything, reused = 0.0
            if reuse {
                // Pour by pour: a piece comes from a board an earlier pour left when one is long enough
                // (the shortest that is), and only what is left over is bought. After the pour everything
                // set in it is stripped and on hand again.
                buy = []
                var onHand: [Double] = []
                for pour in pours {
                    let wanted = (byPour[pour] ?? []).sorted(by: >)
                    var next: [Double] = []
                    for piece in wanted {
                        if let i = onHand.indices.filter({ onHand[$0] >= piece - 1e-9 }).min(by: { onHand[$0] < onHand[$1] }) {
                            let left = onHand[i] - piece - t.kerf
                            onHand.remove(at: i)
                            if left >= t.minimumPiece { onHand.append(left) }
                            reused += piece
                        } else { buy.append(piece) }
                        next.append(piece)
                    }
                    onHand += next
                }
            }
            let plan = CutOptimizer.plan(pieces: buy, stock: t.stockLengths, kerf: t.kerf)
            let price = t.boardCosts[name].flatMap { $0 > 0 ? $0 * plan.purchased : nil }
            out.lumber.append(Lumber(board: b, plan: plan, naivePurchase: CutOptimizer.naivePurchase(pieces: everything, stock: t.stockLengths), set: everything.reduce(0, +), reused: reused, cost: price))
        }
        // Stakes and curved form: with reuse, the most any one pour needs; fasteners are used up every time.
        var stakeCounts: [Double: Int] = [:]
        for (_, counts) in stakesByPour { for (length, n) in counts { stakeCounts[length] = reuse ? max(stakeCounts[length] ?? 0, n) : (stakeCounts[length] ?? 0) + n } }
        out.stakes = stakeCounts.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
        out.fasteners = out.stakesSet * max(t.fastenersPerStake, 0)
        let flexible = reuse ? (flexibleByPour.values.max() ?? 0) : out.flexibleLength
        if flexible > 0, t.flexibleLength > 0 { out.flexiblePieces = Int((flexible / t.flexibleLength - 1e-9).rounded(.up)) }
        return out
    }
}

public extension FormworkBuilder {
    /// The edges to form for a set of hardscapes, each one a pour in the order given: the rim of the concrete
    /// (as deep as a thickened edge round it, when there is one), the rims of its islands, and both faces of
    /// its curbs. Curbs come first, so that where a curb stands against the slab the one form between them
    /// is the curb's.
    static func edges(for models: [HardscapeBuilder.Model]) -> [Edge] {
        var out: [Edge] = []
        for (pour, m) in models.enumerated() where m.isValid && m.hardscape.section.isConcrete {
            let h = m.hardscape
            var rim = h.section.concreteThickness
            for c in m.curbs {
                let s = c.section
                if s.kind == .thickenedEdge {
                    if c.onPerimeter { rim = max(rim, s.depth) }
                    continue
                }
                let whole = s.height + s.depth
                out.append(Edge(owner: "\(h.name), \(s.name) face", ring: c.path, thickness: s.kind == .curbAndGutter ? s.depth : whole, closed: c.closed, pour: pour))
                out.append(Edge(owner: "\(h.name), \(s.name) back", ring: c.offsetPath(s.outsideWidth), thickness: whole, closed: c.closed, pour: pour))
            }
            out.append(Edge(owner: h.name, ring: m.ring, thickness: rim, closed: true, pour: pour))
            for (i, island) in m.rings.dropFirst().enumerated() {
                out.append(Edge(owner: "\(h.name), island \(i + 1)", ring: island, thickness: h.section.concreteThickness, closed: true, pour: pour))
            }
        }
        return out
    }
}
