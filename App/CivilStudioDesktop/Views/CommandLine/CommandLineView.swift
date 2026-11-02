import SwiftUI
import CivilCore

/// The AutoCAD command line: scrolling history, the current prompt with its
/// clickable options, and the input field with command-name autocomplete.
struct CommandLineView: View {
    @ObservedObject var engine: CommandEngine
    @ObservedObject var viewState: ViewState
    @State private var expanded = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            historyView
                .frame(height: expanded ? 180 : 54)
            Divider()
            HStack(spacing: 6) {
                Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.down" : "chevron.up") }
                    .buttonStyle(.borderless).help("Expand command history")
                promptView
                TextField("", text: $engine.inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($focused)
                    .onSubmit { engine.submit() }
                    .onExitCommand { engine.cancel() }
                    .frame(minWidth: 120)
                if !completions.isEmpty, engine.currentPrompt == nil {
                    HStack(spacing: 4) {
                        ForEach(completions, id: \.self) { c in
                            Button(c) { engine.inputText = c; engine.submit() }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }.font(.system(size: 11, design: .monospaced))
                }
                Spacer(minLength: 0)
                if engine.isActive {
                    Button("Esc") { engine.cancel() }.controlSize(.mini)
                }
                Menu {
                    ForEach(engine.recent, id: \.self) { name in Button(name) { engine.run(name) } }
                    if engine.recent.isEmpty { Text("No recent commands") }
                } label: { Image(systemName: "clock.arrow.circlepath") }
                .menuStyle(.borderlessButton).frame(width: 28).help("Recent commands")
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var completions: [String] { CommandEngine.completions(for: engine.inputText) }

    private var historyView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(engine.history) { line in
                        Text(line.text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(line.isEcho ? .secondary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 3)
            }
            .onChange(of: engine.history.count) { _, _ in
                if let last = engine.history.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onAppear { if let last = engine.history.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
    }

    @ViewBuilder private var promptView: some View {
        if let p = engine.currentPrompt {
            HStack(spacing: 3) {
                Text(p.message).font(.system(size: 12, design: .monospaced))
                if !p.options.isEmpty {
                    Text("[").foregroundStyle(.secondary)
                    ForEach(Array(p.options.enumerated()), id: \.offset) { i, o in
                        Button(o.label) { engine.inputText = o.keyword; engine.submit() }
                            .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                        if i < p.options.count - 1 { Text("/").foregroundStyle(.secondary) }
                    }
                    Text("]").foregroundStyle(.secondary)
                }
                if let d = p.defaultValue { Text("<\(d)>").foregroundStyle(.secondary) }
                Text(":")
            }
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)
        } else {
            Text("Command:").font(.system(size: 12, design: .monospaced))
        }
    }
}
