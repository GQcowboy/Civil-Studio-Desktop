import AppKit
import Network
import CivilCore

/// The Agent Connector: lets an AI agent on this Mac (Claude Desktop, Claude
/// Code, anything that speaks the Model Context Protocol) work on the drawing
/// that is open, through the tools in `CivilCore/Agent`. Off until the user
/// turns it on. It listens on this Mac only (127.0.0.1) and takes calls only
/// from a program that sends its token, which is kept in a file only the user
/// can read; the bridge (`--agent-bridge`) reads the same file.
final class AgentConnector: ObservableObject {
    static let shared = AgentConnector()
    static let enabledKey = "agentConnector.enabled"
    static let preferredPort: UInt16 = 47821

    struct Entry: Identifiable {
        let id = UUID()
        let time = Date()
        var tool: String
        var summary: String
        var failed: Bool
        var changed: Bool
    }

    enum Status: Equatable {
        case off
        case starting
        case listening(port: Int)
        case failed(String)
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var activity: [Entry] = []
    @Published private(set) var token = ""

    /// False for a headless run started with `CIVILSTUDIO_AGENT`, which never touches the saved setting.
    private var persists = true
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.civilstudio.agent-connector")
    private var documents: [WeakDocument] = []
    private weak var current: ProjectDocument?
    private lazy var host = DocumentAgentHost(connector: self)
    private lazy var server: MCPServer = {
        let s = MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: host))
        s.onCall = { [weak self] tool, arguments, result in self?.record(tool, arguments, result) }
        return s
    }()

    private struct WeakDocument { weak var document: ProjectDocument? }

    /// A headless run writes where its port and token are only to a file it was given, never to the app's own.
    private var writesInfo: Bool { persists || ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT_INFO"] != nil }

    var isEnabled: Bool {
        if ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT"] == "1" { return true }
        return UserDefaults.standard.bool(forKey: AgentConnector.enabledKey)
    }

    /// Starts the connector if the user left it on (or a headless run asks for it). A headless capture
    /// never starts it on the user's setting: it would take over the running app's connector file, and
    /// agents would then be sent to a process that is gone a few seconds later.
    func startIfEnabled() {
        let env = ProcessInfo.processInfo.environment
        if env["CIVILSTUDIO_AGENT"] == "1" { persists = false }
        else if env["CIVILSTUDIO_SNAPSHOT"] != nil { persists = false; return }
        if isEnabled, status == .off { start() }
    }

    func setEnabled(_ on: Bool) {
        if persists { UserDefaults.standard.set(on, forKey: AgentConnector.enabledKey) }
        if on { start() } else { stop() }
    }

    // MARK: Documents

    func register(_ document: ProjectDocument) {
        documents.removeAll { $0.document == nil || $0.document === document }
        documents.append(WeakDocument(document: document))
        if current == nil { current = document }
    }

    func setCurrent(_ document: ProjectDocument) { current = document }

    /// The drawing agents work on: the window used last, else any open one.
    var currentDocument: ProjectDocument? { current ?? documents.compactMap(\.document).last }

    // MARK: Listening

    private func start() {
        stop()
        status = .starting
        // The same token from one launch to the next, so a client set up once keeps working.
        token = AgentConnectorInfo.read()?.token ?? AgentConnector.newToken()
        _ = server    // made here, on the main thread; calls then use it from their own threads
        let wanted = ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT_PORT"].flatMap { UInt16($0) } ?? AgentConnector.preferredPort
        listen(on: wanted, triesLeft: 8)
    }

    private func listen(on port: UInt16, triesLeft: Int) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // This Mac only: nothing on the network can reach the port.
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        guard let listener = try? NWListener(using: parameters) else { status = .failed("The connector could not open port \(port)."); return }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.status = .listening(port: Int(port))
                    if self.writesInfo { try? AgentConnectorInfo(port: Int(port), token: self.token, pid: ProcessInfo.processInfo.processIdentifier).write() }
                case .failed, .cancelled:
                    listener.cancel()
                    if triesLeft > 0 { self.listen(on: port + 1, triesLeft: triesLeft - 1) } else { self.status = .failed("No free port near \(AgentConnector.preferredPort).") }
                default: break
                }
            }
        }
        listener.start(queue: queue)
    }

    func stop() {
        let old = listener
        listener = nil
        old?.cancel()
        if case .listening = status, writesInfo {
            // Keep the token for next time; say nothing is listening by dropping the port.
            try? AgentConnectorInfo(port: 0, token: token, pid: 0).write()
        }
        status = .off
    }

    private static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: HTTP

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = HTTPRequest(buffer) {
                self.respond(to: request, on: connection)
            } else if done || error != nil || buffer.count > 64 << 20 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        func send(_ status: String, _ body: Data = Data(), type: String = "application/json", extra: String = "") {
            var head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\(extra)"
            if !body.isEmpty { head += "Content-Type: \(type)\r\n" }
            connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
        // A web page must not be able to reach the drawing: only this Mac's own address, and no browser origin.
        let hostName = (request.headers["host"] ?? "").split(separator: ":").first.map(String.init) ?? ""
        guard hostName == "127.0.0.1" || hostName == "localhost" else { return send("403 Forbidden") }
        if let origin = request.headers["origin"], !origin.hasPrefix("http://127.0.0.1"), !origin.hasPrefix("http://localhost") { return send("403 Forbidden") }
        guard request.path == "/mcp" || request.path == "/mcp/" else { return send("404 Not Found") }
        guard request.headers["authorization"] == "Bearer \(token)", !token.isEmpty else { return send("401 Unauthorized", extra: "WWW-Authenticate: Bearer\r\n") }
        guard request.method == "POST" else { return send("405 Method Not Allowed", extra: "Allow: POST\r\n") }

        // Tools work on the document, which lives on the main thread; long work (reading a point cloud's file)
        // is done here, off it, between two visits to it. Each call has its own thread, so one that is taking
        // long does not hold up the next (asking how far along it is, for one).
        let server = self.server
        DispatchQueue.global(qos: .userInitiated).async {
            let busy = "Civil Studio Desktop did not answer in three minutes: it is busy, or waiting on a dialog the user has to close."
            let threads = MCPServer.Threads(patience: AgentConnector.patience, busy: busy) { block in
                // On the main thread, waiting for it. If the app is stuck, give up, and make sure the block never runs late.
                let turn = Turn()
                DispatchQueue.main.async { if turn.take() { block(); turn.finish() } }
                return turn.wait(180)
            }
            if let reply = server.handle(request.body, threads: threads) { send("200 OK", reply) } else { send("202 Accepted") }
        }
    }

    /// How long a call waits for long work before it answers "still working" and leaves the work to finish in
    /// the background. Short of the minute after which a client gives up on a call.
    static let patience: TimeInterval = ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT_PATIENCE"].flatMap { Double($0) } ?? 45

    /// One block's turn on the main thread: either it starts within the wait, and is then waited for to the
    /// end, or the wait gives up and the block never runs.
    private final class Turn {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var started = false, abandoned = false
        func take() -> Bool { lock.lock(); defer { lock.unlock() }; if abandoned { return false }; started = true; return true }
        func finish() { done.signal() }
        func wait(_ seconds: TimeInterval) -> Bool {
            if done.wait(timeout: .now() + seconds) == .success { return true }
            lock.lock()
            if !started { abandoned = true; lock.unlock(); return false }
            lock.unlock()
            done.wait()
            return true
        }
    }


    // MARK: Activity

    /// A result in a line a person can read: a sentence as it is, a table of values as "name value" pairs.
    static func plain(_ text: String) -> String {
        guard text.hasPrefix("{"), let object = JSONValue(data: Data(text.utf8))?.object else { return text.split(separator: "\n").first.map(String.init) ?? "" }
        func word(_ key: String) -> String { key.replacingOccurrences(of: "_", with: " ") }
        var parts: [String] = []
        for key in object.keys.sorted() {
            switch object[key]! {
            case .string(let s): if s.count <= 60 { parts.append("\(word(key)) \(s)") }
            case .number(let n): parts.append("\(word(key)) \(JSONValue.number(n).text)")
            case .array(let a): if !a.isEmpty { parts.append("\(a.count) \(word(key))") }
            default: break
            }
        }
        return parts.joined(separator: ", ")
    }

    private func record(_ tool: String, _ arguments: JSONValue, _ result: AgentToolResult) {
        let changed = server.tools.first { $0.name == tool }.map { !$0.readOnly } ?? false
        let line = AgentConnector.plain(result.text)
        let summary = line.count > 160 ? String(line.prefix(160)) + "…" : line
        activity.append(Entry(tool: tool, summary: summary, failed: result.isError, changed: changed))
        if activity.count > 200 { activity.removeFirst(activity.count - 200) }
        // What an agent changes (or fails at) is said on the command line too, where the user is looking.
        if changed || result.isError, let document = currentDocument {
            document.engine.log("Agent ▸ \(tool): " + (result.isError ? "** \(summary) **" : summary))
        }
    }
}

