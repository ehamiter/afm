import XCTest
@testable import afm

final class ContextManagerTests: XCTestCase {

    func makeConfig(strategy: ContextWindowStrategy = .sliding, maxTurns: Int = 5) -> Config {
        var config = Config()
        config.contextWindowStrategy = strategy
        config.contextWindowMaxTurns = maxTurns
        return config
    }

    func testAppendTurns() async {
        let manager = ContextManager(config: makeConfig())
        await manager.append(role: .user, content: "Hello")
        await manager.append(role: .assistant, content: "Hi there")
        let turns = await manager.turns
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[0].role, .user)
        XCTAssertEqual(turns[1].content, "Hi there")
    }

    func testReset() async {
        let manager = ContextManager(config: makeConfig())
        await manager.append(role: .user, content: "Hello")
        await manager.reset()
        let turns = await manager.turns
        XCTAssertTrue(turns.isEmpty)
    }

    func testSlidingStrategyDropsOldestTurn() async throws {
        let config = makeConfig(strategy: .sliding)
        let manager = ContextManager(config: config)
        await manager.append(role: .user, content: "turn1")
        await manager.append(role: .assistant, content: "reply1")
        await manager.append(role: .user, content: "turn2")
#if os(macOS)
        let session = try AFMSession(config: config, isaTTY: false)
        let recovered = await manager.handleOverflow(session: session, config: config)
        XCTAssertTrue(recovered)
        let turns = await manager.turns
        XCTAssertEqual(turns[0].content, "reply1")
#endif
    }

    func testSlidingStrategyEnforcesMaxTurns() async {
        let manager = ContextManager(config: makeConfig(strategy: .sliding, maxTurns: 2))
        for i in 1...3 {
            await manager.append(role: .user, content: "turn\(i)")
            await manager.append(role: .assistant, content: "reply\(i)")
        }
        await manager.enforceTurnCap()
        let turns = await manager.turns
        // maxTurns * 2 = 4
        XCTAssertLessThanOrEqual(turns.count, 4)
    }

    func testTruncateStrategyDropsOldestTurn() async throws {
        let config = makeConfig(strategy: .truncate)
        let manager = ContextManager(config: config)
        await manager.append(role: .user, content: "first")
        await manager.append(role: .assistant, content: "second")
        await manager.append(role: .user, content: "third")
#if os(macOS)
        let session = try AFMSession(config: config, isaTTY: false)
        let recovered = await manager.handleOverflow(session: session, config: config)
        XCTAssertTrue(recovered)
        let turns = await manager.turns
        XCTAssertEqual(turns[0].content, "second")
#endif
    }

    func testErrorStrategyReturnsFalse() async throws {
        let config = makeConfig(strategy: .error)
        let manager = ContextManager(config: config)
        await manager.append(role: .user, content: "a")
        await manager.append(role: .assistant, content: "b")
        await manager.append(role: .user, content: "c")
#if os(macOS)
        let session = try AFMSession(config: config, isaTTY: false)
        let recovered = await manager.handleOverflow(session: session, config: config)
        XCTAssertFalse(recovered)
#endif
    }

    func testHandleOverflowWithTooFewTurnsReturnsFalse() async throws {
        let config = makeConfig(strategy: .sliding)
        let manager = ContextManager(config: config)
        await manager.append(role: .user, content: "only one")
#if os(macOS)
        let session = try AFMSession(config: config, isaTTY: false)
        let recovered = await manager.handleOverflow(session: session, config: config)
        XCTAssertFalse(recovered)
#endif
    }

    func testInitialTurnsPreserved() async {
        let initial = [
            Turn(role: .user, content: "past question"),
            Turn(role: .assistant, content: "past answer")
        ]
        let manager = ContextManager(config: makeConfig(), initialTurns: initial)
        let turns = await manager.turns
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns[0].content, "past question")
    }
}
