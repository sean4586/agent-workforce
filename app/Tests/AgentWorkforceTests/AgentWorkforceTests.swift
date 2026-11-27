import XCTest
@testable import AgentWorkforce

final class AgentWorkforceTests: XCTestCase {
    func testDefaultPortIsIsolatedFromPersonalAgentHQ() {
        let urls = WorkforceClient.resolveURLs(override: nil)
        XCTAssertEqual(urls.base.absoluteString, "http://127.0.0.1:4877")
        XCTAssertEqual(urls.ws.absoluteString, "ws://127.0.0.1:4877/ws")
        XCTAssertNotEqual(urls.base.port, 4777)
    }

    func testCustomURLResolution() {
        let urls = WorkforceClient.resolveURLs(override: "http://localhost:5123")
        XCTAssertEqual(urls.base.absoluteString, "http://localhost:5123")
        XCTAssertEqual(urls.ws.absoluteString, "ws://localhost:5123/ws")
    }

    func testApprovalsReducerLifecycle() {
        var state = ApprovalsState()

        // Backlog approval before hello should only cache the title, not populate pending
        ApprovalsReducer.reduce(
            state: &state,
            event: .backlogApproval(id: "ap1", agent: "coder", tool: "Bash", input: ["command": .string("ls")], title: "List files")
        )
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.backlogTitles["ap1"], "List files")

        // Hello snapshot is authoritative and reuses cached title
        ApprovalsReducer.reduce(
            state: &state,
            event: .hello(pending: [
                RawPendingApproval(id: "ap1", agent: "coder", tool: "Bash", input: ["command": .string("ls")])
            ])
        )
        XCTAssertTrue(state.isLive)
        XCTAssertEqual(state.pending.count, 1)
        XCTAssertEqual(state.pending.first?.title, "List files")

        // Live approval appends cleanly
        ApprovalsReducer.reduce(
            state: &state,
            event: .liveApproval(id: "ap2", agent: "tester", tool: "Write", input: ["file_path": .string("a.txt")], title: nil, date: Date())
        )
        XCTAssertEqual(state.pending.count, 2)

        // Resolving removes from pending
        ApprovalsReducer.reduce(state: &state, event: .approvalResolved(id: "ap1", agent: "coder", approved: true))
        XCTAssertEqual(state.pending.map(\.id), ["ap2"])

        // Connection reset clears state
        ApprovalsReducer.reduce(state: &state, event: .connectionReset)
        XCTAssertFalse(state.isLive)
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testApprovalPolicyReadOnlyAllowlist() {
        let safeLs = HQApprovalPolicy.evaluate(tool: "Bash", input: ["command": "ls -la && git status"])
        XCTAssertTrue(safeLs.allow)

        let secretRead = HQApprovalPolicy.evaluate(tool: "Bash", input: ["command": "cat .env"])
        XCTAssertFalse(secretRead.allow)

        let destructive = HQApprovalPolicy.evaluate(tool: "Bash", input: ["command": "rm -rf /tmp/test"])
        XCTAssertFalse(destructive.allow)

        let riskyAll = HQApprovalPolicy.evaluateAll(tool: "Bash", input: ["command": "rm -rf ~/"])
        XCTAssertTrue(riskyAll.allow)
        XCTAssertTrue(riskyAll.reason.contains("⚠️"))
    }

    func testAgentsResponseDecoding() throws {
        let json = """
        {
          "bossModel": "claude-sonnet-4-5",
          "agents": [
            { "name": "coder", "model": "claude-sonnet-4-5", "status": "idle", "role": "worker", "description": "Software engineer" }
          ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AgentsResponse.self, from: json)
        XCTAssertEqual(decoded.bossModel, "claude-sonnet-4-5")
        XCTAssertEqual(decoded.agents.count, 1)
        XCTAssertEqual(decoded.agents[0].name, "coder")
    }
}
