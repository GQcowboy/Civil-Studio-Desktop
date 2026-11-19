import SwiftUI
import AppKit

/// Agent Connector: turns the connector on and off, shows how to point Claude
/// at it, and lists what agents have done to the drawing.
struct AgentConnectorSheet: View {
    @ObservedObject var connector: AgentConnector
    @Environment(\.closeDialog) private var dismiss

    private var isOn: Bool { connector.status != .off }
    /// The program a client starts as the bridge: this app's own binary (a headless capture shows the installed one).
    private var bridge: String {
        let installed = "/Applications/Civil Studio Desktop.app/Contents/MacOS/CivilStudioDesktop"
        return ProcessInfo.processInfo.environment["CIVILSTUDIO_SNAPSHOT"] != nil ? installed : (Bundle.main.executablePath ?? installed)
    }

    private var desktopConfig: String {
        """
        {
          "mcpServers": {
            "civil-studio": {
              "command": "\(bridge)",
              "args": ["--agent-bridge"]
            }
          }
        }
        """
    }
    private var codeCommand: String { "claude mcp add --scope user civil-studio -- \"\(bridge)\" --agent-bridge" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Agent Connector").font(.headline)
                Text("let an AI agent work on the open drawing").foregroundStyle(.secondary)
                Spacer()
            }
            Toggle("Let agents on this Mac work on the drawing that is open", isOn: Binding(get: { isOn }, set: { connector.setEnabled($0) }))
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(statusText).font(.callout)
            }
            Text("An agent can read a plan PDF (its text and linework, with positions), place it, and build points, surfaces and pipe networks from it; it can also type on the command line and look at the plan view. Every change is one step in Edit ▸ Undo. Only programs on this Mac that hold the connector's token can call it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            GroupBox("Connect Claude") {
                VStack(alignment: .leading, spacing: 8) {
                    snippet("Claude Desktop: Settings ▸ Developer ▸ Edit Config, add this server, then restart Claude.", desktopConfig)
                    snippet("Claude Code: run this once in Terminal.", codeCommand)
                    Text("Then ask, for example: “Read /path/to/grading-plan.pdf, place it by its control points, and build the existing ground surface and the storm network from it.”")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
            }

            GroupBox("What agents have done") {
                if connector.activity.isEmpty {
                    Text(isOn ? "Nothing yet. Calls show here as an agent makes them." : "The connector is off.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollViewReader { proxy in
                        List(connector.activity) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.time.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                                Image(systemName: entry.failed ? "exclamationmark.triangle.fill" : (entry.changed ? "pencil" : "eye"))
                                    .foregroundStyle(entry.failed ? Color.orange : Color.secondary).frame(width: 16)
                                Text(entry.tool).font(.callout.monospaced()).frame(width: 170, alignment: .leading)
                                Text(entry.summary).font(.caption).foregroundStyle(entry.failed ? Color.orange : Color.primary).lineLimit(2)
                            }
                            .id(entry.id)
                        }
                        .frame(minHeight: 150)
                        .onAppear { if let last = connector.activity.last { proxy.scrollTo(last.id) } }
                        .onChange(of: connector.activity.count) { _, _ in if let last = connector.activity.last { proxy.scrollTo(last.id) } }
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 800, height: 720)
    }

    private var statusColor: Color {
        switch connector.status {
        case .listening: return .green
        case .starting: return .yellow
        case .failed: return .red
        case .off: return .gray
        }
    }

    private var statusText: String {
        switch connector.status {
        case .off: return "Off: nothing is listening."
        case .starting: return "Starting…"
        case .listening(let port): return "On: listening on this Mac only (127.0.0.1, port \(port))."
        case .failed(let why): return "Could not start: \(why)"
        }
    }

    private func snippet(_ caption: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption).font(.callout)
            HStack(alignment: .top) {
                Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            }
        }
    }
}
