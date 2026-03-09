import Foundation

// MARK: - Turn model

enum TurnRole: String, Codable, Sendable {
    case user
    case assistant
}

struct Turn: Codable, Sendable {
    var role: TurnRole
    var content: String
}

// MARK: - Session record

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

// MARK: - History store

struct HistoryStore: Sendable {
    let sessionsDir: String

    init(sessionsDir: String) {
        self.sessionsDir = sessionsDir
    }

    private func sessionURL(id: String) -> URL {
        URL(fileURLWithPath: sessionsDir).appendingPathComponent(id + ".json")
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
            try data.write(to: sessionURL(id: record.id))
        } catch {
            fputs("Warning: Failed to save session: \(error.localizedDescription)\n", stderr)
        }
    }

    /// Delete a saved session by ID. Returns true on success.
    @discardableResult
    func delete(id: String) -> Bool {
        do {
            try FileManager.default.removeItem(at: sessionURL(id: id))
            return true
        } catch {
            fputs("Warning: Failed to delete session '\(id)': \(error.localizedDescription)\n", stderr)
            return false
        }
    }

    func listSessions() -> [SessionRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: sessionsDir) else {
            return []
        }
        let jsonFiles = files.filter { $0.hasSuffix(".json") }.sorted(by: >)
        var records: [SessionRecord] = []
        for file in jsonFiles {
            let url = URL(fileURLWithPath: sessionsDir).appendingPathComponent(file)
            if let data = try? Data(contentsOf: url),
               let record = try? JSONDecoder().decode(SessionRecord.self, from: data) {
                records.append(record)
            }
        }
        return records
    }

    func load(id: String) -> SessionRecord? {
        guard let data = try? Data(contentsOf: sessionURL(id: id)) else {
            return nil
        }
        return try? JSONDecoder().decode(SessionRecord.self, from: data)
    }

    func mostRecent() -> SessionRecord? {
        listSessions().first
    }
}

// MARK: - Session ID / timestamp helpers

/// Returns a (sessionID, createdAt) pair derived from the same Date instance,
/// eliminating the tiny timestamp skew from calling Date() twice.
func makeSessionInfo() -> (id: String, createdAt: String) {
    let now = Date()
    let idFormatter = ISO8601DateFormatter()
    idFormatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
    let id = idFormatter.string(from: now).replacingOccurrences(of: ":", with: "-")

    let atFormatter = ISO8601DateFormatter()
    atFormatter.formatOptions = [.withInternetDateTime]
    let createdAt = atFormatter.string(from: now)

    return (id, createdAt)
}

// Thin wrappers kept for any remaining call-sites.
func makeSessionID() -> String { makeSessionInfo().id }
func makeCreatedAt() -> String { makeSessionInfo().createdAt }

// MARK: - Shared session table printer

/// Prints a formatted table of sessions.
/// Used by both the REPL `/sessions` command and the `--list-sessions` CLI flag
/// so the logic lives in exactly one place.
func printSessionTable(_ records: [SessionRecord]) {
    if records.isEmpty {
        print("No saved sessions.")
        return
    }
    // Derive column widths from actual content so wide custom names don't overflow.
    let idWidth   = max(20, records.map { $0.id.count }.max()! + 2)
    let dateWidth = max(25, records.map { $0.createdAt.count }.max()! + 2)
    let header = String(format: "%-\(idWidth)s %-\(dateWidth)s %-5s %s",
                        "ID", "Date", "Turns", "First message")
    print(header)
    print(String(repeating: "-", count: header.count + 10))
    for record in records {
        let firstMsg  = record.turns.first(where: { $0.role == .user })?.content ?? ""
        let truncated = firstMsg.count > 40 ? String(firstMsg.prefix(37)) + "..." : firstMsg
        let turns     = record.turns.count
        print(String(format: "%-\(idWidth)s %-\(dateWidth)s %-5d %s",
                     record.id, record.createdAt, turns, truncated))
    }
}