/// A whole HTTP request, once all of it has arrived.
private struct HTTPRequest {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)), let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        method = String(first[0])
        path = String(first[1].split(separator: "?").first ?? "")
        headers = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let start = end.upperBound
        guard data.count - start >= length else { return nil }
        body = data.subdata(in: start..<(start + length))
    }
}

/// The open drawing, as the tools see it.
final class DocumentAgentHost: AgentHost {
    private unowned let connector: AgentConnector
    init(connector: AgentConnector) { self.connector = connector }

    private var document: ProjectDocument? { connector.currentDocument }

    var isAvailable: Bool { document != nil }
    var project: Project { document?.project ?? Project(name: "") }
    var drawingURL: URL? { document?.fileURL }
    var reportSurfaces: [TinSurface] { document?.allSurfaces ?? [] }

    /// Everything that can be seen: the drawing's objects and its placed sheets.
    private func extents(_ p: Project) -> Bounds2D? {
        var b = p.bounds
        for u in p.pdfUnderlays where u.isOn { b = Bounds2D.union(b, u.bounds) }
        return b
    }

    /// Runs something an agent asked for so that each change it makes is its own step to undo (see
    /// `ProjectDocument.isolatesUndo`).
    private func alone(_ body: () -> Void) {
        guard let document else { return body() }
        let was = document.isolatesUndo
        document.isolatesUndo = true
        body()
        document.isolatesUndo = was
    }

