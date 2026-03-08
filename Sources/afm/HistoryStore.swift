import Foundation

struct Turn: Codable, Sendable {
    var role: String
    var content: String
}

struct SessionRecord: Codable, Sendable {
    var id: String
    var createdAt: String
    var systemPrompt: String
    var turns: [Turn]

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case systemPrompt = "system_prompt"
        case turns
    }
}

struct HistoryStore: Sendable {
    let sessionsDir: String

    init(sessionsDir: String) {
        self.sessionsDir = sessionsDir
    }

    func save(record: SessionRecord) {
        do {
            try FileManager.default.createDirectory(
                atPath: sessionsDir,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            let filePath = sessionsDir + record.id + ".json"
            try data.write(to: URL(fileURLWithPath: filePath))
        } catch {
            fputs("Warning: Failed to save session: \(error.localizedDescription)\n", stderr)
        }
    }

    func listSessions() -> [SessionRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: sessionsDir) else {
            return []
        }
        let jsonFiles = files.filter { $0.hasSuffix(".json") }.sorted(by: >)
        var records: [SessionRecord] = []
        for file in jsonFiles {
            let path = sessionsDir + file
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let record = try? JSONDecoder().decode(SessionRecord.self, from: data) {
                records.append(record)
            }
        }
        return records
    }

    func load(id: String) -> SessionRecord? {
        let path = sessionsDir + id + ".json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return nil
        }
        return try? JSONDecoder().decode(SessionRecord.self, from: data)
    }

    func mostRecent() -> SessionRecord? {
        listSessions().first
    }
}

func makeSessionID() -> String {
    let now = Date()
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
    let iso = formatter.string(from: now)
    // Replace colons in time portion with dashes for filename safety
    return iso.replacingOccurrences(of: ":", with: "-")
}

func makeCreatedAt() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: Date())
}
