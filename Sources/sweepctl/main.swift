import Foundation
import Darwin
import SweepCore

struct Options {
    var command: String = ""
    var home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    var catalog: URL?
    var trash: URL?
    var now: Date?
    var rule: String?
    var json = false
    var verbose = false
    var dryRun = false
    var yes = false
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty else { fail("usage: sweepctl <rules|scan|clean> [options]", code: 64) }
    options.command = args.removeFirst()

    var index = 0
    while index < args.count {
        let arg = args[index]
        func value() -> String {
            guard index + 1 < args.count else { fail("sweepctl: \(arg) requires a value", code: 64) }
            index += 1
            return args[index]
        }
        switch arg {
        case "--home": options.home = PathUtils.canonical(URL(fileURLWithPath: value(), isDirectory: true))
        case "--catalog": options.catalog = URL(fileURLWithPath: value(), isDirectory: true)
        case "--trash": options.trash = PathUtils.canonical(URL(fileURLWithPath: value(), isDirectory: true))
        case "--now":
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: value()) else {
                fail("sweepctl: --now expects RFC3339", code: 64)
            }
            options.now = date
        case "--rule": options.rule = value()
        case "--json": options.json = true
        case "--verbose": options.verbose = true
        case "--dry-run": options.dryRun = true
        case "--yes": options.yes = true
        default: fail("sweepctl: unknown argument \(arg)", code: 64)
        }
        index += 1
    }
    return options
}

func makePolicy(_ options: Options) -> PathPolicy {
    let support = options.home.appendingPathComponent("Library/Application Support/Sweep", isDirectory: true)
    let standard: PathPolicy
    do {
        standard = try PathPolicy.standard(home: options.home, support: support)
    } catch {
        fail("sweepctl: failed to build policy — \(error)", code: 2)
    }
    guard let trash = options.trash else {
        if options.home.path != NSHomeDirectory() {
            return PathPolicy(
                home: standard.home, allow: standard.allow, deny: standard.deny,
                denyForDeletion: standard.denyForDeletion,
                protectedPaths: standard.protectedPaths,
                trashRoot: options.home.appendingPathComponent(".Trash", isDirectory: true))
        }
        return standard
    }
    guard PathUtils.isInside(PathUtils.normalize(trash.path), PathUtils.normalize(options.home.path)) else {
        fail("sweepctl: --trash must be under --home", code: 64)
    }
    return PathPolicy(
        home: standard.home, allow: standard.allow, deny: standard.deny,
        denyForDeletion: standard.denyForDeletion,
        protectedPaths: standard.protectedPaths,
        trashRoot: trash,
        freshnessWindow: standard.freshnessWindow)
}

func loadRules(_ options: Options, policy: PathPolicy) -> [Rule] {
    let bundled = options.catalog ?? SweepResources.rulesV1
    guard let bundled else { fail("sweepctl: rules directory not found", code: 2) }
    let userRules = options.home.appendingPathComponent("Library/Application Support/Sweep/Rules", isDirectory: true)
    do {
        let rules = try RuleCatalog.load(
            bundled: bundled, user: userRules, home: options.home, allow: policy.allow)
        if let id = options.rule {
            guard let rule = rules.first(where: { $0.id == id }) else {
                fail("sweepctl: unknown rule \(id)", code: 64)
            }
            return [rule]
        }
        return rules
    } catch {
        fail("sweepctl: \(error)", code: 2)
    }
}

func runScan(_ options: Options, policy: PathPolicy, rules: [Rule]) async -> ScanReport {
    let clock: Clock = { options.now ?? Date() }
    let engine = ScanEngine(policy: policy, clock: clock)
    var report: ScanReport?
    do {
        for try await event in engine.scan(rules: rules) {
            switch event {
            case .progress:
                continue
            case .finished(let value):
                report = value
            }
        }
    } catch {
        fail("sweepctl: scan interrupted — \(error)", code: 2)
    }
    guard let report else { fail("sweepctl: scan returned no result", code: 2) }
    return report
}

let options = parseOptions()
let policy = makePolicy(options)
let rules = loadRules(options, policy: policy)

// Uninstaller removes an app entirely, and the CLI cannot select a specific .app:
// without UI that is too dangerous, so scan only.
if options.command == "clean", options.rule != nil,
   rules.contains(where: { $0.kind == .bundle }) {
    fail("sweepctl: uninstaller is available only in the app — an app selection is required", code: 64)
}

