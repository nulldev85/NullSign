//
//  AppUpdateChecker.swift
//  NullSign
//

import Foundation
import Combine
import CoreData
import AltSourceKit

struct AppUpdate: Identifiable, Sendable {
	struct Candidate: Identifiable, Hashable, Sendable {
		let sourceID: String
		let sourceName: String
		let repository: ASRepository
		let app: ASRepository.App

		var id: String { sourceID + "/" + app.currentUniqueId }
		var version: String { app.currentVersion ?? "" }
		/// The source's build for its current version.
		var build: String? { app.currentAppVersion?.build }
		/// "2.0.0 (55)", or the version alone when the source gives no build.
		var versionLabel: String { app.currentVersionLabel ?? version }

		static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
		func hash(into hasher: inout Hasher) { hasher.combine(id) }

		func matches(_ pin: AppOrigin) -> Bool {
			sourceID == pin.source && app.name == pin.name
		}
	}

	let id: String
	let name: String
	let installedVersion: String
	/// The installed version with its build, "2.0.0 (53)".
	let installedVersionLabel: String
	let libraryUUID: String
	let libraryUUIDs: [String]
	let candidates: [Candidate]
	let isPinned: Bool
	/// No candidate is the listing the app came from, and they're more than
	/// one app (often different tweaked builds sharing a bundle ID), so the
	/// user picks rather than NullSign.
	var isAmbiguous: Bool = false

	var best: Candidate { candidates[0] }

	func scoped(to sourceIDs: Set<String>) -> AppUpdate? {
		let scoped = candidates.filter { sourceIDs.contains($0.sourceID) }
		guard !scoped.isEmpty else { return nil }
		return AppUpdate(
			id: id,
			name: name,
			installedVersion: installedVersion,
			installedVersionLabel: installedVersionLabel,
			libraryUUID: libraryUUID,
			libraryUUIDs: libraryUUIDs,
			candidates: scoped,
			isPinned: isPinned && scoped[0].id == best.id,
			isAmbiguous: isAmbiguous && Set(scoped.map { $0.app.name ?? "" }).count > 1
		)
	}
}

@MainActor
final class AppUpdateChecker: ObservableObject {
	static let shared = AppUpdateChecker()
	static let newestKey = "NullSign.updateToNewest"
	static let singleSourceKey = "NullSign.updateSingleSourceDirectly"
	static let launchCheckKey = "NullSign.checkUpdatesOnLaunch"
	static let groupKey = "NullSign.groupUpdatesByApp"
	static let updateAllKey = "NullSign.showsUpdateAll"

	@Published private(set) var updates: [AppUpdate] = []
	@Published private(set) var pins: [String: AppOrigin]

	private var _libraryKeys: Set<String> = []
	private var _byLibraryUUID: [String: AppUpdate] = [:]
	private var _sourceIDs: [String: String] = [:]
	private var _didPrune = false
	private var _task: Task<Void, Never>?
	private var _cancellables = Set<AnyCancellable>()
	private let _trigger = PassthroughSubject<Void, Never>()

	private static let _pinsKey = "NullSign.updatePins"
	/// For an Apple TV app whose iPhone version is in the library as well,
	/// under the same bundle ID
	nonisolated private static let _tvSuffix = " (tvOS)"

	var updateCount: Int { updates.count }

	private init() {
		pins = UserDefaults.standard.data(forKey: Self._pinsKey)
			.flatMap { try? JSONDecoder().decode([String: AppOrigin].self, from: $0) } ?? [:]

		let library = NotificationCenter.default
			.publisher(for: .NSManagedObjectContextObjectsDidChange, object: Storage.shared.context)
			.filter(Self.touchesLibrary)
			.map { _ in }

		Publishers.MergeMany(
			SourcesViewModel.shared.$sources.map { _ in }.eraseToAnyPublisher(),
			library.eraseToAnyPublisher(),
			NotificationCenter.default.publisher(for: .skippedUpdatesChanged).map { _ in }.eraseToAnyPublisher(),
			NotificationCenter.default.publisher(for: AppOrigins.didChange).map { _ in }.eraseToAnyPublisher(),
			SourceCollections.shared.$hiddenApps.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
			_trigger.eraseToAnyPublisher()
		)
		.debounce(for: .milliseconds(300), scheduler: RunLoop.main)
		.sink { [weak self] in self?._recompute() }
		.store(in: &_cancellables)
	}

