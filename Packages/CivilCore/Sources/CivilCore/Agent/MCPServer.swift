import Foundation

// The connector: a Model Context Protocol server. An agent (Claude Desktop,
// Claude Code, anything that speaks MCP) lists the tools and calls them; this
// file is the protocol, with no transport in it. The app serves it over HTTP on
// this Mac only, and `civilstudio mcp` over standard input and output.

/// What a tool hands back: text for the agent to read, and pictures when it asked to look.
public struct AgentToolResult: Sendable {
    public var text: String
    public var images: [(data: Data, mimeType: String)]
    public var isError: Bool

    public init(_ text: String, images: [(data: Data, mimeType: String)] = [], isError: Bool = false) {
        self.text = text
        self.images = images
        self.isError = isError
    }

    public init(json: JSONValue) { self.init(json.text) }
}

/// A tool call that cannot be done, said in words the agent can act on.
public struct AgentToolError: Error, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

/// Work too long to do on the thread the drawing lives on (reading a point cloud's file, classifying it).
/// A tool that has such work takes what it needs from the drawing first, hands this back, and the work is
/// then run somewhere else; what the work returns is run back on the drawing's thread to put the result in.
public struct AgentWork {
    /// What is being done, for a person to read while it runs.
    public var label: String
    public var run: (_ progress: @escaping (Double) -> Void, _ isCancelled: @escaping () -> Bool) throws -> () throws -> AgentToolResult

    public init(_ label: String, run: @escaping (_ progress: @escaping (Double) -> Void, _ isCancelled: @escaping () -> Bool) throws -> () throws -> AgentToolResult) {
        self.label = label
        self.run = run
    }
}

/// One thing an agent can do: its name, what it is for, the arguments it takes (a JSON Schema), and the work.
public struct AgentTool {
    public var name: String
    public var title: String
    public var description: String
    public var inputSchema: JSONValue
    /// True when the tool only reads the drawing or a file.
    public var readOnly: Bool
    public var handler: (JSONValue) throws -> AgentToolResult
    /// For a tool with long work: the first step, on the drawing's thread. `handler` does all three steps in a row.
    public var staged: ((JSONValue) throws -> AgentWork)?

    public init(name: String, title: String, description: String, inputSchema: JSONValue, readOnly: Bool, handler: @escaping (JSONValue) throws -> AgentToolResult) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
        self.handler = handler
    }

    public init(name: String, title: String, description: String, inputSchema: JSONValue, readOnly: Bool, staged: @escaping (JSONValue) throws -> AgentWork) {
        self.init(name: name, title: title, description: description, inputSchema: inputSchema, readOnly: readOnly) { a in try staged(a).run({ _ in }, { false })() }
        self.staged = staged
    }

    var listing: JSONValue {
        ["name": .string(name), "title": .string(title), "description": .string(description), "inputSchema": inputSchema,
         "annotations": ["title": .string(title), "readOnlyHint": .bool(readOnly), "destructiveHint": .bool(!readOnly), "openWorldHint": false]]
    }
}

/// What long work is going on for agents, and what finished after its caller had stopped waiting. Any thread.
public final class AgentJobs {
    public static let shared = AgentJobs()

    public final class Job {
        public let tool: String
        public let label: String
        public let started = Date()
        private let lock = NSLock()
        private var _fraction = 0.0, _late = false, _ended: Date?, _result = "", _failed = false
        init(tool: String, label: String) { self.tool = tool; self.label = label }
        public var fraction: Double { get { lock.lock(); defer { lock.unlock() }; return _fraction } set { lock.lock(); _fraction = max(0, min(1, newValue)); lock.unlock() } }
        /// True once the caller was told "still working" and went away.
        public var late: Bool { get { lock.lock(); defer { lock.unlock() }; return _late } set { lock.lock(); _late = newValue; lock.unlock() } }
        public var ended: Date? { lock.lock(); defer { lock.unlock() }; return _ended }
        public var result: String { lock.lock(); defer { lock.unlock() }; return _result }
        public var failed: Bool { lock.lock(); defer { lock.unlock() }; return _failed }
        func end(_ text: String, failed: Bool) { lock.lock(); _ended = Date(); _result = text; _failed = failed; lock.unlock() }
    }