    func mutate(_ action: String, _ change: (inout Project) -> Void) {
        guard let document else { return }
        let before = document.project
        alone { document.mutate(action, change) }
        let after = document.project
        let vs = document.viewState
        // Show what was made: turn its kind on, and zoom out when the drawing has grown past what was there.
        if after.points.count > before.points.count { vs.showPoints = true }
        if after.surfaces.count > before.surfaces.count { vs.showContours = true }
        if after.pipeNetworks != before.pipeNetworks { vs.showPipeNetworks = true; document.commands.currentNetworkID = after.pipeNetworks.last?.id }
        if after.sites != before.sites { vs.showFeatureLines = true }
        // A cloud that now draws from another file (classified) is read afresh; a new one is brought into view.
        for c in after.pointClouds {
            guard let was = before.pointCloud(id: c.id) else { vs.zoomExtentsRequested += 1; continue }
            if was.path != c.path || was.isRelative != c.isRelative { document.pointClouds.reload(c.id) }
        }
        if after.hardscapes.count > before.hardscapes.count, let h = after.hardscapes.last { vs.selectedRefs = []; vs.selection = .hardscape(h.id) }
        if let now = extents(after) {
            let was = extents(before)
            let grew = was.map { now.minX < $0.minX - 1e-6 || now.minY < $0.minY - 1e-6 || now.maxX > $0.maxX + 1e-6 || now.maxY > $0.maxY + 1e-6 } ?? true
            if grew { vs.zoomExtentsRequested += 1 }
        }
        vs.redrawTick += 1
    }

    func runCommands(_ lines: [String], keepOpen: Bool) throws -> String {
        guard let document else { throw AgentToolError(MCPBridge.offline) }
        let engine = document.engine
        let mark = engine.history.last?.id
        // As with `mutate`: what each line does is its own step to undo, not one with whatever came before or after.
        alone {
            for line in lines {
                if line.trimmingCharacters(in: .whitespaces).isEmpty { engine.enter() } else { engine.inputText = line; engine.submit() }
            }
        }
        var printed = engine.history
        if let mark, let at = printed.firstIndex(where: { $0.id == mark }) { printed.removeFirst(at + 1) }
        var out = printed.map(\.text)
        if engine.isActive {
            if keepOpen { out.append("(the command is still asking: \(engine.promptText))") }
            else { let asking = engine.promptText; engine.cancel(silent: true); out.append("(cancelled the command, which was still asking: \(asking))") }
        }
        document.viewState.redrawTick += 1
        return out.isEmpty ? "(the command line printed nothing)" : out.joined(separator: "\n")
    }