	// MARK: Queries

	func update(for app: AppInfoPresentable) -> AppUpdate? {
		app.uuid.flatMap { _byLibraryUUID[$0] }
	}

	func updates(in sourceIDs: Set<String>) -> [AppUpdate] {
		updates.compactMap { $0.scoped(to: sourceIDs) }
	}

	func key(for app: ASRepository.App) -> String? {
		let ids = [app.id, app.realIdentifier].compactMap { $0 }
		if app.isTVBuild, let key = ids.map({ $0 + Self._tvSuffix }).first(where: _libraryKeys.contains) { return key }
		return ids.first(where: _libraryKeys.contains)
	}

	func libraryApp(for update: AppUpdate) -> AppInfoPresentable? {
		Storage.shared.app(withUuid: update.libraryUUID)
	}

	/// Where a download came from: its source, app and release (the current
	/// one when no version is given). Pass the source it was started from when
	/// known: an app listed in several sources would otherwise be credited to
	/// whichever one was indexed last.
	func origin(for app: ASRepository.App, source: String? = nil, version: ASRepository.App.Version? = nil) -> AppOrigin? {
		let release = version ?? app.currentAppVersion
		return (source ?? _sourceIDs[app.currentUniqueId]).map {
			AppOrigin(
				source: $0,
				appID: app.id,
				name: app.name,
				version: release?.version ?? app.currentVersion,
				build: release?.build
			)
		}
	}

	// MARK: Actions

	func isAutomatic(_ update: AppUpdate) -> Bool {
		let defaults = UserDefaults.standard
		if update.isPinned { return true }
		// Never swap one tweaked build of an app for another on its own.
		if update.isAmbiguous { return false }
		return defaults.bool(forKey: Self.newestKey)
			|| (update.candidates.count == 1 && defaults.object(forKey: Self.singleSourceKey) as? Bool ?? true)
	}

	/// False when the caller should show the picker
	@discardableResult
	func autoUpdate(_ update: AppUpdate) -> Bool {
		guard isAutomatic(update) else { return false }
		startUpdate(update.best, for: update)
		return true
	}

	/// Downloads an update, signs it and asks to install it. It's signed like
	/// the copy it replaces, or with the signing defaults when there's no
	/// signed copy left. Without a certificate it waits in the library.
	@discardableResult
	func startUpdate(_ candidate: AppUpdate.Candidate, for update: AppUpdate?) -> Download? {
		let download = DownloadManager.shared.startDownload(for: candidate.app, from: candidate.sourceID)
		download?.replacesLibraryUUID = update.flatMap(Self._signedCopy(of:))
		if download?.replacesLibraryUUID == nil, AutoSignManager.canSign { download?.action = .install }
		return download
	}