    private let lock = NSLock()
    private var jobs: [Job] = []

    public func begin(tool: String, label: String) -> Job {
        let j = Job(tool: tool, label: label)
        lock.lock()
        // Finished work is kept a while, for an agent that comes back to ask how it went.
        jobs.removeAll { j in j.ended.map { !j.late || Date().timeIntervalSince($0) > 3600 } ?? false }
        jobs.append(j)
        lock.unlock()
        return j
    }

    public var running: [Job] { lock.lock(); defer { lock.unlock() }; return jobs.filter { $0.ended == nil } }
    /// Work that finished after its caller was told it was still going, newest last.
    public var finishedLate: [Job] { lock.lock(); defer { lock.unlock() }; return jobs.filter { $0.ended != nil && $0.late } }

    /// What is running and what finished unseen, for a tool to report (leaving out the tool that is asking).
    public func report(except tool: String? = nil) -> [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        let now = running.filter { $0.tool != tool }
        if !now.isEmpty { o["working"] = .array(now.map { ["task": .string($0.label), "done": .string(String(format: "%.0f %%", $0.fraction * 100)), "seconds": .number(Date().timeIntervalSince($0.started).rounded())] }) }
        let done = finishedLate.suffix(5)
        if !done.isEmpty { o["finished_in_background"] = .array(done.map { ["task": .string($0.label), "result": .string($0.result), "failed": .bool($0.failed), "seconds_ago": .number(Date().timeIntervalSince($0.ended ?? Date()).rounded())] }) }
        return o
    }
}

public final class MCPServer {
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// The version offered to a client that asks for one this server does not know.
    public static let preferredVersion = "2025-06-18"

    public let name: String
    public let version: String
    public let instructions: String
    public private(set) var tools: [AgentTool]
    /// Called after every tool call, for a log the user can read: the tool, its arguments, and what came back.
    public var onCall: ((_ tool: String, _ arguments: JSONValue, _ result: AgentToolResult) -> Void)?

