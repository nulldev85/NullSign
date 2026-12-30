//
//  SettingsPage.swift
//  NullSign
//

import SwiftUI

/// A settings page to open from search, optionally scrolled to one setting.
struct SettingsRoute: Hashable {
	let page: SettingsPage
	var focus: String?
}

/// Every page Settings links to, and the settings on each, for search.
enum SettingsPage: CaseIterable {
	case certificates
	case signingOptions
	case tweaks
	case installation
	case appleTV
	case appearance
	case tabBar
	case sources
	case downloads
	case notifications
	case confirmations
	case updates
	case filesCompression
	case webManager
	case storage
	case history
	case logs
	case backup
	case reset
	case about

	var title: String {
		switch self {
		case .certificates: .localized("Certificates")
		case .signingOptions: .localized("Signing Defaults")
		case .tweaks: .localized("Tweaks")
		case .installation: .localized("Installation Method")
		case .appleTV: .localized("Apple TV")
		case .appearance: .localized("Appearance")
		case .tabBar: .localized("Tab Bar")
		case .sources: .localized("Sources")
		case .downloads: .localized("Downloads")
		case .notifications: .localized("Notifications")
		case .confirmations: .localized("Confirmations")
		case .updates: .localized("Updates")
		case .filesCompression: .localized("Files & Compression")
		case .webManager: .localized("Web Manager")
		case .storage: .localized("Storage")
		case .history: .localized("History")
		case .logs: .localized("Activity Logs")
		case .backup: .localized("Backup & Restore")
		case .reset: .localized("Reset")
		case .about: .localized("About NullSign")
		}
	}

	var systemImage: String {
		switch self {
		case .certificates: "checkmark.seal"
		case .signingOptions: "signature"
		case .tweaks: "puzzlepiece.extension"
		case .installation: "arrow.down.app"
		case .appleTV: "appletv.fill"
		case .appearance: "circle.lefthalf.filled"
		case .tabBar: "square.stack.3d.up"
		case .sources: "externaldrive.connected.to.line.below"
		case .downloads: "arrow.down.circle"
		case .notifications: "bell.badge"
		case .confirmations: "hand.raised"
		case .updates: "arrow.triangle.2.circlepath"
		case .filesCompression: "shippingbox"
		case .webManager: "externaldrive.badge.wifi"
		case .storage: "internaldrive"
		case .history: "clock"
		case .logs: "list.bullet"
		case .backup: "clock.arrow.circlepath"
		case .reset: "trash"
		case .about: "info.circle"
		}
	}

	/// Settings found on this page. Each one jumps to the row marked with the
	/// matching `settingsAnchor`.
	var settings: [String] {
		if self == .confirmations { return Confirmation.allCases.map(\.title) + [.localized("Single Items")] }
		let keys: [String] = switch self {
		case .certificates: ["Expiry Reminders"]
		case .signingOptions: ["Presets", "Display Names", "Identifiers", "Library Identifiers", "Show Logs While Signing", "PPQ Protection", "Merge Entitlements", "Keychain Isolation", "Block Sandbox Escape", "Remove App Groups", "Scan Before Signing", "Minimum Requirement", "Signing Type", "Injection Path", "Injection Folder", "Inject into Extensions", "Replace Existing Tweaks", "File Sharing", "iTunes File Sharing", "Pro Motion", "Game Mode", "iPad Fullscreen", "Fix File Picker", "Remove URL Scheme", "Remove Extensions", "Remove Provisioning", "Force Localize", "Auto Sign", "Install After Signing", "Delete After Signing", "Replace Substrate with ElleKit", "Disable Liquid Glass", "Enable iPhone Duo Support"]
		case .appearance: ["Dynamic Icons", "Tinted Icons", "Store Cell Appearance", "Menu Items", "Show Updates as Tab", "Keep Updates Tab on Top", "Update Count Badge", "Enable Liquid Glass"]
		case .tabBar: ["Open On Launch", "Show Names", "Files", "Downloads"] + (TabBarPreferences.hasExtra ? ["Floating Tab", "Shrink While Scrolling"] : []) + ["Reset to Default"]
		case .sources: ["Layout", "Default View", "Hidden Apps", "Show App Counts", "News in All Repositories", "User-Agent", "GitHub Tokens", "Skip Choice for One Source", "Group by App", "Show Update All", "Show in Library", "Check on Launch", "Notify for Updates", "Keep Sources Offline"]
		case .downloads: ["Show Progress", "Icon Size", "Menu Color", "Fit Menu to Downloads", "Starts As", "Show in Sources Tab", "Downloads Tab", "Keep Recent Downloads"]
		case .notifications: ["Finished", "Needs Review", "Failed or Paused", "Success", "Info", "Errors", "Undo", "Color", "Shape", "Size", "Position", "Icon", "Countdown", "Duration", "When Busy", "Haptics", "History"]
		case .updates: ["Automatic Update Checks"]
		case .filesCompression: ["Compression Level", "Compression Engine", "Show Sheet when Exporting", "Remember Last Export Location", "Import Folders"]
		case .webManager: ["Enable Server", "Port", "Require Password", "Keep Alive"]
		case .storage: ["Free Up Space", "Automatic Cleanup"]
		case .backup: ["Create Backup", "Restore from Backup"]
		case .tweaks, .installation, .appleTV, .confirmations, .history, .logs, .reset, .about: []
		}
		return keys.map { .localized($0) }
	}

	@ViewBuilder
	var destination: some View {
		switch self {
		case .certificates: CertificatesView()
		case .signingOptions: ConfigurationView()
		case .tweaks: TweakLibraryList().navigationTitle(.localized("Tweaks"))
		case .installation: InstallationView()
		case .appleTV: AppleTVPairingView()
		case .appearance: AppearanceView()
		case .tabBar: TabBarSettingsView()
		case .sources: SourcesSettingsView()
		case .downloads: DownloadsSettingsView()
		case .notifications: ToastSettingsView()
		case .confirmations: ConfirmationsView()
		case .updates: UpdatesSettingsView()
		case .filesCompression: FilesCompressionView()
		case .webManager: WebManagerView()
		case .storage: StorageView()
		case .history: InstallHistoryView()
		case .logs: LogsHistoryView()
		case .backup: BackupView()
		case .reset: ResetView()
		case .about: AboutView()
		}
	}
}
