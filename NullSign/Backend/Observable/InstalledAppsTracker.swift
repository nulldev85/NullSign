//
//  InstalledAppsTracker.swift
//  NullSign
//

import Foundation
import SwiftUI
import UIKit

struct InstalledAppRecord: Codable, Identifiable, Equatable, Sendable {
	let bundleID: String
	var name: String
	var versionLabel: String?
	var platformRaw: String
	var certificateExpiration: Date?
	var installedAt: Date

	var id: String { bundleID }
	var platform: AppPlatform { AppPlatform(rawValue: platformRaw) ?? .iOS }
}

/// Tracks apps installed on this device: records every successful NullSign
/// install immediately (surviving Automatic Cleanup deletion of the signed IPA)
/// and verifies installed status off-main via `InstalledAppState`.
@MainActor
final class InstalledAppsTracker: ObservableObject {
	static let shared = InstalledAppsTracker()

	@Published private(set) var installedBundleIDs: Set<String> = []
	@Published private(set) var records: [InstalledAppRecord] = []

	private static let _recordsKey = "NullSign.installedAppRecords.v1"
	private static let _dismissedKey = "NullSign.dismissedInstalledIDs.v1"
	private var _dismissedBundleIDs: Set<String> = []
	private var _iconCache: [String: UIImage] = [:]
	private var _refreshGeneration = 0

	private static var _iconsDirectory: URL {
		URL.applicationSupportDirectory.appendingPathComponent("InstalledAppIcons", isDirectory: true)
	}

	private init() {
		if let dismissed = UserDefaults.standard.stringArray(forKey: Self._dismissedKey) {
			_dismissedBundleIDs = Set(dismissed)
		}
		if let data = UserDefaults.standard.data(forKey: Self._recordsKey),
		   let saved = try? JSONDecoder().decode([InstalledAppRecord].self, from: data) {
			records = saved.filter { !_dismissedBundleIDs.contains($0.bundleID) }
			installedBundleIDs = Set(records.map(\.bundleID))
		}
	}

	func isInstalled(_ bundleID: String?) -> Bool {
		guard let bundleID, !bundleID.isEmpty, !_dismissedBundleIDs.contains(bundleID) else { return false }
		return installedBundleIDs.contains(bundleID)
	}

	/// Records a successful install right away so the Installed filter updates
	/// immediately without waiting for LaunchServices placeholder lag.
	func recordInstall(_ app: AppInfoPresentable) {
		guard let bundleID = app.identifier, !bundleID.isEmpty else { return }

		if _dismissedBundleIDs.remove(bundleID) != nil {
			_persistDismissed()
		}

		let cert = Storage.shared.getCertificate(from: app)
		let record = InstalledAppRecord(
			bundleID: bundleID,
			name: app.name ?? bundleID,
			versionLabel: app.versionLabel ?? app.version,
			platformRaw: app.platform.rawValue,
			certificateExpiration: cert?.expiration,
			installedAt: Date()
		)

		records.removeAll { $0.bundleID == bundleID }
		records.insert(record, at: 0)
		installedBundleIDs.insert(bundleID)
		_persistRecords()

		if let appDir = Storage.shared.getAppDirectory(for: app) {
			_snapshotIcon(from: appDir, bundleID: bundleID)
		}
	}

	/// Removes an app from the Installed tab on the first swipe and keeps it
	/// hidden until NullSign installs it again.
	func dismiss(bundleID: String) {
		guard !bundleID.isEmpty else { return }
		_dismissedBundleIDs.insert(bundleID)
		records.removeAll { $0.bundleID == bundleID }
		installedBundleIDs.remove(bundleID)
		_iconCache.removeValue(forKey: bundleID)
		try? FileManager.default.removeItem(at: _iconURL(for: bundleID))
		_persistRecords()
		_persistDismissed()
	}

	func removeRecord(bundleID: String) {
		dismiss(bundleID: bundleID)
	}

	func iconImage(for bundleID: String) -> UIImage? {
		if let cached = _iconCache[bundleID] {
			return cached
		}
		let url = _iconURL(for: bundleID)
		guard let image = UIImage(contentsOfFile: url.path) else { return nil }
		_iconCache[bundleID] = image
		return image
	}

