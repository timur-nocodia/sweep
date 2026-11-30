import Foundation

public struct UndoService: Undoing {
    private let journal: any Journaling

    public init(journal: any Journaling) {
        self.journal = journal
    }

    public func undo(runID: UUID) async -> UndoReport {
        var restored: [URL] = []
        var conflicts: [URL] = []
        var missing: [URL] = []
        var permanent: [URL] = []
        var uncertain: [URL] = []
        var damaged = 0

        do {
            guard let run = try journal.runs().first(where: { $0.runID == runID }) else {
                return UndoReport(
                    runID: runID, restored: [], conflicts: [], missingInTrash: [],
                    permanent: [], uncertain: [], damagedLines: 0)
            }
            damaged = run.damagedLines
            guard damaged == 0 else {
                return UndoReport(
                    runID: runID, restored: [], conflicts: [], missingInTrash: [],
                    permanent: [], uncertain: [], damagedLines: damaged)
            }

            for entry in run.entries {
                let source = URL(fileURLWithPath: entry.sourcePath)

                switch entry.state {
                case .completed:
                    if run.mode == .permanent {
                        permanent.append(source)
                        continue
                    }
                    guard let trashPath = entry.trashPath else {
                        uncertain.append(source)
                        continue
                    }
                    let trashed = URL(fileURLWithPath: trashPath)
                    guard FileManager.default.fileExists(atPath: trashed.path) else {
                        missing.append(source)
                        continue
                    }
                    if FileManager.default.fileExists(atPath: source.path) {
                        conflicts.append(source)
                        continue
                    }
                    if let identity = identity(of: trashed), identity != entry.identity {
                        conflicts.append(source)
                        continue
                    }
                    do {
                        try FileManager.default.createDirectory(
                            at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: trashed, to: source)
                        restored.append(source)
                    } catch {
                        conflicts.append(source)
                    }

                case .pending, .uncertain:
                    uncertain.append(source)
                case .partiallyDeleted:
                    permanent.append(source)
                case .failed, .aborted:
                    continue
                }
            }
        } catch {
            damaged = max(damaged, 1)
        }

        return UndoReport(
            runID: runID, restored: restored.sorted { $0.path < $1.path },
            conflicts: conflicts.sorted { $0.path < $1.path },
            missingInTrash: missing.sorted { $0.path < $1.path },
            permanent: permanent.sorted { $0.path < $1.path },
            uncertain: uncertain.sorted { $0.path < $1.path },
            damagedLines: damaged)
    }

    private func identity(of url: URL) -> ItemIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return ItemIdentity(
            device: UInt64(info.st_dev),
            inode: UInt64(info.st_ino),
            mode: UInt32(info.st_mode)
        )
    }
}
