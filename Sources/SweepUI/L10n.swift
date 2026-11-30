import Foundation
import SweepCore

/// All UI strings go through the String Catalog (`Localizable.xcstrings`, en + ru).
/// Plurals use catalog variations, format strings use interpolation,
/// so the key matches `%lld` / `%@` in the catalog.
public enum L10n {
    public static let bundle = Bundle.module

    // MARK: - General

    public static var appName: String { String(localized: "app_name", bundle: .module) }
    public static var loadingRules: String { String(localized: "loading_rules", bundle: .module) }
    public static var scan: String { String(localized: "scan", bundle: .module) }
    public static var scanning: String { String(localized: "scanning", bundle: .module) }
    public static var cancel: String { String(localized: "cancel", bundle: .module) }
    public static var clean: String { String(localized: "clean", bundle: .module) }
    public static var cleaning: String { String(localized: "cleaning", bundle: .module) }
    public static var settings: String { String(localized: "settings", bundle: .module) }
    public static var done: String { String(localized: "done", bundle: .module) }
    public static var back: String { String(localized: "back", bundle: .module) }
    public static var restore: String { String(localized: "restore", bundle: .module) }
    public static var showInFinder: String { String(localized: "show_in_finder", bundle: .module) }
    public static var openRulesFolder: String { String(localized: "open_rules_folder", bundle: .module) }
    public static var retry: String { String(localized: "retry", bundle: .module) }
    public static var ready: String { String(localized: "ready", bundle: .module) }
    public static var noSelection: String { String(localized: "no_selection", bundle: .module) }
    public static var statusCancelled: String { String(localized: "status_cancelled", bundle: .module) }
    public static var scanAll: String { String(localized: "scan_all", bundle: .module) }
    public static var scanScopeAll: String { String(localized: "scan_scope_all", bundle: .module) }
    public static var notScanned: String { String(localized: "not_scanned", bundle: .module) }
    public static var queued: String { String(localized: "queued", bundle: .module) }
    public static var ruleNotScannedTitle: String {
        String(localized: "rule_not_scanned_title", bundle: .module)
    }
    public static var ruleNotScannedDescription: String {
        String(localized: "rule_not_scanned_description", bundle: .module)
    }
    public static var scanThisSection: String {
        String(localized: "scan_this_section", bundle: .module)
    }
    public static var currentSection: String {
        String(localized: "current_section", bundle: .module)
    }
    public static var scanScreenTitle: String {
        String(localized: "scan_screen_title", bundle: .module)
    }
    public static var scanElapsed: String {
        String(localized: "scan_elapsed", bundle: .module)
    }
    public static var scanBetweenSections: String {
        String(localized: "scan_between_sections", bundle: .module)
    }
    public static var scanCancelHint: String {
        String(localized: "scan_cancel_hint", bundle: .module)
    }
    public static var scanTotal: String {
        String(localized: "scan_total", bundle: .module)
    }
    public static var columnSection: String {
        String(localized: "column_section", bundle: .module)
    }
    public static var columnStage: String {
        String(localized: "column_stage", bundle: .module)
    }
    public static var columnItems: String {
        String(localized: "column_items", bundle: .module)
    }
    public static var columnSize: String {
        String(localized: "column_size", bundle: .module)
    }
    public static var stageScanning: String {
        String(localized: "stage_scanning", bundle: .module)
    }
    public static var stageFinished: String {
        String(localized: "stage_finished", bundle: .module)
    }

    // MARK: - Overview

    public static var overview: String {
        String(localized: "overview", bundle: .module)
    }
    public static var overviewTitle: String {
        String(localized: "overview_title", bundle: .module)
    }
    public static var overviewSubtitle: String {
        String(localized: "overview_subtitle", bundle: .module)
    }
    public static var overviewSelected: String {
        String(localized: "overview_selected", bundle: .module)
    }
    public static var overviewSections: String {
        String(localized: "overview_sections", bundle: .module)
    }
    public static var diskUsageTitle: String {
        String(localized: "disk_usage_title", bundle: .module)
    }
    public static var diskUsageNote: String {
        String(localized: "disk_usage_note", bundle: .module)
    }
    public static var rescan: String {
        String(localized: "rescan", bundle: .module)
    }
    public static var sortBy: String {
        String(localized: "sort_by", bundle: .module)
    }
    public static var sortSizeDescending: String {
        String(localized: "sort_size_desc", bundle: .module)
    }
    public static var sortSizeAscending: String {
        String(localized: "sort_size_asc", bundle: .module)
    }
    public static var sortNameAscending: String {
        String(localized: "sort_name_asc", bundle: .module)
    }
    public static var sortNameDescending: String {
        String(localized: "sort_name_desc", bundle: .module)
    }
    public static var sortDateNewest: String {
        String(localized: "sort_date_newest", bundle: .module)
    }
    public static var sortDateOldest: String {
        String(localized: "sort_date_oldest", bundle: .module)
    }

