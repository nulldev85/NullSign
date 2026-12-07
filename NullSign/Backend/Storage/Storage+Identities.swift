//
//  Storage+Identities.swift
//  NullSign
//

import Foundation

struct AppIdentity: Identifiable {
	let identifier: String
	let app: AppInfoPresentable
	let isInstalled: Bool

	var id: String { identifier }
}

extension Storage {
	/// Whether the identifier editor suggests other copies' identifiers.
	static let libraryIdentifiersKey = "NullSign.libraryIdentifiers"

	private var _usesLibraryIdentifiers: Bool {
		UserDefaults.standard.object(forKey: Self.libraryIdentifiersKey) as? Bool ?? true
	}

	/// Copies of the same app, matched by original bundle identifier only.
	/// Names and sources aren't unique, so matching on them mixed up
	/// unrelated apps.
	func identities(for app: AppInfoPresentable) -> [AppIdentity] {
		guard _usesLibraryIdentifiers, let key = Self._bundleKey(of: app) else { return [] }
		return Self._ranked(getAllApps().filter { Self._bundleKey(of: $0) == key })
	}

	/// Signing a fresh import under this keeps it updating the copy already on the device.
	func previousIdentifier(for app: AppInfoPresentable) -> String? {
		guard !app.isSigned, let key = Self._bundleKey(of: app) else { return nil }

		let signed = ((try? context.fetch(Signed.fetchRequest())) ?? []).filter { Self._bundleKey(of: $0) == key }
		guard Set(signed.compactMap(\.identifier)).count > 1 else { return signed.first?.identifier }
		return Self._ranked(signed).first?.identifier
	}

	private static func _ranked(_ apps: [AppInfoPresentable]) -> [AppIdentity] {
		var installed: [String: Bool] = [:]
		var seen: Set<String> = []

		return apps
			.compactMap { app -> AppIdentity? in
				guard let identifier = app.identifier, !identifier.isEmpty else { return nil }

				let isInstalled = installed[identifier] ?? (InstalledAppState.current(for: identifier) != nil)
				installed[identifier] = isInstalled
				return AppIdentity(identifier: identifier, app: app, isInstalled: isInstalled)
			}
			.sorted { lhs, rhs in
				if lhs.isInstalled != rhs.isInstalled { return lhs.isInstalled }
				if lhs.app.isSigned != rhs.app.isSigned { return lhs.app.isSigned }
				return (lhs.app.date ?? .distantPast) > (rhs.app.date ?? .distantPast)
			}
			.filter { seen.insert($0.identifier).inserted }
	}

	private static func _bundleKey(of app: AppInfoPresentable) -> String? {
		app.originalIdentifier ?? app.identifier
	}
}