	/// Queries iOS off-main for every Library bundle ID and every recorded
	/// install, updating `installedBundleIDs` and pruning uninstalled records
	/// only when LaunchServices confirms it can query external apps reliably.
	func refresh(libraryBundleIDs: [String]) {
		_refreshGeneration += 1
		let generation = _refreshGeneration
		let currentRecords = records
		let dismissed = _dismissedBundleIDs
		let candidateIDs = Array(Set(libraryBundleIDs + currentRecords.map(\.bundleID)))
			.filter { !$0.isEmpty && !dismissed.contains($0) }

		Task.detached(priority: .utility) {
			let now = Date()
			let canQueryExternal = InstalledAppState.canQueryExternalApps()

			var liveStates: [String: InstalledAppState] = [:]
			var confirmedIDs: Set<String> = []
			for id in candidateIDs {
				if let state = InstalledAppState.current(for: id) {
					liveStates[id] = state
					confirmedIDs.insert(id)
				} else if InstalledAppState.isInstalledInWorkspace(for: id) == true {
					confirmedIDs.insert(id)
				}
			}

			var updatedRecords: [InstalledAppRecord] = []

			for var record in currentRecords {
				if record.platform == .tvOS {
					// Apple TV apps aren't in this iPhone's LaunchServices.
					updatedRecords.append(record)
					confirmedIDs.insert(record.bundleID)
					continue
				}

				if confirmedIDs.contains(record.bundleID) {
					if let state = liveStates[record.bundleID], let v = state.version, !v.isEmpty {
						if let b = state.build, !b.isEmpty, b != v {
							record.versionLabel = "\(v) (\(b))"
						} else {
							record.versionLabel = v
						}
					}
					updatedRecords.append(record)
				} else if !canQueryExternal || now.timeIntervalSince(record.installedAt) < 15 {
					// Keep recorded installs when iOS restricts external LaunchServices
					// queries, or during the brief post-install settle window.
					updatedRecords.append(record)
					confirmedIDs.insert(record.bundleID)
				}
			}

			await MainActor.run { [weak self] in
				guard let self, generation == self._refreshGeneration else { return }
				if self.installedBundleIDs != confirmedIDs {
					self.installedBundleIDs = confirmedIDs
				}
				if self.records != updatedRecords {
					let removed = Set(self.records.map(\.bundleID)).subtracting(updatedRecords.map(\.bundleID))
					for id in removed {
						self._iconCache.removeValue(forKey: id)
						try? FileManager.default.removeItem(at: self._iconURL(for: id))
					}
					self.records = updatedRecords
					self._persistRecords()
				}
			}
		}
	}

	private func _persistRecords() {
		if let data = try? JSONEncoder().encode(records) {
			UserDefaults.standard.set(data, forKey: Self._recordsKey)
		}
	}

	private func _persistDismissed() {
		UserDefaults.standard.set(Array(_dismissedBundleIDs), forKey: Self._dismissedKey)
	}

	private func _iconURL(for bundleID: String) -> URL {
		let safe = bundleID.replacingOccurrences(of: "/", with: "_")
		return Self._iconsDirectory.appendingPathComponent("\(safe).png")
	}

	private func _snapshotIcon(from appDir: URL, bundleID: String) {
		let destURL = _iconURL(for: bundleID)
		Task.detached(priority: .utility) {
			let isPad = await MainActor.run { UIDevice.current.userInterfaceIdiom == .pad }
			guard let info = NSDictionary(contentsOf: appDir.appendingPathComponent("Info.plist")) as? [String: Any] else { return }

			var resolved: UIImage?
			let files = PhoneIconSelection.files(in: info, isPad: isPad)
			for file in files {
				let candidate = appDir.appendingPathComponent(file)
				if let img = UIImage(contentsOfFile: candidate.path), img.size.width > 1 {
					resolved = img
					break
				}
			}
			if resolved == nil, let img = appIcon(in: appDir), img.size.width > 1 {
				resolved = img
			}

			guard let image = resolved, let data = image.pngData() else { return }
			try? FileManager.default.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
			try? data.write(to: destURL, options: .atomic)

			await MainActor.run { [weak self] in
				self?._iconCache[bundleID] = image
				self?.objectWillChange.send()
			}
		}
	}
}
