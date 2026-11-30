import Foundation

public struct SystemExecutableLocator: ExecutableLocating {
    private let extra: [String]

    public init(extraPaths: [String] = []) {
        self.extra = extraPaths
    }

    public func locate(_ name: String) -> URL? {
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "~/.docker/bin"]
        for directory in paths + extra {
            let expanded = directory.hasPrefix("~/")
                ? FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(String(directory.dropFirst(2))).path
                : directory
            let url = URL(fileURLWithPath: expanded).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}

public struct SystemProcessRunner: ProcessRunning {
    public init() {}

    public func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval
    ) async -> ProcessResult {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err

            final class Box: @unchecked Sendable {
                let lock = NSLock()
                var finished = false
                var timedOut = false
            }
            let box = Box()

            let finish: @Sendable (ProcessResult) -> Void = { result in
                box.lock.lock()
                guard !box.finished else { box.lock.unlock(); return }
                box.finished = true
                box.lock.unlock()
                continuation.resume(returning: result)
            }

            process.terminationHandler = { proc in
                let stdout = String(
                    data: out.fileHandleForReading.readDataToEndOfFile(),
                    encoding: .utf8) ?? ""
                let stderr = String(
                    data: err.fileHandleForReading.readDataToEndOfFile(),
                    encoding: .utf8) ?? ""
                finish(ProcessResult(
                    exitCode: proc.terminationStatus,
                    stdout: stdout,
                    stderr: stderr,
                    timedOut: box.timedOut))
            }

            do {
                try process.run()
            } catch {
                finish(ProcessResult(
                    exitCode: -1, stdout: "", stderr: error.localizedDescription,
                    timedOut: false))
                return
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                box.lock.lock()
                let already = box.finished
                box.timedOut = true
                box.lock.unlock()
                guard !already, process.isRunning else { return }
                process.terminate()
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }
}

public struct SystemGitRunner: GitRunning {
    private let process: any ProcessRunning
    private let executables: any ExecutableLocating

    public init(
        process: any ProcessRunning = SystemProcessRunner(),
        executables: any ExecutableLocating = SystemExecutableLocator()
    ) {
        self.process = process
        self.executables = executables
    }

    public func run(_ arguments: [String], in directory: URL) async -> GitResult {
        guard let git = executables.locate("git") else {
            return GitResult(
                exitCode: 127, stdout: "", stderr: "git not found", timedOut: false)
        }
        let result = await process.run(
            executable: git, arguments: ["-C", directory.path] + arguments, timeout: 15)
        return GitResult(
            exitCode: result.exitCode,
            stdout: result.stdout,
            stderr: result.stderr,
            timedOut: result.timedOut)
    }
}

public struct SystemDockerContextProbe: DockerContextProbing {
    private let process: any ProcessRunning
    private let executables: any ExecutableLocating

    public init(
        process: any ProcessRunning = SystemProcessRunner(),
        executables: any ExecutableLocating = SystemExecutableLocator()
    ) {
        self.process = process
        self.executables = executables
    }

    public func probe() async -> DockerContextInfo? {
        guard let docker = executables.locate("docker") else { return nil }
        let contextResult = await process.run(
            executable: docker, arguments: ["context", "show"], timeout: 5)
        let endpointResult = await process.run(
            executable: docker,
            arguments: ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"],
            timeout: 5)
        let infoResult = await process.run(
            executable: docker,
            arguments: ["info", "--format", "{{.OperatingSystem}}"],
            timeout: 10)
        guard contextResult.exitCode == 0 else { return nil }
        let context = contextResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = endpointResult.exitCode == 0
            ? endpointResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let running = infoResult.exitCode == 0 && !infoResult.timedOut
        let os = running
            ? infoResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        return DockerContextInfo(
            context: context,
            endpoint: endpoint,
            daemonRunning: running,
            operatingSystem: os,
            binary: docker)
    }
}

public struct SystemContainerPruneRunner: ContainerPruneRunning {
    private let process: any ProcessRunning
    private let executables: any ExecutableLocating

    public init(
        process: any ProcessRunning = SystemProcessRunner(),
        executables: any ExecutableLocating = SystemExecutableLocator()
    ) {
        self.process = process
        self.executables = executables
    }

    public func prune(_ runtime: ContainerRuntime, target: PruneTarget) async -> PruneResult {
        let binary: URL?
        let arguments: [String]
        switch runtime {
        case .docker:
            binary = executables.locate("docker")
            if let context = target.context, !context.isEmpty {
                arguments = ["--context", context, "system", "prune", "--force"]
            } else {
                arguments = ["system", "prune", "--force"]
            }
        case .podman:
            binary = executables.locate("podman")
            arguments = ["system", "prune", "--force"]
        case .colima, .orbStack:
            return PruneResult(
                runtime: runtime, target: target, command: "", exitCode: nil,
                stdout: "", stderr: "", timedOut: false,
                error: "unsupportedRuntime")
        }
        guard let binary else {
            return PruneResult(
                runtime: runtime, target: target, command: "", exitCode: nil,
                stdout: "", stderr: "", timedOut: false, error: "cliMissing")
        }
        let command = ([binary.path] + arguments).joined(separator: " ")
        let result = await process.run(
            executable: binary, arguments: arguments, timeout: 120)
        return PruneResult(
            runtime: runtime,
            target: target,
            command: command,
            exitCode: result.exitCode,
            stdout: result.stdout,
            stderr: result.stderr,
            timedOut: result.timedOut,
            error: result.exitCode == 0 && !result.timedOut ? nil : "pruneFailed")
    }
}