    public init(name: String, version: String, instructions: String, tools: [AgentTool]) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.tools = tools
    }

    /// How calls are run when the drawing lives on one thread that a person is also using.
    public struct Threads {
        /// Runs a block on the drawing's thread and waits for it. False when it never ran (the thread was busy too long).
        public var drawing: (@escaping () -> Void) -> Bool
        /// How long a call waits for long work before answering "still working"; the work carries on and its
        /// result goes into the drawing when it is done. Infinite: all of a call is done on the calling thread.
        public var patience: TimeInterval
        /// What to say when the drawing's thread never answered.
        public var busy: String

        public init(patience: TimeInterval = .infinity, busy: String = "The drawing is busy.", drawing: @escaping (@escaping () -> Void) -> Bool) {
            self.drawing = drawing; self.patience = patience; self.busy = busy
        }

        /// Everything on the calling thread.
        public static let inline = Threads { block in block(); return true }
    }

    /// Answers one message (or a batch). Nil when nothing is owed: a notification, or a reply to a request this server never made.
    public func handle(_ body: Data, threads: Threads = .inline) -> Data? {
        guard let message = JSONValue(data: body) else { return MCPServer.failure(id: .null, code: -32700, "The message is not JSON.").data }
        if let batch = message.array {
            let replies = batch.compactMap { respond(to: $0, threads) }
            return replies.isEmpty ? nil : JSONValue.array(replies).data
        }
        return respond(to: message, threads)?.data
    }

    /// A result that long work may set after the call that started it has gone.
    private final class Pending {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var result: AgentToolResult?
        private var left = false
        /// True when the caller had already gone.
        func finish(_ r: AgentToolResult) -> Bool { lock.lock(); result = r; let gone = left; lock.unlock(); done.signal(); return gone }
        /// The result if it comes within `patience`; otherwise nil, and from then on the caller counts as gone.
        func wait(_ patience: TimeInterval) -> AgentToolResult? {
            _ = done.wait(timeout: .now() + patience)
            lock.lock(); defer { lock.unlock() }
            if result == nil { left = true }
            return result
        }
    }

    private static func attempt(_ body: () throws -> AgentToolResult) -> AgentToolResult {
        do { return try body() }
        catch let e as AgentToolError { return AgentToolResult(e.description, isError: true) }
        catch let e as LocalizedError { return AgentToolResult(e.errorDescription ?? "\(e)", isError: true) }
        catch { return AgentToolResult("\(error)", isError: true) }
    }

    /// Runs a tool: on the drawing's thread, with any long work in between done off it.
    private func call(_ tool: AgentTool, _ arguments: JSONValue, _ threads: Threads) -> AgentToolResult? {
        guard let staged = tool.staged else {
            var outcome: AgentToolResult?
            return threads.drawing { outcome = MCPServer.attempt { try tool.handler(arguments) } } ? outcome : nil
        }
        var work: AgentWork?
        var early: AgentToolResult?
        guard threads.drawing({ do { work = try staged(arguments) } catch { early = MCPServer.attempt { throw error } } }) else { return nil }
        guard let work else { return early }
        let job = AgentJobs.shared.begin(tool: tool.name, label: work.label)
        let pending = Pending()
        let body = { [weak self] in
            var result: AgentToolResult
            do {
                let finish = try work.run({ job.fraction = $0 }, { false })
                var finished: AgentToolResult?
                result = threads.drawing { finished = MCPServer.attempt(finish) } ? (finished ?? AgentToolResult(threads.busy, isError: true)) : AgentToolResult(threads.busy, isError: true)
            } catch { result = MCPServer.attempt { throw error } }
            job.end(result.text, failed: result.isError)
            // Nobody is waiting any more: say in the log what became of it.
            if pending.finish(result) { _ = threads.drawing { self?.onCall?(tool.name, arguments, AgentToolResult("Finished in the background: " + result.text, isError: result.isError)) } }
        }
        if threads.patience.isInfinite { body(); return pending.wait(0) }
        DispatchQueue.global(qos: .userInitiated).async(execute: body)
        if let result = pending.wait(threads.patience) { return result }
        // What only reads has nothing to put in the drawing later: its answer is lost, so say how to get one sooner.
        if tool.readOnly { return AgentToolResult("This is taking more than \(Int(threads.patience)) seconds (\(work.label)), too long to wait for. Ask for less at a time: a smaller area, a narrower picture or fewer places.", isError: true) }
        job.late = true
        return AgentToolResult("Still working after \(Int(threads.patience)) seconds: \(work.label). It carries on in the background and its result goes into the drawing when it is done (one undo step). get_drawing lists what is still running, how far along it is, and what has finished.")
    }

    static func failure(id: JSONValue, code: Int, _ message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    private func respond(to message: JSONValue, _ threads: Threads) -> JSONValue? {
        guard let method = message["method"]?.string else {
            // A response from the client (to a request this server did not send) needs no answer.
            return message["id"] == nil || message["result"] != nil || message["error"] != nil ? nil : MCPServer.failure(id: message["id"] ?? .null, code: -32600, "The message has no method.")
        }
        guard let id = message["id"], !id.isNull else { return nil }    // a notification
        let params = message["params"] ?? .object([:])
        func result(_ value: JSONValue) -> JSONValue { ["jsonrpc": "2.0", "id": id, "result": value] }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            return result([
                "protocolVersion": .string(MCPServer.protocolVersions.contains(asked) ? asked : MCPServer.preferredVersion),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .string(name), "title": "Civil Studio Desktop", "version": .string(version)],
                "instructions": .string(instructions),
            ])
        case "ping":
            return result(.object([:]))
        case "tools/list":
            return result(["tools": .array(tools.map(\.listing))])
        case "tools/call":
            guard let toolName = params["name"]?.string, let tool = tools.first(where: { $0.name == toolName }) else {
                return MCPServer.failure(id: id, code: -32602, "There is no tool called \(params["name"]?.string ?? "(none)").")
            }
            let arguments = params["arguments"] ?? .object([:])
            guard let outcome = call(tool, arguments, threads) else { return MCPServer.failure(id: id, code: -32000, threads.busy) }
            _ = threads.drawing { [weak self] in self?.onCall?(toolName, arguments, outcome) }
            var content: [JSONValue] = [["type": "text", "text": .string(outcome.text)]]
            for image in outcome.images { content.append(["type": "image", "data": .string(image.data.base64EncodedString()), "mimeType": .string(image.mimeType)]) }
            return result(["content": .array(content), "isError": .bool(outcome.isError)])
        case "resources/list":
            return result(["resources": []])
        case "prompts/list":
            return result(["prompts": []])
        default:
            return MCPServer.failure(id: id, code: -32601, "This server does not have the method \(method).")
        }
    }
}

