import XCTest
@testable import afm

final class ConfigTests: XCTestCase {

    func testDefaultConfig() {
        let config = Config()
        XCTAssertEqual(config.systemPrompt, "You are a helpful assistant.")
        XCTAssertNil(config.callMeByName)
        XCTAssertEqual(config.greeting, "Hi, {name}! What's up?")
        XCTAssertEqual(config.model, "default")
        XCTAssertEqual(config.temperature, 0.7)
        XCTAssertEqual(config.maxResponseTokens, 1024)
        XCTAssertTrue(config.guardrails)
        XCTAssertTrue(config.streamOutput)
        XCTAssertEqual(config.promptSymbol, "❯")
        XCTAssertTrue(config.thinkingIndicator)
        XCTAssertEqual(config.contextWindowStrategy, "sliding")
        XCTAssertEqual(config.contextWindowMaxTurns, 20)
        XCTAssertTrue(config.saveSessions)
        XCTAssertEqual(config.tools, [])
    }

    func testConfigDecodesFromJSON() throws {
        let json = """
        {
            "system_prompt": "You are a pirate.",
            "call_me_by_name": "Captain",
            "temperature": 0.5,
            "max_response_tokens": 512,
            "guardrails": false,
            "stream_output": false,
            "prompt_symbol": ">",
            "thinking_indicator": false,
            "context_window_strategy": "truncate",
            "context_window_max_turns": 10,
            "save_sessions": false,
            "tools": ["shell"]
        }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(Config.self, from: json)
        XCTAssertEqual(config.systemPrompt, "You are a pirate.")
        XCTAssertEqual(config.callMeByName, "Captain")
        XCTAssertEqual(config.temperature, 0.5)
        XCTAssertEqual(config.maxResponseTokens, 512)
        XCTAssertFalse(config.guardrails)
        XCTAssertFalse(config.streamOutput)
        XCTAssertEqual(config.promptSymbol, ">")
        XCTAssertFalse(config.thinkingIndicator)
        XCTAssertEqual(config.contextWindowStrategy, "truncate")
        XCTAssertEqual(config.contextWindowMaxTurns, 10)
        XCTAssertFalse(config.saveSessions)
        XCTAssertEqual(config.tools, ["shell"])
    }

    func testConfigPartialJSONUsesDefaults() throws {
        let json = """
        { "system_prompt": "Be concise." }
        """.data(using: .utf8)!

        let config = try JSONDecoder().decode(Config.self, from: json)
        XCTAssertEqual(config.systemPrompt, "Be concise.")
        XCTAssertEqual(config.temperature, 0.7)  // default
        XCTAssertEqual(config.promptSymbol, "❯") // default
    }

    func testExpandTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let result = expandTilde("~/foo/bar")
        XCTAssertEqual(result, home + "/foo/bar")
    }

    func testExpandTildeNoOp() {
        let result = expandTilde("/absolute/path")
        XCTAssertEqual(result, "/absolute/path")
    }

    func testLoadConfigMissingFileReturnsDefaults() {
        let config = loadConfig(path: "/nonexistent/path/config.json")
        XCTAssertEqual(config.systemPrompt, "You are a helpful assistant.")
    }

    func testLoadConfigFromTempFile() throws {
        let json = """
        { "system_prompt": "Test prompt.", "temperature": 0.3 }
        """
        let tempDir = FileManager.default.temporaryDirectory
        let tempFile = tempDir.appendingPathComponent("test_config_\(UUID().uuidString).json")
        try json.data(using: .utf8)!.write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let config = loadConfig(path: tempFile.path)
        XCTAssertEqual(config.systemPrompt, "Test prompt.")
        XCTAssertEqual(config.temperature, 0.3)
    }

    func testLoadConfigMalformedJSONReturnsDefaults() throws {
        let json = "{ invalid json }"
        let tempDir = FileManager.default.temporaryDirectory
        let tempFile = tempDir.appendingPathComponent("bad_config_\(UUID().uuidString).json")
        try json.data(using: .utf8)!.write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let config = loadConfig(path: tempFile.path)
        XCTAssertEqual(config.systemPrompt, "You are a helpful assistant.")
    }
}
