//
//  WhatsNew.swift
//  NullSign
//

import SwiftUI

struct WhatsNewItem {
	let page: SettingsPage
	var setting: String?
	let release: String
	var isAvailable: () -> Bool = { true }

	var id: String { "\(release)|\(page)|\(setting ?? "")" }
}

extension WhatsNewItem {
	// Tags expire on their own once the app moves past `release`, so this list never needs pruning
	static let all: [WhatsNewItem] = [
		WhatsNewItem(page: .tabBar, setting: "tab.files", release: "2.0"),
		WhatsNewItem(page: .tabBar, setting: "tab.downloads", release: "2.0"),
		WhatsNewItem(page: .tabBar, setting: "tab.extra", release: "2.0") { TabBarPreferences.hasExtra },
		WhatsNewItem(page: .tabBar, setting: "tab.names", release: "2.0"),
		WhatsNewItem(page: .tabBar, setting: "tab.collapses", release: "2.0") {
			if #available(iOS 26.0, *) { TabBarPreferences.hasExtra } else { false }
		},
		WhatsNewItem(page: .sources, setting: "sourcesLayout", release: "2.0"),
		WhatsNewItem(page: .sources, setting: "sourcesHome", release: "2.0"),
		WhatsNewItem(page: .sources, setting: "hiddenApps", release: "2.0"),
		WhatsNewItem(page: .sources, setting: "gitHubTokens", release: "2.0"),
		WhatsNewItem(page: .signingOptions, setting: "removeExtensions", release: "2.0"),
		WhatsNewItem(page: .storage, setting: "offload", release: "2.0"),
		WhatsNewItem(page: .downloads, setting: DownloadBubble.sizeKey, release: "2.0"),
		WhatsNewItem(page: .notifications, setting: "toastColor", release: "2.0"),
		WhatsNewItem(page: .notifications, setting: "toastShape", release: "2.0"),
		WhatsNewItem(page: .notifications, setting: "toastIcon", release: "2.0"),
		WhatsNewItem(page: .appearance, setting: MenuAction.offloadApp.rawValue, release: "2.0"),
		WhatsNewItem(page: .confirmations, release: "2.0"),
		WhatsNewItem(page: .history, release: "2.0")
	]
}

final class WhatsNew: ObservableObject {
	static let shared = WhatsNew()

	private static let _seenKey = "NullSign.whatsNewSeen"
	private let _release = Bundle.main.version.split(separator: ".").prefix(2).joined(separator: ".")

	@Published private(set) var seen: Set<String>

	private init() {
		seen = Set(UserDefaults.standard.stringArray(forKey: Self._seenKey) ?? [])
	}

	private var _unseen: [WhatsNewItem] {
		WhatsNewItem.all.filter { $0.release == _release && !seen.contains($0.id) && $0.isAvailable() }
	}

	func isNew(_ page: SettingsPage) -> Bool {
		_unseen.contains { $0.page == page }
	}

	func isNew(setting: String) -> Bool {
		_unseen.contains { $0.setting == setting }
	}

	func markSeen(_ page: SettingsPage) {
		_markSeen(_unseen.filter { $0.page == page && $0.setting == nil })
	}

	func markSeen(setting: String) {
		_markSeen(_unseen.filter { $0.setting == setting })
	}

	private func _markSeen(_ items: [WhatsNewItem]) {
		guard !items.isEmpty else { return }
		seen.formUnion(items.map(\.id))
		UserDefaults.standard.set(Array(seen), forKey: Self._seenKey)
	}
}

struct NewTag: View {
	@ObservedObject private var _whatsNew = WhatsNew.shared

	private let _page: SettingsPage?
	private let _setting: String?
	@State private var _wasVisible = false

	init(_ page: SettingsPage) { (_page, _setting) = (page, nil) }
	init(setting: String) { (_page, _setting) = (nil, setting) }

	private var _isNew: Bool {
		_setting.map(_whatsNew.isNew(setting:)) ?? _page.map(_whatsNew.isNew) ?? false
	}

	var body: some View {
		if _isNew {
			Text(.localized("NEW"))
				.font(.caption2.weight(.heavy))
				.foregroundStyle(.white)
				.padding(.horizontal, 6)
				.padding(.vertical, 2)
				.background(NullSignStyle.accent, in: Capsule())
				// Lists also build rows that never reach the screen
				.onGeometryChange(for: Bool.self) {
					UIScreen.main.bounds.insetBy(dx: 0, dy: 80).intersects($0.frame(in: .global))
				} action: {
					if $0 { _wasVisible = true }
				}
				.onDisappear {
					if _wasVisible { _setting.map(_whatsNew.markSeen(setting:)) }
				}
		}
	}
}
