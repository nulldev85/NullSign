//
//  SourceAppActions.swift
//  NullSign
//

import SwiftUI
import Combine
import CoreData
import AltSourceKit

struct LibraryCopy: Equatable {
	let uuid: String
	let isSigned: Bool
	let isOffloaded: Bool
	let version: String
	let isSameFile: Bool

	@MainActor var app: AppInfoPresentable? { Storage.shared.app(withUuid: uuid) }
	var downloadTitle: String { .localized(isSameFile ? "Download Again" : "Download") }
}

/// What's in the library, read once. Every app in a source looks itself up here.
@MainActor
final class LibraryIndex {
	static let shared = LibraryIndex()

	struct Entry {
		let uuid: String
		/// Lowercased
		let name: String?
		let identifier: String?
		let originalIdentifier: String?
		let version: String
		let isSigned: Bool
		let isTV: Bool
		let origin: AppOrigin?
	}

	let changed = PassthroughSubject<Void, Never>()
	private var _entries: [Entry]?
	private var _changes: Set<AnyCancellable> = []

	var entries: [Entry] {
		if let _entries { return _entries }
		let origins = AppOrigins.shared.all
		let entries = Storage.shared.getAllApps().compactMap { app -> Entry? in
			guard let uuid = app.uuid else { return nil }
			return Entry(
				uuid: uuid,
				name: app.name?.lowercased(),
				identifier: app.identifier,
				originalIdentifier: app.originalIdentifier,
				version: app.version ?? "",
				isSigned: app.isSigned,
				isTV: app.platform == .tvOS,
				origin: origins[uuid]
			)
		}
		_entries = entries
		return entries
	}

	private init() {
		NotificationCenter.default
			.publisher(for: .NSManagedObjectContextObjectsDidChange, object: Storage.shared.context)
			.filter(AppUpdateChecker.touchesLibrary)
			.map { _ in }
			.merge(with: NotificationCenter.default.publisher(for: AppOrigins.didChange).map { _ in })
			.receive(on: DispatchQueue.main)
			.sink { [weak self] in
				self?._entries = nil
				self?.changed.send()
			}
			.store(in: &_changes)
	}
}

@MainActor
enum SourceAppActions {
	/// For menus, Version History has all of them
	static func versions(of app: ASRepository.App) -> [ASRepository.App.Version?] {
		app.versions.flatMap { $0.isEmpty ? nil : $0.prefix(20).map { Optional($0) } } ?? [nil]
	}

	static func title(of version: ASRepository.App.Version?, in app: ASRepository.App) -> String {
		version?.version ?? app.currentVersion ?? ""
	}

	static func download(_ app: ASRepository.App, from sourceID: String?, version: ASRepository.App.Version?) {
		DownloadManager.shared.startDownload(for: app, from: sourceID, version: version)
	}

	static func copyURL(_ app: ASRepository.App, version: ASRepository.App.Version?) {
		UIPasteboard.general.string = (version?.downloadURL ?? app.currentDownloadUrl)?.absoluteString
	}

	static func gitHubPage(of app: ASRepository.App, in repository: ASRepository) -> URL? {
		GitHubSource(repository)?.page(for: app.id)
	}

	static func openAppStore(_ bundleID: String) {
		AppStoreHelper.openAppStore(for: bundleID) { result in
			if case .failure(let error) = result { Toast.error(error.localizedDescription) }
		}
	}

	static func libraryCopy(of app: ASRepository.App) -> LibraryCopy? {
		let name = app.currentName.lowercased()

		let copies = LibraryIndex.shared.entries.compactMap { item -> LibraryCopy? in
			let origin = item.origin
			let isSameFile = origin?.downloadURL != nil && origin?.downloadURL == app.currentDownloadUrl
			let isSameApp = app.id.map { !$0.isEmpty && ($0 == item.originalIdentifier || $0 == item.identifier || (app.bundleID == nil && $0 == origin?.appID)) } ?? false
			guard
				isSameFile || isSameApp || item.name == name,
				isSameFile || app.isForSamePlatform(asTVCopy: item.isTV, origin: origin)
			else { return nil }
			return LibraryCopy(
				uuid: item.uuid,
				isSigned: item.isSigned,
				isOffloaded: AppOffload.shared.contains(uuid: item.uuid),
				version: AppUpdateChecker.installedVersion(source: origin?.version, bundle: item.version),
				isSameFile: isSameFile
			)
		}
		return copies.max { lhs, rhs in
			if lhs.isSameFile != rhs.isSameFile { return rhs.isSameFile }
			if AppUpdateChecker.isNewerVersion(rhs.version, than: lhs.version) { return true }
			if AppUpdateChecker.isNewerVersion(lhs.version, than: rhs.version) { return false }
			return !lhs.isSigned && rhs.isSigned
		}
	}

