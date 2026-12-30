//
//  AppShelves.swift
//  NullSign
//

import Foundation
import Combine
import AltSourceKit

/// One category of the Apps page: how many apps it has and its latest releases
struct AppShelf: Identifiable, Sendable {
	struct Entry: Identifiable, Sendable {
		let app: ASRepository.App
		let source: ASRepository
		let sourceName: String?
		let sourceURL: URL?

		var id: String { "\(source.id ?? sourceName ?? "")|\(app.currentUniqueId)" }

		var subtitle: String {
			[app.currentVersionLabel, sourceName]
				.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
				.filter { !$0.isEmpty }
				.joined(separator: " • ")
		}
	}

	let category: AppCategory
	let count: Int
	let top: [Entry]

	var id: AppCategory { category }
}

/// Sorts the apps of every source into categories, off the main thread and only
/// when the sources or hidden apps changed.
@MainActor
final class AppShelves: ObservableObject {
	static let shared = AppShelves()

	@Published private(set) var shelves: [AppShelf] = []
	/// A few more than the list shows, see `recent(besides:)`
	@Published private var _recent: [AppShelf.Entry] = []
	/// A load ran to its end, so having nothing to show means it failed
	@Published private(set) var hasLoaded = false

	private var _sources: [AltSource] = []
	private var _isBuilding = false
	private var _needsBuild = false
	private var _changes: Set<AnyCancellable> = []

	private init() {
		let viewModel = SourcesViewModel.shared

		// Sources land one by one, no need to sort everything again for each
		Publishers.Merge(
			viewModel.$sources.map { _ in },
			SourceCollections.shared.$hiddenApps.map { _ in }
		)
		.throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
		.receive(on: DispatchQueue.main)
		.sink { [weak self] in self?._build() }
		.store(in: &_changes)

		viewModel.$isFinished
			.dropFirst()
			.filter { $0 }
			.receive(on: DispatchQueue.main)
			.sink { [weak self] _ in self?.hasLoaded = true }
			.store(in: &_changes)
	}

	func show(_ sources: [AltSource]) {
		guard sources != _sources else { return }
		_sources = sources
		_build()
	}

	/// Never repeats an app that's on the card above it
	func recent(besides shelf: AppShelf?) -> [AppShelf.Entry] {
		let shown = Set(shelf?.top.map(\.id) ?? [])
		return Array(_recent.filter { !shown.contains($0.id) }.prefix(Self.recentCount))
	}

	private func _build() {
		guard !_isBuilding else {
			_needsBuild = true
			return
		}
		_isBuilding = true
		_needsBuild = false

		let loaded = SourcesViewModel.shared.sources
		let catalogs = _sources.compactMap { source in
			loaded[source].map { Catalog(repository: $0, name: source.name ?? $0.name, url: source.sourceURL) }
		}
		let hidden = SourceCollections.shared.hiddenApps

		Task {
			let result = await Task.detached(priority: .userInitiated) {
				Self._sort(catalogs, hidden: hidden)
			}.value
			shelves = result.shelves
			_recent = result.recent
			_isBuilding = false
			if _needsBuild { _build() }
		}
	}
}

// MARK: - Sorting
extension AppShelves {
	private struct Catalog: Sendable {
		let repository: ASRepository
		let name: String?
		let url: URL?
	}

	private struct Candidate {
		let catalog: Int
		let app: Int
		let date: Date
		let match: AppClassifier.Match
		let version: String
		let name: String
	}

	nonisolated private static let _topCount = 3
	/// How many the Recently Updated list shows
	nonisolated static let recentCount = 8

	/// Sources list every version and tweak of an app on its own, so the same
	/// name and bundle ID come up a lot
	private struct Classifier {
		private var _known: [String: AppClassifier.Match] = [:]

