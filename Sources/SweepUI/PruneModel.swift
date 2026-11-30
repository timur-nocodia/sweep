import Foundation
import Observation
import SweepCore

@MainActor
@Observable
final class PruneModel {
    enum State: Equatable {
        case confirming
        case running
        case result
        case failed(String)
    }

    let runtime: ContainerRuntime
    let availability: PruneAvailability
    let runner: any ContainerPruneRunning

    private(set) var state: State = .confirming
    private(set) var result: PruneResult?

    init(
        runtime: ContainerRuntime,
        availability: PruneAvailability,
        runner: any ContainerPruneRunning
    ) {
        self.runtime = runtime
        self.availability = availability
        self.runner = runner
    }

    var target: PruneTarget? {
        switch availability {
        case .available(let target): return target
        case .disabled(_, let target): return target
        }
    }

    var isAvailable: Bool {
        if case .available = availability { return true }
        return false
    }

    func run() async {
        guard case .available(let target) = availability else { return }
        state = .running
        result = await runner.prune(runtime, target: target)
        state = result?.error == nil ? .result : .failed(result?.error ?? "pruneFailed")
    }

    func dismiss() {
        state = .confirming
        result = nil
    }
}