	/// The update that offers this source app, if any.
	func update(offering app: ASRepository.App) -> AppUpdate? {
		updates.first { $0.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId } }
	}

	func update(withID id: String) -> AppUpdate? {
		updates.first { $0.id == id }
	}

	/// The signed copy an update replaces: the newest copy when it's signed,
	/// else any signed copy.
	private static func _signedCopy(of update: AppUpdate) -> String? {
		let copies = update.libraryUUIDs.compactMap(Storage.shared.app(withUuid:))
		return (copies.first { $0.uuid == update.libraryUUID && $0.isSigned } ?? copies.first { $0.isSigned })?.uuid
	}

	func pin(_ candidate: AppUpdate.Candidate?, for key: String) {
		pins[key] = candidate.map {
			AppOrigin(source: $0.sourceID, appID: $0.app.id, name: $0.app.name, version: nil)
		}
		UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: Self._pinsKey)
		_trigger.send()
	}

	func isPinned(_ candidate: AppUpdate.Candidate, for key: String) -> Bool {
		pins[key].map(candidate.matches) ?? false
	}

	// MARK: Compute

	func recompute() async {
		_recompute()
		await _task?.value
	}

	private func _recompute() {
		let sources = SourcesViewModel.shared.sources.compactMap { source, repo in
			source.identifier.map { SourceSnapshot(id: $0, name: source.name ?? repo.name ?? "", repository: repo) }
		}
		let origins = AppOrigins.shared.all
		// Builds are read from each bundle here, on the main actor, before the
		// compute runs detached.
		// NullSign's own copies in the library are leftovers of past updates,
		// not the NullSign that's running. Its updates come from the NullSign
		// update card, which compares against the running version.
		let ownIdentifiers: Set<String> = [SelfUpdateManager.sourceBundleIdentifier, Bundle.main.bundleIdentifier ?? ""]
		let library = Storage.shared.getAllApps()
			.compactMap { LibraryEntry($0, origins: origins) }
			.filter { !ownIdentifiers.contains($0.key) }

		if !_didPrune, !library.isEmpty {
			_didPrune = true
			let uuids = Set(library.map(\.uuid))
			AppOrigins.shared.prune(keeping: uuids)
			AppOffload.shared.prune(keeping: uuids)
		}

		let input = Input(
			sources: sources,
			library: library,
			ignored: SkippedUpdatesManager.shared.bundleIDs,
			hidden: SourceCollections.shared.hiddenApps,
			pins: pins
		)

		_task?.cancel()
		_task = Task {
			let result = await Task.detached(priority: .utility) { Self._compute(input) }.value
			guard !Task.isCancelled else { return }

			_sourceIDs = result.sourceIDs
			_libraryKeys = result.libraryKeys
			_byLibraryUUID = result.updates.reduce(into: [:]) { map, update in
				for uuid in update.libraryUUIDs { map[uuid] = update }
			}
			updates = result.updates
		}
	}

	nonisolated static func touchesLibrary(_ note: Notification) -> Bool {
		[NSInsertedObjectsKey, NSDeletedObjectsKey, NSUpdatedObjectsKey].contains { key in
			(note.userInfo?[key] as? Set<NSManagedObject>)?.contains { $0 is Signed || $0 is Imported } == true
		}
	}

	private struct SourceSnapshot: Sendable {
		let id: String
		let name: String
		let repository: ASRepository
	}

	private struct LibraryEntry: Sendable {
		let uuid: String
		let key: String
		let name: String
		let isTV: Bool
		let version: String
		/// CFBundleVersion from the app's own Info.plist.
		let bundleBuild: String?
		let origin: AppOrigin?

		var installedVersion: String { AppUpdateChecker.installedVersion(source: origin?.version, bundle: version) }

		/// The build of the installed release: the source's, when the download
		/// recorded it, else the bundle's. A version typed in when signing
		/// replaces the build as well, so the bundle's build only counts while
		/// its version is the release's.
		var installedBuild: String? {
			if let origin, let build = origin.build, !build.isEmpty, origin.version == installedVersion {
				return build
			}
			return version == installedVersion ? bundleBuild : nil
		}

		var installedVersionLabel: String {
			guard let build = installedBuild, !build.isEmpty, build != installedVersion else { return installedVersion }
			return "\(installedVersion) (\(build))"
		}

		init?(_ app: AppInfoPresentable, origins: [String: AppOrigin]) {
			guard
				let uuid = app.uuid,
				let identifier = app.originalIdentifier ?? app.identifier, !identifier.isEmpty,
				let version = app.version
			else {
				return nil
			}
			let origin = origins[uuid]
			let appID = origin?.appID ?? ""
			self.uuid = uuid
			// Nightly builds count in dates, so they only compare with each other
			self.key = GitHubSource.isNightly(appID) ? appID : identifier
			self.name = app.name ?? identifier
			self.isTV = app.platform == .tvOS
			self.version = version
			self.bundleBuild = app.bundleBuild
			self.origin = origin
		}
	}

	private struct Input: Sendable {
		let sources: [SourceSnapshot]
		let library: [LibraryEntry]
		let ignored: Set<String>
		let hidden: Set<String>
		let pins: [String: AppOrigin]
	}

	private struct Output: Sendable {
		let updates: [AppUpdate]
		let sourceIDs: [String: String]
		let libraryKeys: Set<String>
	}

	private struct Group {
		let id: String
		let key: String
		let entries: [LibraryEntry]
		let top: LibraryEntry
		var candidates: [AppUpdate.Candidate] = []
	}

	nonisolated private static func _compute(_ input: Input) -> Output {
		// The iPhone and Apple TV builds of an app update on their own
		let phoneKeys = Set(input.library.filter { !$0.isTV }.map(\.key))
		func id(_ entry: LibraryEntry) -> String {
			entry.isTV && phoneKeys.contains(entry.key) ? entry.key + _tvSuffix : entry.key
		}
		var groups: [String: Group] = Dictionary(grouping: input.library, by: id).mapValues { entries in
			let top = entries.max {
				isNewerRelease($1.installedVersion, build: $1.installedBuild, than: $0.installedVersion, installedBuild: $0.installedBuild)
			}!
			return Group(id: id(top), key: top.key, entries: entries, top: top)
		}

		var keysByAppID: [String: [String]] = [:]
		for group in groups.values {
			for id in Set([group.key] + group.entries.compactMap(\.origin?.appID)) {
				keysByAppID[id, default: []].append(group.id)
			}
		}

		var sourceIDs: [String: String] = [:]
		for source in input.sources {
			for app in source.repository.apps {
				sourceIDs[app.currentUniqueId] = source.id

				guard
					let keys = app.id.flatMap({ keysByAppID[$0] }),
					!SourceCollections.isHidden(app, in: source.repository, hidden: input.hidden)
				else { continue }

				let candidate = AppUpdate.Candidate(sourceID: source.id, sourceName: source.name, repository: source.repository, app: app)
				for key in keys {
					guard let top = groups[key]?.top, app.isForSamePlatform(asTVCopy: top.isTV, origin: top.origin) else { continue }
					groups[key]?.candidates.append(candidate)
				}
			}
		}

		let updates = groups.values.compactMap { group -> AppUpdate? in
			let ignored = input.ignored.contains(group.key) || input.ignored.contains(group.id) || group.entries.contains { $0.origin?.appID.map(input.ignored.contains) == true }
			guard !ignored else { return nil }

			// Follow the listing the newest copy came from. Sources often list
			// several tweaked builds of one app under the same bundle ID, so
			// matching on the bundle ID alone can swap one for another.
			let pin = input.pins[group.id]
			var pool = group.candidates
			var isAmbiguous = false
			if let origin = group.top.origin, let name = origin.name {
				let sameListing = pool.filter { $0.sourceID == origin.source && $0.app.name == name }
				let sameName = pool.filter { $0.app.name == name }
				if !sameListing.isEmpty {
					pool = sameListing
				} else if !sameName.isEmpty {
					pool = sameName
				} else {
					isAmbiguous = Set(pool.map { $0.app.name ?? "" }).count > 1
				}
			} else {
				// Imported from a file: the bundle ID is all there is to go on.
				isAmbiguous = Set(pool.map { $0.app.name ?? "" }).count > 1
			}
			// A source the user pinned for this app always counts.
			if let pin, !pool.contains(where: { $0.matches(pin) }) {
				pool += group.candidates.filter { $0.matches(pin) }
			}

			var seen: Set<String> = []
			var candidates = pool
				.filter {
					isNewerRelease($0.version, build: $0.build, than: group.top.installedVersion, installedBuild: group.top.installedBuild)
						&& seen.insert($0.id).inserted
				}
				.sorted(by: _isPreferred)

			let pinnedExists = pin.map { pin in group.candidates.contains { $0.matches(pin) } } ?? false
			if let pin, pinnedExists {
				guard let index = candidates.firstIndex(where: { $0.matches(pin) }) else { return nil }
				candidates.insert(candidates.remove(at: index), at: 0)
			}

			guard !candidates.isEmpty else { return nil }

			return AppUpdate(
				id: group.id,
				name: group.top.name,
				installedVersion: group.top.installedVersion,
				installedVersionLabel: group.top.installedVersionLabel,
				libraryUUID: group.top.uuid,
				libraryUUIDs: group.entries.map(\.uuid),
				candidates: candidates,
				isPinned: pinnedExists,
				isAmbiguous: isAmbiguous && !pinnedExists && Set(candidates.map { $0.app.name ?? "" }).count > 1
			)
		}
		.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

		return Output(updates: updates, sourceIDs: sourceIDs, libraryKeys: Set(groups.keys))
	}

	nonisolated private static func _isPreferred(_ lhs: AppUpdate.Candidate, _ rhs: AppUpdate.Candidate) -> Bool {
		if isNewerRelease(lhs.version, build: lhs.build, than: rhs.version, installedBuild: rhs.build) { return true }
		if isNewerRelease(rhs.version, build: rhs.build, than: lhs.version, installedBuild: lhs.build) { return false }
		return (lhs.app.currentDate?.date ?? .distantPast) > (rhs.app.currentDate?.date ?? .distantPast)
	}

	// MARK: Versions

	/// Whether a release is newer, NullSign's way: the version decides, and
	/// when the versions match the build does, since every build of an app can
	/// share a version and each still counts as an update. With either build
	/// unknown, matching versions are the same release.
	nonisolated static func isNewerRelease(_ version: String, build: String?, than installed: String, installedBuild: String?) -> Bool {
		if isNewerVersion(version, than: installed) { return true }
		if isNewerVersion(installed, than: version) { return false }
		guard
			let build, !build.isEmpty, build != version,
			let installedBuild, !installedBuild.isEmpty, installedBuild != installed
		else {
			return false
		}
		return build.compare(installedBuild, options: [.numeric, .caseInsensitive]) == .orderedDescending
	}

	// Compares leading version numbers first ("254.0"), and when those match,
	// compares any trailing tweak/mod version segments present on both sides
	// (e.g. "254.0 (mod 12.9)" vs "254.0 (mod 13.0)" or "19.45.1-3.0.4" vs "19.45.1-3.0.5").
	nonisolated static func isNewerVersion(_ new: String, than old: String) -> Bool {
		let lhsGroups = _versionGroups(new)
		let rhsGroups = _versionGroups(old)
		let pairCount = min(lhsGroups.count, rhsGroups.count)

		for groupIndex in 0..<pairCount {
			let lhs = lhsGroups[groupIndex]
			let rhs = rhsGroups[groupIndex]
			for i in 0..<max(lhs.count, rhs.count) {
				let a = i < lhs.count ? lhs[i] : 0
				let b = i < rhs.count ? rhs[i] : 0
				if a != b { return a > b }
			}
		}
		return _prerelease(old).lexicographicallyPrecedes(_prerelease(new))
	}

	/// "5.0b6" comes after "5.0b5" and before "5.0"
	nonisolated private static func _prerelease(_ version: String) -> [Int] {
		let suffix = #"(?i)^[^0-9]*[0-9.]+[-_ ]?(alpha|beta|rc|[ab](?=[0-9]))(?![a-z])[-_. ]?[0-9]*"#
		guard let match = version.range(of: suffix, options: .regularExpression) else { return [3, 0] }
		let ending = version[match].trimmingPrefix { !$0.isNumber }.lowercased()
		let stage = ending.contains("rc") ? 2 : ending.contains("b") ? 1 : 0
		return [stage, Int(ending.reversed().prefix(while: \.isNumber).reversed().map(String.init).joined()) ?? 0]
	}

	// Tweaked builds misreport their bundle version, so the source's wins if it has a number.
	nonisolated static func installedVersion(source: String?, bundle: String) -> String {
		guard let source, source.contains(where: { $0.isASCII && $0.isNumber }) else { return bundle }
		return source
	}

	nonisolated private static func _versionGroups(_ version: String) -> [[Int]] {
		var groups: [[Int]] = []
		var index = version.startIndex

		while index < version.endIndex {
			guard version[index].isASCII && version[index].isNumber else {
				index = version.index(after: index)
				continue
			}

			let start = index
			while index < version.endIndex,
				  (version[index].isASCII && version[index].isNumber) || version[index] == "." {
				index = version.index(after: index)
			}

			let components = version[start..<index]
				.split(separator: ".")
				.compactMap { Int($0) }
			if !components.isEmpty {
				groups.append(components)
			}
		}

		return groups
	}
}

// MARK: - Signer badge (NullSign)
extension AppUpdateChecker {
	/// Apps with an update, NullSign's own among them, each counted once.
	func signerBadgeCount(selfUpdateAvailable: Bool) -> Int {
		let ownAlreadyCounted = updates.contains { $0.id == SelfUpdateManager.sourceBundleIdentifier }
		return updateCount + (selfUpdateAvailable && !ownAlreadyCounted ? 1 : 0)
	}
}
