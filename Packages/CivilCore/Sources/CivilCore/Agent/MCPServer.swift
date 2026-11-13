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

/// One thing an agent can do: its name, what it is for, the arguments it takes (a JSON Schema), and the work.
public struct AgentTool {
    public var name: String
    public var title: String
    public var description: String
    public var inputSchema: JSONValue
    /// True when the tool only reads the drawing or a file.
    public var readOnly: Bool
    public var handler: (JSONValue) throws -> AgentToolResult

    public init(name: String, title: String, description: String, inputSchema: JSONValue, readOnly: Bool, handler: @escaping (JSONValue) throws -> AgentToolResult) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
        self.handler = handler
    }

    var listing: JSONValue {
        ["name": .string(name), "title": .string(title), "description": .string(description), "inputSchema": inputSchema,
         "annotations": ["title": .string(title), "readOnlyHint": .bool(readOnly), "destructiveHint": .bool(!readOnly), "openWorldHint": false]]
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

    /// Answers one message (or a batch). Nil when nothing is owed: a notification, or a reply to a request this server never made.
    public func handle(_ body: Data) -> Data? {
        guard let message = JSONValue(data: body) else { return MCPServer.failure(id: .null, code: -32700, "The message is not JSON.").data }
        if let batch = message.array {
            let replies = batch.compactMap { respond(to: $0) }
            return replies.isEmpty ? nil : JSONValue.array(replies).data
        }
        return respond(to: message)?.data
    }

    static func failure(id: JSONValue, code: Int, _ message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    private func respond(to message: JSONValue) -> JSONValue? {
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
            var outcome: AgentToolResult
            do { outcome = try tool.handler(arguments) }
            catch let e as AgentToolError { outcome = AgentToolResult(e.description, isError: true) }
            catch { outcome = AgentToolResult("\(error)", isError: true) }
            onCall?(toolName, arguments, outcome)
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
