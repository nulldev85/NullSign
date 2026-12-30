//
//  MenuAction.swift
//  NullSign
//

import Foundation

/// Optional long-press items, each case gets a toggle in settings
enum MenuAction: String, CaseIterable, Identifiable {
	case viewOnAppStore, ignoreUpdates, scanApp, exportApp, offloadApp
	case scanTweak

	enum Menu: CaseIterable {
		case library, tweaks

		var title: String {
			switch self {
			case .library: .localized("Library")
			case .tweaks: .localized("Tweaks")
			}
		}
	}

	static let changedKey = "Feather.hiddenMenuActions"

	var id: String { rawValue }

	var menu: Menu {
		switch self {
		case .viewOnAppStore, .ignoreUpdates, .scanApp, .exportApp, .offloadApp: .library
		case .scanTweak: .tweaks
		}
	}

	var title: String {
		switch self {
		case .viewOnAppStore: .localized("View on App Store")
		case .ignoreUpdates: .localized("Ignore Updates")
		case .scanApp, .scanTweak: .localized("Scan for Escapes")
		case .exportApp: .localized("Export")
		case .offloadApp: .localized("Offload")
		}
	}

	var systemImage: String {
		switch self {
		case .viewOnAppStore: "bag"
		case .ignoreUpdates: "bell.slash"
		case .scanApp, .scanTweak: "checkmark.shield"
		case .exportApp: "square.and.arrow.up"
		case .offloadApp: "arrow.up.bin"
		}
	}

	static var available: [Self] { allCases }

	private var _isOffByDefault: Bool { false }

	/// `stored` lists the ones switched away from their default
	func isShown(in stored: String) -> Bool {
		stored.split(separator: ",").contains { $0 == rawValue } == _isOffByDefault
	}

	func toggled(in stored: String) -> String {
		var changed = Set(stored.split(separator: ",").map(String.init))
		if changed.remove(rawValue) == nil { changed.insert(rawValue) }
		return changed.sorted().joined(separator: ",")
	}
}
