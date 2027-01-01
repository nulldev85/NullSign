//
//  AppShelves.swift
//  NullSign
//

import Foundation
import Combine
import AltSourceKit

/// One category of the Apps page: how many apps it has and the most popular ones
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

	/// One listing of an app
	private struct Candidate {
		let catalog: Int
		let app: Int
		let date: Date
		let version: String?

		/// Sources are free to put any date on anything, so version numbers
		/// decide when they count the same thing
		func isNewer(than other: Candidate) -> Bool {
			switch AppClassifier.compareVersions(version, other.version) {
			case .orderedDescending?: return true
			case .orderedAscending?: return false
			default: return date > other.date
			}
		}
	}

	/// Every listing of an app, with the latest one to show for it
	private struct Listing {
		var latest: Candidate
		let name: String
		let rank: Int
		var category: AppCategory
		var copies = 1
		let identity: Set<String>
	}

	nonisolated private static let _topCount = 3
	/// An older one than this hasn't been updated recently, whatever the other says
	nonisolated private static let _twinGap: TimeInterval = 30 * 86_400
	/// How many the Recently Updated list shows
	nonisolated static let recentCount = 8

	/// Sources list every version and tweak of an app on its own, so the same
	/// name and bundle ID come up a lot
	private struct Classifier {
		typealias Result = (match: AppClassifier.Match, identity: Set<String>)
		/// Opening a category sorts the same apps the card just did
		private final class Memory: @unchecked Sendable {
			private let _lock = NSLock()
			private var _results: [String: Result] = [:]

			var results: [String: Result] {
				get { _lock.withLock { _results } }
				set { _lock.withLock { if newValue.count > _results.count { _results = newValue } } }
			}
		}

		private static let _memory = Memory()
		private var _known = Classifier._memory.results

		func save() { Self._memory.results = _known }

		mutating func classify(_ app: ASRepository.App) -> Result {
			let isTV = app.isTVBuild
			let key = "\(app.id ?? "")|\(app.name ?? "")|\(app.category ?? "")|\(isTV)"
			if let result = _known[key] { return result }
			let match = AppClassifier.match(
				name: app.currentName,
				bundleID: app.id,
				subtitle: app.subtitle,
				description: app.localizedDescription ?? app.description,
				sourceCategory: app.category
			)
			let result = (match, AppClassifier.identity(name: app.currentName, bundleID: app.id, match: match, isTV: isTV))
			_known[key] = result
			return result
		}
	}

	nonisolated static func filter(_ repositories: [ASRepository], to category: AppCategory) -> [ASRepository] {
		var classifier = Classifier()
		defer { classifier.save() }
		return repositories.compactMap { repository in
			var filtered = repository
			filtered.apps = repository.apps.filter { classifier.classify($0).match.category == category }
			return filtered.apps.isEmpty ? nil : filtered
		}
	}

	nonisolated private static func _sort(_ catalogs: [Catalog], hidden: Set<String>) -> (shelves: [AppShelf], recent: [AppShelf.Entry]) {
		var classifier = Classifier()
		defer { classifier.save() }
		var counts: [AppCategory: Int] = [:]
		var listings: [Listing?] = []
		var indexes: [String: Int] = [:]
		// Where a listing went when it turned out to be the same app as another
		var merged: [Int] = []
		func current(_ index: Int) -> Int {
			var index = index
			while merged[index] != index {
				merged[index] = merged[merged[index]]
				index = merged[index]
			}
			return index
		}
		// Some sources date their apps years ahead
		let tomorrow = Date().addingTimeInterval(86_400)

		for (catalogIndex, catalog) in catalogs.enumerated() {
			for (appIndex, app) in catalog.repository.apps.enumerated()
			where !SourceCollections.isHidden(app, in: catalog.repository, hidden: hidden) {
				let (match, identity) = classifier.classify(app)
				counts[match.category, default: 0] += 1

				let date = app.currentDate?.date ?? .distantPast
				var listing = Listing(
					latest: Candidate(
						catalog: catalogIndex,
						app: appIndex,
						date: date > tomorrow ? .distantPast : date,
						version: app.currentVersion
					),
					name: app.currentName,
					rank: match.rank,
					category: match.category,
					identity: identity
				)

				// Can be more than one, when this has the name of one and the bundle ID of another
				let same = Set(identity.compactMap { indexes[$0].map(current) }).sorted()
				for index in same {
					guard let known = listings[index] else { continue }
					listing.copies += known.copies
					if !listing.latest.isNewer(than: known.latest) {
						listing.latest = known.latest
						listing.category = known.category
					}
				}

				let index: Int
				if let first = same.first {
					index = first
					listings[first] = listing
					for other in same.dropFirst() {
						listings[other] = nil
						merged[other] = first
					}
				} else {
					index = listings.count
					listings.append(listing)
					merged.append(index)
				}
				for key in identity { indexes[key] = index }
			}
		}

		func entry(_ listing: Listing) -> AppShelf.Entry {
			let catalog = catalogs[listing.latest.catalog]
			return AppShelf.Entry(
				app: catalog.repository.apps[listing.latest.app],
				source: catalog.repository,
				sourceName: catalog.name,
				sourceURL: catalog.url
			)
		}

		let apps = listings.compactMap { $0 }
		/// The cards only have room for one of each app, that's the one for this device
		func phoneBuild(of listing: Listing) -> Int? {
			listing.identity.lazy
				.filter { $0.hasPrefix(AppClassifier.tvPrefix) }
				.compactMap { indexes[String($0.dropFirst(AppClassifier.tvPrefix.count))].map(current) }
				.first
		}
		func hasPhoneBuild(_ listing: Listing) -> Bool { phoneBuild(of: listing) != nil }
		let popular = Dictionary(grouping: apps.filter { !hasPhoneBuild($0) }.sorted(by: _isMorePopular), by: \.category)
		let shelves = AppCategory.allCases.compactMap { category -> AppShelf? in
			guard let count = counts[category], let apps = popular[category] else { return nil }
			return AppShelf(category: category, count: count, top: apps.prefix(_topCount).map(entry))
		}
		// An app's build for this device and its Apple TV build, both ways
		var twins: [Int: Int] = [:]
		for (index, listing) in listings.enumerated() {
			guard let listing, let phone = phoneBuild(of: listing) else { continue }
			twins[index] = phone
			twins[phone] = index
		}
		let newest = listings.indices
			.filter { listings[$0].map { $0.latest.date > .distantPast } ?? false }
			.sorted {
				let (lhs, rhs) = (listings[$0]!, listings[$1]!)
				return lhs.latest.date == rhs.latest.date ? _isMorePopular(lhs, rhs) : lhs.latest.date > rhs.latest.date
			}
		var recent: [AppShelf.Entry] = []
		var listed: Set<Int> = []
		// The apps on the card are left out of the list, so it needs spares
		for index in newest where recent.count < recentCount + _topCount {
			guard let listing = listings[index], listed.insert(index).inserted else { continue }
			recent.append(entry(listing))
			// The two come right after each other, or sources with lots of new
			// apps push the second one out
			guard
				let twin = twins[index], let other = listings[twin],
				listing.latest.date.timeIntervalSince(other.latest.date) < _twinGap,
				listed.insert(twin).inserted
			else { continue }
			recent.append(entry(other))
		}
		return (shelves, recent)
	}

	/// Well-known apps, then whatever sources list most, then the newest
	nonisolated private static func _isMorePopular(_ lhs: Listing, _ rhs: Listing) -> Bool {
		if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
		if lhs.copies != rhs.copies { return lhs.copies > rhs.copies }
		if lhs.latest.date != rhs.latest.date { return lhs.latest.date > rhs.latest.date }
		return lhs.name < rhs.name
	}
}