	static func sign(_ app: AppInfoPresentable) {
		Presentation.afterDismiss {
			let host = UIHostingController(rootView: SigningView(app: app).environment(\.managedObjectContext, Storage.shared.context))
			host.modalPresentationStyle = .fullScreen
			UIApplication.topViewController()?.present(host, animated: true)
		}
	}

	static func hide(_ app: ASRepository.App, in repository: ASRepository?) {
		let collections = SourceCollections.shared
		guard let key = collections.hide(app, in: repository) else { return }
		Toast.undo(.localized("Hid %@", arguments: app.currentName), systemImage: "eye.slash", restore: {
			collections.setHidden([key], hidden: false)
		}, commit: {})
	}
}

struct SourceAppMenu: View {
	@ObservedObject private var _collections = SourceCollections.shared

	let app: ASRepository.App
	let repository: ASRepository
	let sourceID: String?
	var updateKey: String?

	var body: some View {
		if let copy = SourceAppActions.libraryCopy(of: app) {
			Button(copy.downloadTitle, systemImage: "arrow.down.circle") {
				SourceAppActions.download(app, from: sourceID, version: nil)
			}
			Button(.localized("View in Library"), systemImage: "square.grid.2x2") {
				TabSelectionObserver.shared.navigateToLibraryWithHighlight(uuid: copy.uuid)
			}
		}

		let isFavorite = _collections.isFavorite(app, in: repository)
		Button(isFavorite ? .localized("Unfavorite") : .localized("Favorite"), systemImage: isFavorite ? "star.slash" : "star") {
			_collections.toggleFavorite(app, in: repository)
		}

		if let bundleID = app.bundleID {
			Button(.localized("View on App Store"), systemImage: "bag") {
				SourceAppActions.openAppStore(bundleID)
			}
		}

		if let page = SourceAppActions.gitHubPage(of: app, in: repository) {
			Button(.localized("Open in GitHub"), systemImage: "arrow.up.forward.app") {
				UIApplication.shared.open(page)
			}
		}

		Menu {
			ForEach(Array(SourceAppActions.versions(of: app).enumerated()), id: \.offset) { _, version in
				Button(SourceAppActions.title(of: version, in: app), systemImage: "arrow.down") {
					SourceAppActions.download(app, from: sourceID, version: version)
				}
			}
		} label: {
			Label(.localized("Previous Versions"), systemImage: "square.and.arrow.down.on.square")
		}

		Menu {
			ForEach(Array(SourceAppActions.versions(of: app).enumerated()), id: \.offset) { _, version in
				Button(SourceAppActions.title(of: version, in: app), systemImage: "doc.on.clipboard") {
					SourceAppActions.copyURL(app, version: version)
				}
			}
		} label: {
			Label(.localized("Copy Download URLs"), systemImage: "list.bullet")
		}

		if let bundleID = app.id {
			Section {
				if _collections.isHidden(app, in: repository) {
					Button(.localized("Unhide"), systemImage: "eye") {
						_collections.unhide(app, in: repository)
					}
				} else {
					Menu {
						Button(.localized("In This Source"), systemImage: "eye.slash") {
							SourceAppActions.hide(app, in: repository)
						}
						Button(.localized("In All Sources"), systemImage: "eye.slash.circle") {
							SourceAppActions.hide(app, in: nil)
						}
					} label: {
						Label(.localized("Hide App"), systemImage: "eye.slash")
					}
				}
				if let key = updateKey ?? AppUpdateChecker.shared.key(for: app) {
					let isIgnored = SkippedUpdatesManager.shared.isIgnored(key)
					Button(
						isIgnored ? .localized("Resume Updates") : .localized("Ignore Updates"),
						systemImage: isIgnored ? "bell" : "bell.slash"
					) {
						SkippedUpdatesManager.shared.toggle(key)
					}
				}
			}
		}
	}
}
