import Foundation

public enum JournalError: Error, Equatable, Sendable {
    case unknownEntry(UUID, Int)
    case writeFailed(String)
}

/// Append-only JSONL journal. Updates are new lines; on read, the last one wins.
public final class Journal: Journaling, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    public func begin(runID: UUID, entries: [JournalEntry]) throws {
        try append(entries)
    }

    public func settle(runID: UUID, seq: Int, state: EntryState, trashPath: URL?) throws {
        lock.lock()
        defer { lock.unlock() }

        guard var entry = try folded().first(where: { $0.runID == runID && $0.seq == seq }) else {
            throw JournalError.unknownEntry(runID, seq)
        }
        entry.state = state
        if let trashPath { entry.trashPath = trashPath.path }
        try appendLocked([entry])
    }

    public func reconcile(now: Date) throws -> [JournalEntry] {
        let foldedEntries = try folded()
        var reconciled: [JournalEntry] = []

        for var entry in foldedEntries {
            if entry.state == .pending {
                let exists = FileManager.default.fileExists(atPath: entry.sourcePath)
                entry.state = exists ? .aborted : .uncertain
                try append([entry])
            }
            reconciled.append(entry)
        }
        return reconciled
    }

    public func runs() throws -> [CleanRun] {
        let damaged = try damagedLineCount()
        let grouped = Dictionary(grouping: try folded(), by: \.runID)
        return grouped.map { runID, entries in
            let sorted = entries.sorted { $0.seq < $1.seq }
            return CleanRun(
                runID: runID,
                startedAt: sorted.first?.createdAt ?? Date(timeIntervalSince1970: 0),
                mode: sorted.first?.mode ?? .trash,
                entries: sorted,
                damagedLines: damaged
            )
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    public func entries(runID: UUID) throws -> [JournalEntry] {
        try folded().filter { $0.runID == runID }.sorted { $0.seq < $1.seq }
    }

    public func prune(keepRuns: Int, olderThan: TimeInterval, now: Date) throws {
        lock.lock()
        defer { lock.unlock() }

        let cutoff = now.addingTimeInterval(-olderThan)
        var kept = Set<UUID>()
        for run in try runs().prefix(keepRuns) where run.startedAt > cutoff {
            kept.insert(run.runID)
        }

        let survivors = try folded().filter { kept.contains($0.runID) }
        try rewrite(survivors)
    }

    // MARK: - File

    private func append(_ entries: [JournalEntry]) throws {
        lock.lock()
        defer { lock.unlock() }
        try appendLocked(entries)
    }

    private func appendLocked(_ entries: [JournalEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var data = Data()
        for entry in entries {
            guard let line = try? encoder.encode(entry) else {
                throw JournalError.writeFailed("could not encode entry")
            }
            data.append(line)
            data.append(0x0A)
        }

        guard let handle = try? FileHandle(forWritingTo: url) else {
            throw JournalError.writeFailed("journal unavailable: \(url.path)")
        }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            throw JournalError.writeFailed(error.localizedDescription)
        }
    }

    private func rewrite(_ entries: [JournalEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var data = Data()
        for entry in entries {
            data.append(try encoder.encode(entry))
            data.append(0x0A)
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw JournalError.writeFailed(error.localizedDescription)
        }
    }

    private func rawLines() throws -> [String] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return content.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// Folded entries: the last line for each (runID, seq) pair.
    private func folded() throws -> [JournalEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var latest: [String: JournalEntry] = [:]
        for line in try rawLines() {
            guard let data = line.data(using: .utf8),
                  let entry = try? decoder.decode(JournalEntry.self, from: data) else { continue }
            latest["\(entry.runID.uuidString)#\(entry.seq)"] = entry
        }
        return latest.values.sorted { ($0.runID.uuidString, $0.seq) < ($1.runID.uuidString, $1.seq) }
    }

    private func damagedLineCount() throws -> Int {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var damaged = 0
        for line in try rawLines() {
            guard let data = line.data(using: .utf8) else { damaged += 1; continue }
            if (try? decoder.decode(JournalEntry.self, from: data)) == nil { damaged += 1 }
        }
        return damaged
    }
}