// MARK: - Standard input and output

/// Serves the protocol over standard input and output, one JSON message a line, as a client that starts the
/// server as a process expects. `answer` gets each message and returns the reply (nil for none).
public enum MCPStdio {
    public static func run(_ answer: (Data) -> Data?) {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let reply = answer(Data(trimmed.utf8)) else { continue }
            FileHandle.standardOutput.write(reply + Data([0x0A]))
        }
    }
}

/// Where the running app says its connector is: the port it listens on and the token a caller must send.
public struct AgentConnectorInfo: Codable, Equatable, Sendable {
    public var port: Int
    public var token: String
    public var pid: Int32

    public init(port: Int, token: String, pid: Int32) { self.port = port; self.token = token; self.pid = pid }

    /// `CIVILSTUDIO_AGENT_INFO` names another file (tests and headless runs use it, so they never touch the app's own).
    public static var fileURL: URL {
        if let custom = ProcessInfo.processInfo.environment["CIVILSTUDIO_AGENT_INFO"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support.appendingPathComponent("Civil Studio Desktop/agent-connector.json")
    }

    public static func read() -> AgentConnectorInfo? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(AgentConnectorInfo.self, from: data)
    }

    /// Written so only this user can read it: the token is what lets a program on this Mac edit the drawing.
    public func write() throws {
        let url = AgentConnectorInfo.fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func remove() { try? FileManager.default.removeItem(at: fileURL) }

    public var url: URL { URL(string: "http://127.0.0.1:\(port)/mcp")! }
}

/// The bridge a client starts as a process: it passes each message to the running app's connector and the
/// answer back. The tool list is answered here when the app is not running, so the client still sees what
/// the connector does; a tool call then says how to get the app going.
public enum MCPBridge {
    public static let offline = "Civil Studio Desktop is not running, or its Agent Connector is off. Open the drawing in Civil Studio Desktop, turn the connector on (Civil ▸ Agent Connector…), then try again."

    public static func run() {
        let fallback = MCPServer(name: "civil-studio", version: AgentToolbox.version, instructions: AgentToolbox.instructions, tools: AgentToolbox.tools(host: OfflineHost()))
        MCPStdio.run { body in
            if let info = AgentConnectorInfo.read(), let reply = post(body, to: info) { return reply.isEmpty ? nil : reply }
            return fallback.handle(body)
        }
    }

    /// Posts a message to the app. Nil when the app cannot be reached; empty data when it had nothing to say.
    static func post(_ body: Data, to info: AgentConnectorInfo) -> Data? {
        var request = URLRequest(url: info.url, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(info.token)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        var reply: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) { reply = data ?? Data() }
            done.signal()
        }.resume()
        done.wait()
        return reply
    }

    /// The host behind the tool list when the app is away: every call says the app is needed.
    final class OfflineHost: AgentHost {
        var project: Project { Project(name: "") }
        var drawingURL: URL? { nil }
        var isAvailable: Bool { false }
        func mutate(_ action: String, _ change: (inout Project) -> Void) {}
    }
}
