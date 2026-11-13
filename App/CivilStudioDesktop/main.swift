import Foundation
import CivilCore

// Started with --agent-bridge, the program is not the app but the bridge an AI
// client runs as a process: it passes the client's calls to the running app's
// Agent Connector and the answers back, over standard input and output.
if CommandLine.arguments.contains("--agent-bridge") {
    MCPBridge.run()
    exit(0)
}
CivilStudioApp.main()
