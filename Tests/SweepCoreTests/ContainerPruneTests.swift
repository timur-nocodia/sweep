import Foundation
import Testing
@testable import SweepCore

@Suite("Container prune")
struct ContainerPruneTests {
    private final class FakeProcess: ProcessRunning, @unchecked Sendable {
        var calls: [(URL, [String], TimeInterval)] = []
        func run(executable: URL, arguments: [String], timeout: TimeInterval) async -> ProcessResult {
            calls.append((executable, arguments, timeout))
            return ProcessResult(exitCode: 0, stdout: "deleted", stderr: "", timedOut: false)
        }
    }

    private final class FakeLocator: ExecutableLocating, @unchecked Sendable {
        var tools: [String: URL] = [:]
        func locate(_ name: String) -> URL? { tools[name] }
    }

    @Test("Docker prune uses only system prune --force")
    func dockerFixedArguments() async {
        let process = FakeProcess()
        let locator = FakeLocator()
        locator.tools["docker"] = URL(fileURLWithPath: "/usr/local/bin/docker")
        let runner = SystemContainerPruneRunner(process: process, executables: locator)
        let target = PruneTarget(
            runtime: .docker, context: "desktop-linux",
            endpoint: "/Users/test/.docker/run/docker.sock",
            operatingSystem: "Docker Desktop 4.38")
        let result = await runner.prune(.docker, target: target)
        #expect(result.exitCode == 0)
        #expect(process.calls.count == 1)
        #expect(process.calls[0].1 == [
            "--context", "desktop-linux", "system", "prune", "--force",
        ])
        #expect(!process.calls[0].1.contains("--volumes"))
        #expect(!process.calls[0].1.contains("-a"))
        #expect(process.calls[0].2 == 120)
    }

    @Test("Colima and OrbStack do not run prune")
    func unsupportedRuntime() async {
        let process = FakeProcess()
        let locator = FakeLocator()
        locator.tools["docker"] = URL(fileURLWithPath: "/usr/local/bin/docker")
        let runner = SystemContainerPruneRunner(process: process, executables: locator)
        let target = PruneTarget(
            runtime: .colima, context: nil, endpoint: nil, operatingSystem: nil)
        let result = await runner.prune(.colima, target: target)
        #expect(result.error == "unsupportedRuntime")
        #expect(process.calls.isEmpty)
    }

    @Test("prune does not run without CLI")
    func missingCLI() async {
        let process = FakeProcess()
        let locator = FakeLocator()
        let runner = SystemContainerPruneRunner(process: process, executables: locator)
        let target = PruneTarget(
            runtime: .podman, context: nil, endpoint: nil, operatingSystem: nil)
        let result = await runner.prune(.podman, target: target)
        #expect(result.error == "cliMissing")
        #expect(process.calls.isEmpty)
    }
}