    public static func lastScan(_ date: Date) -> String {
        let formatted = date.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "last_scan \(formatted)", bundle: .module)
    }
    public static var overviewSelectSafe: String {
        String(localized: "overview_select_safe", bundle: .module)
    }
    public static var overviewClear: String {
        String(localized: "overview_clear", bundle: .module)
    }
    public static var overviewClean: String {
        String(localized: "overview_clean", bundle: .module)
    }
    public static var overviewEmptyDescription: String {
        String(localized: "overview_empty_description", bundle: .module)
    }
    public static var overviewNoScanTitle: String {
        String(localized: "overview_no_scan_title", bundle: .module)
    }
    public static var overviewNoScanDescription: String {
        String(localized: "overview_no_scan_description", bundle: .module)
    }
    public static var overviewNoItemsTitle: String {
        String(localized: "overview_no_items_title", bundle: .module)
    }
    public static var overviewNoItemsDescription: String {
        String(localized: "overview_no_items_description", bundle: .module)
    }
    public static var confirmSections: String {
        String(localized: "confirm_sections", bundle: .module)
    }

    public static func overviewSelectedOfTotal(selected: Int, total: Int) -> String {
        String(
            localized: "overview_selected_of_total \(selected) \(total)",
            bundle: .module)
    }

    public static func overviewSectionCount(_ count: Int) -> String {
        String(localized: "overview_section_count \(count)", bundle: .module)
    }

    public static func scanRule(_ title: String) -> String {
        String(localized: "scan_rule \(title)", bundle: .module)
    }

    public static func scanCategory(_ title: String) -> String {
        String(localized: "scan_category \(title)", bundle: .module)
    }

    public static func scanScopeRule(_ title: String) -> String {
        String(localized: "scan_scope_rule \(title)", bundle: .module)
    }

    public static func scanScopeCategory(_ title: String) -> String {
        String(localized: "scan_scope_category \(title)", bundle: .module)
    }

    public static func scanSectionsProgress(completed: Int, total: Int) -> String {
        String(localized: "scan_sections_progress \(completed) \(total)", bundle: .module)
    }

    // MARK: - Categories, risk, mode

    public static func category(_ category: SweepCore.Category) -> String {
        switch category {
        case .applications: return String(localized: "category_applications", bundle: .module)
        case .system: return String(localized: "category_system", bundle: .module)
        case .developer: return String(localized: "category_developer", bundle: .module)
        case .files: return String(localized: "category_files", bundle: .module)
        case .downloads: return String(localized: "category_downloads", bundle: .module)
        case .privacy: return String(localized: "category_privacy", bundle: .module)
        case .trash: return String(localized: "category_trash", bundle: .module)
        }
    }

    public static func risk(_ risk: SweepCore.Risk) -> String {
        risk == .safe
            ? String(localized: "risk_safe", bundle: .module)
            : String(localized: "risk_caution", bundle: .module)
    }

    public static func deletion(_ mode: SweepCore.DeletionMode) -> String {
        mode == .trash
            ? String(localized: "deletion_trash", bundle: .module)
            : String(localized: "deletion_permanent", bundle: .module)
    }

    /// `localizedTitles` with a fallback to `title`; locale is the current one.
    public static func ruleTitle(_ rule: Rule) -> String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return rule.title(for: code)
    }

    // MARK: - Empty states and hints

    public static var emptyRuleTitle: String { String(localized: "empty_rule_title", bundle: .module) }
    public static var emptyRuleDescription: String {
        String(localized: "empty_rule_description", bundle: .module)
    }
    public static var noRuleTitle: String { String(localized: "no_rule_title", bundle: .module) }
    public static var noRuleDescription: String {
        String(localized: "no_rule_description", bundle: .module)
    }
    public static var bundleHint: String { String(localized: "bundle_hint", bundle: .module) }
    public static var privacyHint: String { String(localized: "privacy_hint", bundle: .module) }
    public static var largeFilesHint: String {
        String(localized: "large_files_hint", bundle: .module)
    }
    public static var devCachesHint: String {
        String(localized: "dev_caches_hint", bundle: .module)
    }
    public static var bundleApp: String { String(localized: "bundle_app", bundle: .module) }
    public static var bundleLeftover: String { String(localized: "bundle_leftover", bundle: .module) }
    public static var lockHelp: String { String(localized: "lock_help", bundle: .module) }

    // MARK: - Confirmation

    public static var confirmTitle: String { String(localized: "confirm_title", bundle: .module) }
    public static var confirmTrashNote: String {
        String(localized: "confirm_trash_note", bundle: .module)
    }
    public static var confirmPermanentToggle: String {
        String(localized: "confirm_permanent_toggle", bundle: .module)
    }
    public static var confirmCleanButton: String {
        String(localized: "confirm_clean_button", bundle: .module)
    }

    // MARK: - Report

    public static var reportTitle: String { String(localized: "report_title", bundle: .module) }
    public static var reportTrashed: String { String(localized: "report_trashed", bundle: .module) }
    public static var reportPermanent: String {
        String(localized: "report_permanent", bundle: .module)
    }
    public static var reportJournalDegraded: String {
        String(localized: "report_journal_degraded", bundle: .module)
    }
    public static var reportBrowserRunning: String {
        String(localized: "report_browser_running", bundle: .module)
    }
    public static var reportAPFSClones: String {
        String(localized: "report_apfs_clones", bundle: .module)
    }
    public static var reportEmptyTitle: String {
        String(localized: "report_empty_title", bundle: .module)
    }
    public static var reportEmptyDescription: String {
        String(localized: "report_empty_description", bundle: .module)
    }

    public static func reportAborted(_ reason: String) -> String {
        String(localized: "report_aborted \(reason)", bundle: .module)
    }

    // MARK: - Undo

    public static var undoTitle: String { String(localized: "undo_title", bundle: .module) }
    public static var undoRestored: String { String(localized: "undo_restored", bundle: .module) }
    public static var undoConflicts: String { String(localized: "undo_conflicts", bundle: .module) }
    public static var undoMissing: String { String(localized: "undo_missing", bundle: .module) }
    public static var undoPermanent: String { String(localized: "undo_permanent", bundle: .module) }
    public static var undoUncertain: String { String(localized: "undo_uncertain", bundle: .module) }

    // MARK: - Errors

    public static var catalogFailedTitle: String {
        String(localized: "catalog_failed_title", bundle: .module)
    }
    public static var catalogFailedDescription: String {
        String(localized: "catalog_failed_description", bundle: .module)
    }
    public static var planFailedTitle: String {
        String(localized: "plan_failed_title", bundle: .module)
    }
    public static var planErrorEmpty: String {
        String(localized: "plan_error_empty", bundle: .module)
    }
    public static var planErrorPolicy: String {
        String(localized: "plan_error_policy", bundle: .module)
    }
    public static var planErrorMixed: String {
        String(localized: "plan_error_mixed", bundle: .module)
    }
    public static var planErrorInvalid: String {
        String(localized: "plan_error_invalid", bundle: .module)
    }
    public static var planErrorConfirmation: String {
        String(localized: "plan_error_confirmation", bundle: .module)
    }
    public static func planErrorBrowser(_ browsers: String) -> String {
        String(localized: "plan_error_browser \(browsers)", bundle: .module)
    }
    public static func planErrorUnknown(_ message: String) -> String {
        String(localized: "plan_error_unknown \(message)", bundle: .module)
    }
    public static func scanFailed(_ message: String) -> String {
        String(localized: "scan_failed \(message)", bundle: .module)
    }

    public static var tccBannerTitle: String {
        String(localized: "tcc_banner_title", bundle: .module)
    }
    public static var tccBannerAction: String {
        String(localized: "tcc_banner_action", bundle: .module)
    }

    // MARK: - Settings

    public static var settingsTitle: String { String(localized: "settings_title", bundle: .module) }
    public static var settingsAbout: String { String(localized: "settings_about", bundle: .module) }
    public static var settingsVersion: String {
        String(localized: "settings_version", bundle: .module)
    }
    public static var settingsData: String { String(localized: "settings_data", bundle: .module) }
    public static var settingsSupportPath: String {
        String(localized: "settings_support_path", bundle: .module)
    }
    public static var settingsLocalNote: String {
        String(localized: "settings_local_note", bundle: .module)
    }
    public static var settingsRulesNote: String {
        String(localized: "settings_rules_note", bundle: .module)
    }
    public static var settingsAccess: String {
        String(localized: "settings_access", bundle: .module)
    }
    public static var settingsOnboarding: String {
        String(localized: "settings_onboarding", bundle: .module)
    }

    // MARK: - Onboarding and permissions

    public static var onboardingTitle: String {
        String(localized: "onboarding_title", bundle: .module)
    }
    public static var onboardingSubtitle: String {
        String(localized: "onboarding_subtitle", bundle: .module)
    }
    public static var onboardingFoldersTitle: String {
        String(localized: "onboarding_folders_title", bundle: .module)
    }
    public static var onboardingFoldersBody: String {
        String(localized: "onboarding_folders_body", bundle: .module)
    }
    public static var onboardingFoldersAction: String {
        String(localized: "onboarding_folders_action", bundle: .module)
    }
    public static var onboardingFoldersUnknown: String {
        String(localized: "onboarding_folders_unknown", bundle: .module)
    }
    public static var checkingAccess: String {
        String(localized: "checking_access", bundle: .module)
    }
    public static var onboardingFoldersGranted: String {
        String(localized: "onboarding_folders_granted", bundle: .module)
    }
    public static var onboardingFoldersDenied: String {
        String(localized: "onboarding_folders_denied", bundle: .module)
    }
    public static var onboardingFDATitle: String {
        String(localized: "onboarding_fda_title", bundle: .module)
    }
    public static var onboardingFDABody: String {
        String(localized: "onboarding_fda_body", bundle: .module)
    }
    public static var onboardingFDAAction: String {
        String(localized: "onboarding_fda_action", bundle: .module)
    }
    public static var onboardingFDAGranted: String {
        String(localized: "onboarding_fda_granted", bundle: .module)
    }
    public static var onboardingFDAMissing: String {
        String(localized: "onboarding_fda_missing", bundle: .module)
    }
    public static var onboardingRecheck: String {
        String(localized: "onboarding_recheck", bundle: .module)
    }
    public static var onboardingContinue: String {
        String(localized: "onboarding_continue", bundle: .module)
    }
    public static var onboardingSkip: String {
        String(localized: "onboarding_skip", bundle: .module)
    }
    public static var onboardingPrivacyNote: String {
        String(localized: "onboarding_privacy_note", bundle: .module)
    }
    public static var onboardingPermissionsHint: String {
        String(localized: "onboarding_permissions_hint", bundle: .module)
    }
    public static var onboardingOpenSettings: String {
        String(localized: "onboarding_open_settings", bundle: .module)
    }
    public static var onboardingAllGranted: String {
        String(localized: "onboarding_all_granted", bundle: .module)
    }
    public static var onboardingAllGrantedHint: String {
        String(localized: "onboarding_all_granted_hint", bundle: .module)
    }
    public static var onboardingSomeMissing: String {
        String(localized: "onboarding_some_missing", bundle: .module)
    }
    public static var onboardingSomeMissingHint: String {
        String(localized: "onboarding_some_missing_hint", bundle: .module)
    }
    public static var onboardingCheckingHint: String {
        String(localized: "onboarding_checking_hint", bundle: .module)
    }
    public static var onboardingStart: String {
        String(localized: "onboarding_start", bundle: .module)
    }

    public static func folderName(_ folder: StandardFolder) -> String {
        switch folder {
        case .downloads:
            return String(localized: "folder_downloads", bundle: .module)
        case .documents:
            return String(localized: "folder_documents", bundle: .module)
        case .desktop:
            return String(localized: "folder_desktop", bundle: .module)
        case .movies:
            return String(localized: "folder_movies", bundle: .module)
        }
    }

    // MARK: - Counts and formatting

    public static func itemsCount(_ count: Int) -> String {
        String(localized: "items_count \(count)", bundle: .module)
    }

    public static func filesCount(_ count: Int) -> String {
        String(localized: "files_count \(count)", bundle: .module)
    }

    public static func selectedCount(_ count: Int) -> String {
        String(localized: "selected_count \(count)", bundle: .module)
    }

    public static func confirmTrashCount(_ count: Int) -> String {
        String(localized: "confirm_trash_count \(count)", bundle: .module)
    }

    public static func confirmPermanentCount(_ count: Int) -> String {
        String(localized: "confirm_permanent_count \(count)", bundle: .module)
    }

    public static func reportSucceeded(_ count: Int) -> String {
        String(localized: "report_succeeded \(count)", bundle: .module)
    }

    public static func undoDamaged(_ count: Int) -> String {
        String(localized: "undo_damaged \(count)", bundle: .module)
    }

    public static func olderThan(days: Int) -> String {
        String(localized: "older_than_days \(days)", bundle: .module)
    }

    public static func scanProgress(rule: String, items: Int) -> String {
        String(localized: "scan_progress \(rule) \(items)", bundle: .module)
    }

    public static func cleanProgress(processed: Int, total: Int) -> String {
        String(localized: "clean_progress \(processed) \(total)", bundle: .module)
    }

    public static func selectItem(_ name: String) -> String {
        String(localized: "select_item \(name)", bundle: .module)
    }

    public static func failureReason(_ reason: FailureReason) -> String {
        switch reason {
        case .permissionDenied:
            return String(localized: "failure_permission_denied", bundle: .module)
        case .notFound:
            return String(localized: "failure_not_found", bundle: .module)
        case .identityChanged:
            return String(localized: "failure_identity_changed", bundle: .module)
        case .deniedByPolicy:
            return String(localized: "failure_denied_by_policy", bundle: .module)
        case .tooRecent:
            return String(localized: "failure_too_recent", bundle: .module)
        case .trashFailed:
            return String(localized: "failure_trash_failed", bundle: .module)
        case .deleteFailed:
            return String(localized: "failure_delete_failed", bundle: .module)
        case .readOnlyVolume:
            return String(localized: "failure_read_only_volume", bundle: .module)
        }
    }
    // MARK: - Disk / Dev

    public static var scanStaleTitle: String {
        String(localized: "scan_stale_title", bundle: .module)
    }
    public static var scanStaleMessage: String {
        String(localized: "scan_stale_message", bundle: .module)
    }
    public static var disk: String { String(localized: "disk", bundle: .module) }
    public static var diskExplorer: String { String(localized: "disk_explorer", bundle: .module) }
    public static var diskDev: String { String(localized: "disk_dev", bundle: .module) }
    public static var chooseFolder: String { String(localized: "choose_folder", bundle: .module) }
    public static var homeFolder: String { String(localized: "home_folder", bundle: .module) }
    public static var refresh: String { String(localized: "refresh", bundle: .module) }
    public static var scanHomeFolder: String { String(localized: "scan_home_folder", bundle: .module) }
    public static var diskEmptyTitle: String { String(localized: "disk_empty_title", bundle: .module) }
    public static var diskEmptyMessage: String { String(localized: "disk_empty_message", bundle: .module) }
    public static var diskScanning: String { String(localized: "disk_scanning", bundle: .module) }
    public static var diskItems: String { String(localized: "disk_items", bundle: .module) }
    public static var diskNoAccess: String { String(localized: "disk_no_access", bundle: .module) }
    public static var diskMoveToTrash: String { String(localized: "disk_move_to_trash", bundle: .module) }
    public static var diskFoldersNotDeletable: String {
        String(localized: "disk_folders_not_deletable", bundle: .module)
    }
    public static var diskOutsideHome: String {
        String(localized: "disk_outside_home", bundle: .module)
    }
    public static var diskQuickLook: String { String(localized: "disk_quick_look", bundle: .module) }
    public static var diskReveal: String { String(localized: "disk_reveal", bundle: .module) }
    public static var diskOpen: String { String(localized: "disk_open", bundle: .module) }
    public static var diskChoosePrompt: String {
        String(localized: "disk_choose_prompt", bundle: .module)
    }
    public static var spaceConfirmTitle: String {
        String(localized: "space_confirm_title", bundle: .module)
    }
    public static var spaceConfirmUndo: String {
        String(localized: "space_confirm_undo", bundle: .module)
    }
    public static var spaceDeniedTitle: String {
        String(localized: "space_denied_title", bundle: .module)
    }
    public static var spaceDeniedHint: String {
        String(localized: "space_denied_hint", bundle: .module)
    }
    public static var spaceDone: String { String(localized: "space_done", bundle: .module) }
    public static var spaceFailed: String { String(localized: "space_failed", bundle: .module) }
    public static var spaceConfirmButton: String {
        String(localized: "space_confirm_button", bundle: .module)
    }

    public static func spaceDenialReason(_ reason: SweepCore.SpaceDenialReason) -> String {
        switch reason {
        case .outsideHome: return diskOutsideHome
        case .trashRoot: return String(localized: "space_reason_trash", bundle: .module)
        case .vcsMetadata: return String(localized: "space_reason_vcs", bundle: .module)
        case .credentials: return String(localized: "space_reason_credentials", bundle: .module)
        case .appData: return String(localized: "space_reason_app_data", bundle: .module)
        case .runtimeData: return String(localized: "space_reason_runtime", bundle: .module)
        case .package: return String(localized: "space_reason_package", bundle: .module)
        case .denyList: return String(localized: "space_reason_denylist", bundle: .module)
        case .protectedData: return String(localized: "space_reason_protected", bundle: .module)
        case .symlink: return String(localized: "space_reason_symlink", bundle: .module)
        case .bundleAncestor: return String(localized: "space_reason_bundle", bundle: .module)
        case .immutable: return String(localized: "space_reason_immutable", bundle: .module)
        case .policyDenied: return String(localized: "space_reason_policy", bundle: .module)
        case .notFound: return String(localized: "space_reason_not_found", bundle: .module)
        case .notWorktree: return String(localized: "space_reason_not_worktree", bundle: .module)
        }
    }
    public static var spaceWorktreeWarning: String {
        String(localized: "space_worktree_warning", bundle: .module)
    }
    public static var spaceContainerCacheWarning: String {
        String(localized: "space_container_cache_warning", bundle: .module)
    }
    public static var diskFile: String { String(localized: "disk_file", bundle: .module) }
    public static var diskFolder: String { String(localized: "disk_folder", bundle: .module) }
    public static var diskShare: String { String(localized: "disk_share", bundle: .module) }

    public static func diskItemsSummary(items: Int, bytes: String) -> String {
        String(format: String(localized: "disk_items_summary", bundle: .module), items, bytes)
    }

    public static func diskScanProgress(path: String, processed: Int) -> String {
        String(format: String(localized: "disk_scan_progress", bundle: .module), path, processed)
    }

    public static func spaceSelectedSummary(count: Int, bytes: String) -> String {
        String(format: String(localized: "space_selected_summary", bundle: .module), count, bytes)
    }

    public static func spaceDoneSummary(count: Int, bytes: String) -> String {
        String(format: String(localized: "space_done_summary", bundle: .module), count, bytes)
    }

    // MARK: - Dev

    public static var devRuntimes: String { String(localized: "dev_runtimes", bundle: .module) }
    public static var devContainers: String { String(localized: "dev_containers", bundle: .module) }
    public static var devWorktrees: String { String(localized: "dev_worktrees", bundle: .module) }
    public static var devNoFindings: String { String(localized: "dev_no_findings", bundle: .module) }
    public static var devNoContainers: String { String(localized: "dev_no_containers", bundle: .module) }
    public static var devNoWorktrees: String { String(localized: "dev_no_worktrees", bundle: .module) }
    public static var devIssues: String { String(localized: "dev_issues", bundle: .module) }
    public static var devPermissionHint: String { String(localized: "dev_permission_hint", bundle: .module) }
    public static var devPrune: String { String(localized: "dev_prune", bundle: .module) }
    public static var devOnlyRecommendation: String {
        String(localized: "dev_only_recommendation", bundle: .module)
    }
    public static var devPruneConfirmTitle: String {
        String(localized: "dev_prune_confirm_title", bundle: .module)
    }
    public static var devPruneWhat: String { String(localized: "dev_prune_what", bundle: .module) }
    public static var devPruneWhatNot: String { String(localized: "dev_prune_what_not", bundle: .module) }
    public static var devPruneNoUndo: String { String(localized: "dev_prune_no_undo", bundle: .module) }
    public static var devPruneDiskImage: String {
        String(localized: "dev_prune_disk_image", bundle: .module)
    }
    public static var devPruneRun: String { String(localized: "dev_prune_run", bundle: .module) }
    public static var devPruneOutput: String { String(localized: "dev_prune_output", bundle: .module) }
    public static var devPruneDone: String { String(localized: "dev_prune_done", bundle: .module) }
    public static var devPruneFailed: String { String(localized: "dev_prune_failed", bundle: .module) }
    public static var devTarget: String { String(localized: "dev_target", bundle: .module) }
    public static var devBranch: String { String(localized: "dev_branch", bundle: .module) }
    public static var devLastCommit: String { String(localized: "dev_last_commit", bundle: .module) }
    public static var devCache: String { String(localized: "dev_cache", bundle: .module) }
    public static var devTotal: String { String(localized: "dev_total", bundle: .module) }
    public static var devMoveSelected: String {
        String(localized: "dev_move_selected", bundle: .module)
    }
    public static var devSelectAll: String { String(localized: "dev_select_all", bundle: .module) }
    public static var devClearSelection: String {
        String(localized: "dev_clear_selection", bundle: .module)
    }
    public static var devCloseApp: String { String(localized: "dev_close_app", bundle: .module) }
    public static var devGitUnavailable: String {
        String(localized: "dev_git_unavailable", bundle: .module)
    }
    public static var devStatusMerged: String { String(localized: "dev_status_merged", bundle: .module) }
    public static var devStatusStale: String { String(localized: "dev_status_stale", bundle: .module) }
    public static var devStatusDirty: String { String(localized: "dev_status_dirty", bundle: .module) }
    public static var devStatusDetached: String { String(localized: "dev_status_detached", bundle: .module) }
    public static var devStatusActive: String { String(localized: "dev_status_active", bundle: .module) }
    public static var devStatusUnknown: String { String(localized: "dev_status_unknown", bundle: .module) }
    public static var devRecMergedClean: String {
        String(localized: "dev_rec_merged_clean", bundle: .module)
    }
    public static var devRecStaleClean: String {
        String(localized: "dev_rec_stale_clean", bundle: .module)
    }
    public static var devRecDirty: String { String(localized: "dev_rec_dirty", bundle: .module) }
    public static var devRecUnmerged: String { String(localized: "dev_rec_unmerged", bundle: .module) }
    public static var devRecActive: String { String(localized: "dev_rec_active", bundle: .module) }
    public static var devRecDetached: String { String(localized: "dev_rec_detached", bundle: .module) }
    public static var devRecUnknown: String { String(localized: "dev_rec_unknown", bundle: .module) }
    public static var devRecRuntimeData: String {
        String(localized: "dev_rec_runtime_data", bundle: .module)
    }
    public static var devRecRuntimePrunable: String {
        String(localized: "dev_rec_runtime_prunable", bundle: .module)
    }
    public static var devRecAppCache: String {
        String(localized: "dev_rec_app_cache", bundle: .module)
    }
    public static var devPruneContextMismatch: String {
        String(localized: "dev_prune_context_mismatch", bundle: .module)
    }
    public static var devPruneCliMissing: String {
        String(localized: "dev_prune_cli_missing", bundle: .module)
    }
    public static var devPruneDaemonUnavailable: String {
        String(localized: "dev_prune_daemon_unavailable", bundle: .module)
    }
    public static var devPruneUnsupported: String {
        String(localized: "dev_prune_unsupported", bundle: .module)
    }
    public static var devPruneDataPathMissing: String {
        String(localized: "dev_prune_data_path_missing", bundle: .module)
    }
    public static var devCleanBlocked: String {
        String(localized: "dev_clean_blocked", bundle: .module)
    }
    public static var devUnknownGitHint: String {
        String(localized: "dev_unknown_git_hint", bundle: .module)
    }

    public static func devSelectedSummary(count: Int, bytes: String) -> String {
        String(format: String(localized: "dev_selected_summary", bundle: .module), count, bytes)
    }

    public static func devRuntimeTitle(_ runtime: SweepCore.ContainerRuntime) -> String {
        switch runtime {
        case .docker: return "Docker"
        case .colima: return "Colima"
        case .orbStack: return "OrbStack"
        case .podman: return "Podman"
        }
    }

}
