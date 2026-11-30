import XCTest
@testable import ArlandaIPC

final class WorkspacePersistenceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("arlanda-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testWorkspaceSnapshotRoundTrip() throws {
        let stateFile = tempDir.appendingPathComponent("Arlanda/sessions.json")

        let snapshot = WorkspaceSnapshot(
            focusedSessionID: "sess-2",
            zoomScale: 1.2,
            sessions: [
                PersistedTerminalSession(
                    id: "sess-1",
                    title: "iOS App",
                    hasCustomTitle: true,
                    cwd: "/Users/test/My Drive/Code/iOSApp",
                    initialCommand: nil,
                    resumableAgent: PersistedAgentSession(
                        agentName: "Claude",
                        sessionId: "075453f6-0383-4d92-90c1-aa59d7c63b9a",
                        resumeCommand: "claude --resume '075453f6-0383-4d92-90c1-aa59d7c63b9a'"
                    )
                ),
                PersistedTerminalSession(
                    id: "sess-2",
                    title: "Backend",
                    hasCustomTitle: false,
                    cwd: "/Users/test/Projects/backend",
                    initialCommand: "npm run dev",
                    resumableAgent: nil
                ),
            ]
        )

        try WorkspacePersistence.save(snapshot, to: stateFile)
        let loaded = WorkspacePersistence.load(from: stateFile)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.focusedSessionID, "sess-2")
        XCTAssertEqual(loaded?.zoomScale, 1.2)
        XCTAssertEqual(loaded?.sessions, snapshot.sessions)
    }

    func testResolveClaudeSessionIDFromPIDFile() throws {
        let claudeHome = tempDir.appendingPathComponent(".claude", isDirectory: true)
        let sessionsDir = claudeHome.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)

        let pidFile = sessionsDir.appendingPathComponent("42424.json")
        try #"{"pid": 42424, "sessionId": "abc-123-def", "cwd": "/tmp/demo"}"#
            .write(to: pidFile, atomically: true, encoding: .utf8)

        let agent = DetectedAgent(pid: 42424, name: "Claude", arguments: ["claude"], cwd: "/tmp/demo")
        let resolved = ClaudeSessionResolver.resolve(
            agent: agent,
            fallbackCwd: "/tmp/demo",
            claudeDir: claudeHome
        )
        XCTAssertEqual(resolved.sessionId, "abc-123-def")
        XCTAssertEqual(resolved.resumeCommand, "claude --resume 'abc-123-def'")
    }

    func testExtractClaudeSessionIDFromArguments() {
        XCTAssertEqual(
            ClaudeSessionResolver.extractSessionID(fromArguments: ["claude", "--resume", "sess-111"]),
            "sess-111"
        )
        XCTAssertEqual(
            ClaudeSessionResolver.extractSessionID(fromArguments: ["claude", "-r", "sess-222"]),
            "sess-222"
        )
        XCTAssertEqual(
            ClaudeSessionResolver.extractSessionID(fromArguments: ["claude", "--session-id=sess-333"]),
            "sess-333"
        )
        XCTAssertNil(
            ClaudeSessionResolver.extractSessionID(fromArguments: ["claude", "--continue"])
        )
    }

    func testProjectDirectoryEncodingAndMostRecentJSONL() throws {
        let cwd = "/Users/test/My Drive/Code/Android_App"
        XCTAssertEqual(
            ClaudeSessionResolver.encodeProjectDirectoryName(for: cwd),
            "-Users-test-My-Drive-Code-Android-App"
        )

        let claudeHome = tempDir.appendingPathComponent(".claude", isDirectory: true)
        let projectDir = claudeHome
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(ClaudeSessionResolver.encodeProjectDirectoryName(for: cwd), isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let older = projectDir.appendingPathComponent("11111111-1111-1111-1111-111111111111.jsonl")
        let newer = projectDir.appendingPathComponent("22222222-2222-2222-2222-222222222222.jsonl")
        try "{}".write(to: older, atomically: true, encoding: .utf8)
        try "{}".write(to: newer, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -60)],
            ofItemAtPath: older.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: newer.path
        )

        let resolved = ClaudeSessionResolver.findLatestProjectSessionID(cwd: cwd, claudeDir: claudeHome)
        XCTAssertEqual(resolved, "22222222-2222-2222-2222-222222222222")

        // Excluding the newest returns the second-newest for multi-terminal disambiguation
        let second = ClaudeSessionResolver.findLatestProjectSessionID(
            cwd: cwd,
            claudeDir: claudeHome,
            excluding: ["22222222-2222-2222-2222-222222222222"]
        )
        XCTAssertEqual(second, "11111111-1111-1111-1111-111111111111")
    }

    func testBuildResumeShellCommand() {
        let withID = ClaudeSessionResolver.buildResumeShellCommand(
            for: PersistedAgentSession(
                agentName: "Claude",
                sessionId: "075453f6-0383-4d92-90c1-aa59d7c63b9a",
                resumeCommand: ClaudeSessionResolver.buildResumeCommand(sessionId: "075453f6-0383-4d92-90c1-aa59d7c63b9a")
            ),
            shell: "/bin/zsh"
        )
        XCTAssertEqual(withID, "claude --resume '075453f6-0383-4d92-90c1-aa59d7c63b9a'; exec '/bin/zsh' -l")

        let fallback = ClaudeSessionResolver.buildResumeShellCommand(
            for: PersistedAgentSession(
                agentName: "Claude",
                sessionId: nil,
                resumeCommand: ClaudeSessionResolver.buildResumeCommand(sessionId: nil)
            ),
            shell: "/bin/zsh"
        )
        XCTAssertEqual(fallback, "claude --continue; exec '/bin/zsh' -l")
    }
}