		mutating func match(_ app: ASRepository.App) -> AppClassifier.Match {
			let key = "\(app.id ?? "")|\(app.name ?? "")|\(app.category ?? "")"
			if let match = _known[key] { return match }
			let match = AppClassifier.match(
				name: app.currentName,
				bundleID: app.id,
				subtitle: app.subtitle,
				description: app.localizedDescription ?? app.description,
				sourceCategory: app.category
			)
			_known[key] = match
			return match
		}
	}

	nonisolated static func filter(_ repositories: [ASRepository], to category: AppCategory) -> [ASRepository] {
		var classifier = Classifier()
		return repositories.compactMap { repository in
			var filtered = repository
			filtered.apps = repository.apps.filter { classifier.match($0).category == category }
			return filtered.apps.isEmpty ? nil : filtered
		}
	}

	nonisolated private static func _sort(_ catalogs: [Catalog], hidden: Set<String>) -> (shelves: [AppShelf], recent: [AppShelf.Entry]) {
		var classifier = Classifier()
		var counts: [AppCategory: Int] = [:]
		var candidates: [Candidate] = []
		// Some sources date their apps years ahead
		let latest = Date().addingTimeInterval(86_400)

		for (catalogIndex, catalog) in catalogs.enumerated() {
			for (appIndex, app) in catalog.repository.apps.enumerated()
			where !SourceCollections.isHidden(app, in: catalog.repository, hidden: hidden) {
				let match = classifier.match(app)
				counts[match.category, default: 0] += 1
				let date = app.currentDate?.date ?? .distantPast
				candidates.append(Candidate(
					catalog: catalogIndex,
					app: appIndex,
					date: date > latest ? .distantPast : date,
					match: match,
					version: app.currentVersion ?? "",
					name: app.currentName
				))
			}
		}
		candidates.sort(by: _isNewer)

		var tops: [AppCategory: [AppShelf.Entry]] = [:]
		var recent: [AppShelf.Entry] = []
		// The apps on the card are left out of the list, so it needs spares
		let recentLimit = recentCount + _topCount
		var seen: Set<String> = []
		// Apple TV builds only show up when there's none for this device
		lazy var phoneApps = Set(candidates.lazy.filter { !AppClassifier.isTVBuild($0.name) }.map { AppClassifier.baseName($0.name) })

		for candidate in candidates {
			let category = candidate.match.category
			let needsTop = tops[category, default: []].count < _topCount
			let needsRecent = recent.count < recentLimit && candidate.date > .distantPast
			guard needsTop || needsRecent else {
				if tops.count == counts.count, tops.values.allSatisfy({ $0.count == _topCount }) { break }
				continue
			}
			if AppClassifier.isTVBuild(candidate.name), phoneApps.contains(AppClassifier.baseName(candidate.name)) { continue }

			let catalog = catalogs[candidate.catalog]
			let app = catalog.repository.apps[candidate.app]
			// Newest first, so whatever comes up again is an older or lesser copy
			let keys = AppClassifier.identity(name: app.currentName, bundleID: app.id, match: candidate.match)
			let isKnown = !seen.isDisjoint(with: keys)
			seen.formUnion(keys)
			guard !isKnown else { continue }

			let entry = AppShelf.Entry(app: app, source: catalog.repository, sourceName: catalog.name, sourceURL: catalog.url)
			if needsTop { tops[category, default: []].append(entry) }
			if needsRecent { recent.append(entry) }
		}

		let shelves = AppCategory.allCases.compactMap { category -> AppShelf? in
			guard let count = counts[category], let top = tops[category] else { return nil }
			return AppShelf(category: category, count: count, top: top)
		}
		return (shelves, recent)
	}

	/// Many sources give a whole batch one date, so well-known apps lead those
	nonisolated private static func _isNewer(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
		if lhs.date != rhs.date { return lhs.date > rhs.date }
		if lhs.match.rank != rhs.match.rank { return lhs.match.rank < rhs.match.rank }
		let versions = lhs.version.compare(rhs.version, options: .numeric)
		if versions != .orderedSame { return versions == .orderedDescending }
		return lhs.name < rhs.name
	}
}
