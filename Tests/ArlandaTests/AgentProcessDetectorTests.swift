import XCTest
@testable import ArlandaIPC

final class AgentProcessDetectorTests: XCTestCase {
    func testDirectAgentBinaries() {
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(executablePath: "/opt/homebrew/bin/claude", arguments: ["claude"]),
            "Claude"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(executablePath: "/usr/local/bin/codex", arguments: ["codex", "--full-auto"]),
            "Codex"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(executablePath: "/opt/homebrew/bin/gemini", arguments: ["gemini"]),
            "Gemini"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(executablePath: "/usr/local/bin/opencode", arguments: ["opencode"]),
            "OpenCode"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(executablePath: "/Users/me/.local/bin/aider", arguments: ["aider"]),
            "Aider"
        )
    }

    func testRuntimeWrappedAgents() {
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(
                executablePath: "/opt/homebrew/bin/node",
                arguments: ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]
            ),
            "Claude"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(
                executablePath: "/opt/homebrew/bin/node",
                arguments: ["node", "/opt/homebrew/bin/codex", "--approval-mode", "suggest"]
            ),
            "Codex"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(
                executablePath: "/opt/homebrew/bin/npx",
                arguments: ["npx", "-y", "@google/gemini-cli@latest"]
            ),
            "Gemini"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(
                executablePath: "/usr/bin/python3",
                arguments: ["python3", "-m", "aider", "--model", "sonnet"]
            ),
            "Aider"
        )
        XCTAssertEqual(
            AgentProcessDetector.matchAgent(
                executablePath: "/usr/bin/env",
                arguments: ["env", "NODE_ENV=production", "claude"]
            ),
            "Claude"
        )
    }

    func testNonAgentProcessesDoNotMatch() {
        XCTAssertNil(
            AgentProcessDetector.matchAgent(executablePath: "/bin/zsh", arguments: ["-zsh"])
        )
        XCTAssertNil(
            AgentProcessDetector.matchAgent(executablePath: "/Users/me/.cache/gitstatus/gitstatusd-darwin-arm64", arguments: ["gitstatusd-darwin-arm64"])
        )
        XCTAssertNil(
            AgentProcessDetector.matchAgent(executablePath: "/usr/bin/vim", arguments: ["vim", "claude.md"])
        )
        XCTAssertNil(
            AgentProcessDetector.matchAgent(executablePath: "/usr/bin/grep", arguments: ["grep", "codex", "README.md"])
        )
        XCTAssertNil(
            AgentProcessDetector.matchAgent(executablePath: "/opt/homebrew/bin/node", arguments: ["node", "server.js"])
        )
    }
}
