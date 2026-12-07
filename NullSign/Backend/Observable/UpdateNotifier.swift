//
//  UpdateNotifier.swift
//  NullSign
//

import Foundation
import Combine
import BackgroundTasks
import UserNotifications
import UIKit

/// Sends local notifications when new updates are found for apps in your
/// Library (or NullSign itself) and schedules periodic background refreshes.
@MainActor
final class UpdateNotifier: ObservableObject {
	static let shared = UpdateNotifier()

	static let enabledKey = "NullSign.notifyForAppUpdates"
	static let actionKey = "nullsignAction"
	static let openUpdatesAction = "openUpdates"
	static let backgroundRefreshID = "com.elmat.NullSign.background.refresh"

	private static let _notifiedKey = "NullSign.notifiedUpdateVersions.v1"
	private static let _selfKey = "__nullsign_self__"

	@Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

	private var _cancellables = Set<AnyCancellable>()
	private var _notifiedVersions: [String: String] = [:]

	var isEnabled: Bool {
		UserDefaults.standard.bool(forKey: Self.enabledKey)
	}

	private init() {
		_notifiedVersions = UserDefaults.standard.dictionary(forKey: Self._notifiedKey) as? [String: String] ?? [:]

		Publishers.Merge(
			AppUpdateChecker.shared.$updates.dropFirst().map { _ in }.eraseToAnyPublisher(),
			SelfUpdateManager.shared.$available.dropFirst().map { _ in }.eraseToAnyPublisher()
		)
		.debounce(for: .seconds(1.5), scheduler: RunLoop.main)
		.sink { [weak self] in
			self?._evaluatePendingUpdates()
		}
		.store(in: &_cancellables)

		refreshAuthorizationStatus()
	}

	func refreshAuthorizationStatus() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			Task { @MainActor [weak self] in
				self?.authorizationStatus = settings.authorizationStatus
			}
		}
	}

	func handleToggleChanged(enabled: Bool) {
		if enabled {
			_notifiedVersions.removeAll()
			_persistNotifiedVersions()
			Task {
				let granted = await requestPermissionIfNeeded()
				scheduleBackgroundRefreshIfEnabled()
				if granted {
					_evaluatePendingUpdates()
				}
			}
		} else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundRefreshID)
		}
	}

	func sendTestNotification() {
		Task {
			let granted = await requestPermissionIfNeeded()
			guard granted else { return }

			let center = UNUserNotificationCenter.current()
			if center.delegate == nil {
				center.delegate = DownloadManager.shared
			}

			let content = UNMutableNotificationContent()
			content.title = String.localized("Update Notifications Enabled")
			content.body = String.localized("You'll get notified here when newer versions of your apps show up.")
			content.sound = .default
			content.userInfo = [Self.actionKey: Self.openUpdatesAction]

			let request = UNNotificationRequest(
				identifier: "nullsign.updates.test.\(UUID().uuidString)",
				content: content,
				trigger: nil
			)
			try? await center.add(request)
		}
	}

	func requestPermissionIfNeeded() async -> Bool {
		let center = UNUserNotificationCenter.current()
		let settings = await center.notificationSettings()
		authorizationStatus = settings.authorizationStatus

		switch settings.authorizationStatus {
		case .authorized, .provisional, .ephemeral:
			return true
		case .notDetermined:
			let granted = (try? await center.requestAuthorization(
				options: [.alert, .sound, .badge, .providesAppNotificationSettings]
			)) ?? false
			refreshAuthorizationStatus()
			return granted
		case .denied:
			return false
		@unknown default:
			return false
		}
	}

	func scheduleBackgroundRefreshIfEnabled() {
		guard isEnabled else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundRefreshID)
			return
		}

		let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshID)
		request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 60 * 60)
		try? BGTaskScheduler.shared.submit(request)
	}

	func performBackgroundCheck() async {
		guard isEnabled else { return }

		let sources = Storage.shared.getSources()
		if !sources.isEmpty {
			await SourcesViewModel.shared.fetchSources(sources, refresh: true)
		}
		await SelfUpdateManager.shared.checkIfNeeded()
		// Allow AppUpdateChecker's 300ms debounce to finish recomputing.
		try? await Task.sleep(nanoseconds: 600_000_000)
		_evaluatePendingUpdates()
	}

	private func _currentUpdateMap() -> [(key: String, name: String, version: String)] {
		var items: [(key: String, name: String, version: String)] = []
		if let selfRelease = SelfUpdateManager.shared.available {
			items.append((Self._selfKey, "NullSign", selfRelease.label))
		}
		for update in AppUpdateChecker.shared.updates {
			items.append((update.id, update.name, update.best.versionLabel))
		}
		return items
	}

	private func _seedCurrentUpdates() {
		for item in _currentUpdateMap() {
			_notifiedVersions[item.key] = item.version
		}
		_persistNotifiedVersions()
	}

	private func _evaluatePendingUpdates() {
		guard isEnabled else { return }

		let current = _currentUpdateMap()
		let currentKeys = Set(current.map(\.key))
		// Prune resolved updates so a future update for the same app notifies again.
		_notifiedVersions = _notifiedVersions.filter { currentKeys.contains($0.key) }

		let fresh = current.filter { _notifiedVersions[$0.key] != $0.version }
		guard !fresh.isEmpty else {
			_persistNotifiedVersions()
			return
		}

		for item in fresh {
			_notifiedVersions[item.key] = item.version
		}
		_persistNotifiedVersions()

		Task {
			let settings = await UNUserNotificationCenter.current().notificationSettings()
			authorizationStatus = settings.authorizationStatus
			guard settings.authorizationStatus == .authorized
				|| settings.authorizationStatus == .provisional
				|| settings.authorizationStatus == .ephemeral
			else {
				return
			}
			_postNotification(for: fresh)
		}
	}

	private func _postNotification(for items: [(key: String, name: String, version: String)]) {
		let center = UNUserNotificationCenter.current()
		if center.delegate == nil {
			center.delegate = DownloadManager.shared
		}

		let content = UNMutableNotificationContent()
		content.sound = .default
		content.userInfo = [Self.actionKey: Self.openUpdatesAction]

		if items.count == 1, let item = items.first {
			content.title = String.localized("Update Available")
			content.body = String.localized("%@ %@ is ready to install.", arguments: item.name, item.version)
		} else {
			content.title = String.localized("%lld Updates Available", arguments: items.count)
			let names = items.prefix(3).map(\.name)
			if items.count > 3 {
				let more = items.count - 3
				content.body = "\(names.joined(separator: ", ")) +\(more) more ready to install."
			} else {
				content.body = "\(names.joined(separator: ", ")) are ready to install."
			}
		}

		let request = UNNotificationRequest(
			identifier: "nullsign.updates.\(UUID().uuidString)",
			content: content,
			trigger: nil
		)
		center.add(request)
	}

	private func _persistNotifiedVersions() {
		UserDefaults.standard.set(_notifiedVersions, forKey: Self._notifiedKey)
	}
}
