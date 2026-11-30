import Foundation
import Observation
import SweepCore

@MainActor
@Observable
final class DiskModel {
    enum State: Equatable {
        case idle
        case scanning
        case loaded
        case failed(String)
    }

    let scanner: any DiskLevelScanning
    let cleanup: SpaceCleanupModel
    let home: URL

    var root: URL
    var current: URL
    private(set) var entries: [DiskEntry] = []
    private(set) var state: State = .idle
    private(set) var progress: (currentPath: String?, processed: Int)?
    var selection: Set<String> = []

    private var cache: [URL: [DiskEntry]] = [:]
    private var scanTask: Task<Void, Never>?
    private var cancellation: DiskCancellationFlag?

    init(
        root: URL,
        scanner: any DiskLevelScanning,
        cleanup: SpaceCleanupModel,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.root = root
        self.current = root
        self.scanner = scanner
        self.cleanup = cleanup
        self.home = home
    }

    var currentPath: String { current.path }

    var selectedEntries: [DiskEntry] {
        entries.filter { selection.contains($0.id) }
    }

    var canCleanSelection: Bool {
        let selected = selectedEntries
        return !selected.isEmpty
            && selected.allSatisfy { !$0.isDirectory }
            && selected.allSatisfy {
                PathUtils.isInside($0.url.path, home.path)
            }
    }

    var isSelectionOutsideHome: Bool {
        selectedEntries.contains { !PathUtils.isInside($0.url.path, home.path) }
    }

    func start() {
        guard state == .idle else { return }
        scan(root: root)
    }

    func scan(root: URL) {
        cancel()
        self.root = root
        self.current = root
        entries = []
        selection = []
        cache = [:]
        scanCurrent(clear: true)
    }

    func scanCurrent(clear: Bool = false) {
        cancel()
        if clear {
            entries = []
            selection = []
        }
        state = .scanning
        progress = (nil, 0)

        let flag = DiskCancellationFlag()
        cancellation = flag
        let directory = current
        let scanner = scanner

        scanTask = Task { [weak self] in
            do {
                for try await event in scanner.scanLevel(
                    at: directory,
                    isCancelled: { flag.isCancelled }) {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case .progress(let path, let processed):
                        self.progress = (path, processed)
                    case .cancelled:
                        self.finishCancelled()
                        return
                    case .finished(let entries):
                        self.entries = entries
                        self.cache[directory] = entries
                        self.state = .loaded
                        self.progress = nil
                        self.scanTask = nil
                        self.cancellation = nil
                        return
                    }
                }
            } catch {
                guard let self else { return }
                self.state = .failed(String(describing: error))
                self.progress = nil
                self.scanTask = nil
                self.cancellation = nil
            }
        }
    }

    func navigate(to url: URL) {
        guard PathUtils.isInside(url.path, root.path) else { return }
        current = url
        selection = []
        scanCurrent(clear: true)
    }

    func drill(into entry: DiskEntry) {
        guard entry.isDirectory else { return }
        current = entry.url
        selection = []
        scanCurrent(clear: true)
    }

    func back() {
        guard PathUtils.normalize(current.path) != PathUtils.normalize(root.path) else {
            return
        }
        let parent = current.deletingLastPathComponent()
        guard PathUtils.isInside(parent.path, root.path) else { return }
        current = parent
        selection = []
        scanCurrent(clear: true)
    }

    func refresh() {
        cache[current] = nil
        scanCurrent()
    }

    func cancel() {
        cancellation?.cancel()
        scanTask?.cancel()
        scanTask = nil
        cancellation = nil
        if state == .scanning {
            state = entries.isEmpty ? .idle : .loaded
            progress = nil
        }
    }

    func cleanupItems() -> [SpaceCleanItem] {
        guard canCleanSelection else { return [] }
        return selectedEntries.map { entry in
            SpaceCleanItem(
                url: entry.url,
                isDirectory: entry.isDirectory,
                allocatedBytes: entry.allocatedBytes,
                fileCount: entry.fileCount,
                newestMTime: entry.newestMTime,
                identity: entry.identity,
                context: .explorerFile)
        }
    }

    private func finishCancelled() {
        state = entries.isEmpty ? .idle : .loaded
        progress = nil
        scanTask = nil
        cancellation = nil
    }
}

private final class DiskCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
