import Foundation
import Testing
import SweepCore
@testable import SweepUI

private struct StubProbe: DirectoryProbing {
    let accesses: [String: DirectoryAccess]

    init(_ accesses: [String: DirectoryAccess]) {
        self.accesses = accesses
    }

    func access(to url: URL) -> DirectoryAccess {
        accesses[url.lastPathComponent] ?? .missing
    }
}

@Suite("Onboarding")
struct OnboardingTests {
    private func makeHome() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepOnboarding-\(UUID().uuidString)/home", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Safari must exist, otherwise the FDA probe skips it.
        try FileManager.default.createDirectory(
            at: base.appendingPathComponent("Library/Safari"), withIntermediateDirectories: true)
        return PathUtils.canonical(base)
    }

    @Test("folders: missing counts as access, denied does not")
    func folderAccess() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let checker = PermissionChecker(
            home: home,
            probe: StubProbe([
                "Downloads": .accessible,
                "Documents": .missing,
                "Desktop": .accessible,
                "Movies": .denied,
            ]))
        let status = await checker.requestFolderAccess()

        #expect(status.foldersChecked)
        #expect(status.folders[.downloads] == true)
        #expect(status.folders[.documents] == true)
        #expect(status.folders[.desktop] == true)
        #expect(status.folders[.movies] == false)
        #expect(!status.foldersGranted)
    }

    @Test("FDA: available exactly when the protected path is readable")
    func fullDiskAccess() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let granted = PermissionChecker(
            home: home, probe: StubProbe(["Safari": .accessible]))
        #expect(await granted.refreshFullDiskAccess())
        #expect(await granted.requestFolderAccess().fullDiskAccess)

        let denied = PermissionChecker(
            home: home, probe: StubProbe(["Safari": .denied]))
        #expect(!(await denied.refreshFullDiskAccess()))
        #expect(!(await denied.requestFolderAccess().fullDiskAccess))
    }
}