    /// The 3D model drawn offscreen by the app's own 3D view, on white: everything, or a box of the drawing,
    /// seen from a compass direction and a tilt above the horizon.
    func renderModel(azimuth: Double, tilt: Double, bounds: Bounds2D?, elevations: ClosedRange<Double>?, pixelWidth: Int, parallel: Bool) throws -> Data {
        guard let document else { throw AgentToolError(MCPBridge.offline) }
        guard document.xrefs.bounds != nil else { throw AgentToolError("The drawing is empty: there is nothing to look at yet.") }
        // The view draws at the screen's pixel density, so its size in points is the picture's width over that.
        let density = max(NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1)).convertToBacking(NSSize(width: 1, height: 1)).width, NSScreen.main?.backingScaleFactor ?? 1, 1)
        let w = (CGFloat(pixelWidth) / density).rounded(), h = (w * 0.62).rounded()
        let a = azimuth * .pi / 180, t = max(5, min(89, tilt)) * .pi / 180
        var camera: SheetCamera?
        if let b = bounds {
            // The box's middle, and an eye far enough back for all of it to show.
            let ground = document.elevation(at: b.center)?.0 ?? 0
            let z = elevations ?? ground...ground
            let ex = document.viewState.exaggeration3D
            let tall = (z.upperBound - z.lowerBound) * ex
            let radius = max((b.width * b.width + b.height * b.height + tall * tall).squareRoot() / 2, 1e-3)
            let vertical = 50.0 * .pi / 180, horizontal = 2 * atan(tan(vertical / 2) * Double(w / h))
            let distance = radius / sin(min(vertical, horizontal) / 2) * 0.85
            let target = Point3D(x: b.center.x, y: b.center.y, z: (z.lowerBound + z.upperBound) / 2)
            // The view tilts in the scene, where heights are exaggerated; the eye's height is given back in drawing terms.
            let eye = Point3D(x: target.x + sin(a) * cos(t) * distance, y: target.y + cos(a) * cos(t) * distance, z: target.z + sin(t) * distance / max(ex, 1e-9))
            // A parallel view shows a height of the model, not an angle: enough for the box to fit both ways.
            let aspect = Double(w / h)
            camera = SheetCamera(eye: eye, target: target, fieldOfView: 50, aspect: aspect, parallelHeight: parallel ? 2 * radius * max(1, 1 / aspect) * 1.05 : nil)
        }
        let model = ModelSCNView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        model.document = document
        // Scene axes: x east, z south; the view's yaw is measured from south toward east.
        model.configureForPlot(yaw: .pi - a, pitch: t, camera: camera, parallel: parallel)
        var image = model.offscreenSnapshot()
        if !document.project.pointClouds.isEmpty {
            // Point cloud pieces stream in: draw again until none are pending, for a few seconds at most.
            let deadline = Date().addingTimeInterval(4)
            var quiet = 0
            repeat {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                image = model.offscreenSnapshot()
                quiet = model.lastCloudStats.nodesPending == 0 ? quiet + 1 : 0
            } while quiet < 2 && Date() < deadline
        }
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { throw AgentToolError("The picture could not be made.") }
        return png
    }

    func undo() throws -> String {
        guard let document, let manager = document.undoManager, manager.canUndo else { throw AgentToolError("There is nothing to undo.") }
        let name = manager.undoActionName
        manager.undo()
        document.viewState.redrawTick += 1
        return "Undid" + (name.isEmpty ? " the last change." : ": \(name).")
    }

    func renderPlan(bounds: Bounds2D?, pixelWidth: Int) throws -> Data {
        guard let document else { throw AgentToolError(MCPBridge.offline) }
        guard var area = bounds ?? extents(document.project) else { throw AgentToolError("The drawing is empty: there is nothing to look at yet.") }
        // A margin around everything, and never a sliver.
        if bounds == nil {
            let pad = max(area.maxX - area.minX, area.maxY - area.minY) * 0.04
            area = Bounds2D(minX: area.minX - pad, minY: area.minY - pad, maxX: area.maxX + pad, maxY: area.maxY + pad)
        }
        let spanX = max(area.maxX - area.minX, 1e-6), spanY = max(area.maxY - area.minY, 1e-6)
        var width = CGFloat(pixelWidth), height = width * CGFloat(spanY / spanX)
        if height > 2000 { width *= 2000 / height; height = 2000 }
        height = max(height, width / 4)
        let pointsPerUnit = min(width / CGFloat(spanX), height / CGFloat(spanY))
        let w = Int(width.rounded()), h = Int(height.rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AgentToolError("The picture could not be made.")
        }
        let plan = PlanNSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        plan.document = document
        let theme = ThemeStore.shared
        theme.plotCanvas = .light
        defer { theme.plotCanvas = nil }
        plan.configureForPlot(center: Point2D(x: (area.minX + area.maxX) / 2, y: (area.minY + area.maxY) / 2), pointsPerUnit: pointsPerUnit, size: NSSize(width: w, height: h),
                              settings: PlanNSView.PlotSettings(rasterScale: 1, showMap: false))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        plan.draw(plan.bounds)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw AgentToolError("The picture could not be made.") }
        return png
    }
}