switch options.command {
case "rules":
    for rule in rules {
        print("\(rule.id)\t\(rule.category.rawValue)\t\(rule.risk.rawValue)\t\(rule.deletion.rawValue)")
    }

case "scan":
    let report = await runScan(options, policy: policy, rules: rules)
    if options.json {
        let payload = ScanJSONBuilder.build(rules: rules, report: report)
        let data = ScanJSONBuilder.encode(payload)
        print(String(decoding: data, as: UTF8.self))
    } else {
        for rule in rules {
            let items = report.items(ruleID: rule.id)
            let total = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            print("\(rule.id): \(items.count) items, \(total) bytes")
            if options.verbose {
                for item in items { print("  \(item.url.path)\t\(item.allocatedBytes)") }
            }
        }
        for warning in report.warnings where options.verbose {
            print("! \(warning.ruleID) \(warning.path) \(warning.code.rawValue)")
        }
    }

case "clean":
    let now = options.now ?? Date()
    // Without an explicit --rule, leave uninstaller (would wipe every .app), privacy
    // (irreversible history), and large-files (huge user files) alone:
    // they require deliberately choosing a specific rule in the UI/CLI.
    let cleanRules = options.rule == nil
        ? rules.filter {
            $0.kind != .bundle && $0.kind != .privacy && $0.kind != .largeFiles
        }
        : rules
    let scanned = await runScan(options, policy: policy, rules: cleanRules)

    var plans: [(Rule, CleanPlan)] = []
    for rule in cleanRules {
        let items = scanned.items(ruleID: rule.id)
        guard !items.isEmpty else { continue }
        do {
            let plan = try CleanPlanner().plan(
                items: items, rule: rule, policy: policy, now: now,
                allowLargeFiles: rule.kind == .largeFiles)
            plans.append((rule, plan))
        } catch PlanError.emptySelection {
            continue
        } catch PlanError.policyDeniedAll {
            continue
        } catch PlanError.browserRunning(let browsers) {
            fail("sweepctl: close \(browsers) and try again", code: 3)
        } catch {
            fail("sweepctl: failed to build plan for \(rule.id) — \(error)", code: 64)
        }
    }

    guard !plans.isEmpty else {
        FileHandle.standardError.write(Data("sweepctl: nothing to clean\n".utf8))
        exit(3)
    }

    if options.dryRun {
        for (_, plan) in plans {
            print("# \(plan.rule.id) (\(plan.mode.rawValue))")
            for action in plan.actions {
                print("\(action.item.url.path)\t\(action.item.allocatedBytes)")
            }
            for rejected in plan.rejected {
                print("! \(rejected.path)\t\(rejected.reason.rawValue)\t\(rejected.detail ?? "")")
            }
        }
        exit(0)
    }

    if !options.yes {
        guard isatty(STDIN_FILENO) == 1 else {
            fail("sweepctl: clean without --yes requires interactive confirmation", code: 64)
        }
        let total = plans.reduce(0) { $0 + $1.1.actions.count }
        print("\(total) items will be processed. Continue? [y/N] ", terminator: "")
        guard readLine()?.lowercased().hasPrefix("y") == true else {
            print("Cancelled")
            exit(0)
        }
    }

    let journalURL = options.home
        .appendingPathComponent("Library/Application Support/Sweep/Journal/journal.jsonl")
    let journal: Journal
    do {
        journal = try Journal(url: journalURL)
    } catch {
        fail("sweepctl: journal unavailable — \(error)", code: 2)
    }

    let trashing: any Trashing = options.trash.map { FixtureTrash(root: $0) } ?? SystemTrash()
    let cleaner = Cleaner(policy: policy, journal: journal, trashing: trashing, clock: { now })

    var failureCount = 0
    for (_, plan) in plans {
        let runID = UUID()
        let report = await cleaner.clean(plan, runID: runID) { _ in }
        let bytes = report.mode == .trash ? report.trashedBytes : report.deletedBytes
        print("\(report.ruleID): \(report.succeeded.count) items, \(bytes) bytes, run \(runID.uuidString)")
        if report.cancelled { print("  (cancelled)") }
        if let reason = report.abortedReason {
            print("  (aborted: \(reason == "browserRunning" ? "browser running" : reason))")
            failureCount += 1
        }
        if report.journalDegraded { print("  (journal degraded)") }
        for failure in report.failures {
            print("  ! \(failure.path) \(failure.reason.rawValue) \(failure.detail ?? "")")
        }
        failureCount += report.failures.count
    }

    exit(failureCount > 0 ? 2 : 0)


default:
    fail("sweepctl: unknown command \(options.command)", code: 64)
}
