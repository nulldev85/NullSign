//
//  AppShelves.swift
//  NullSign
//

import Foundation
import Combine
import AltSourceKit

/// One category of the Apps page: how many apps it has and the ones up front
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
	@Published private(set) var recent: [AppShelf.Entry] = []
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
			recent = result.recent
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
		var entry: AppShelf.Entry
		var date: Date
		var rank: Int
		var copies = 1
	}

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
		var candidates: [AppCategory: [String: Candidate]] = [:]
		// Some sources date their apps years ahead
		let latest = Date().addingTimeInterval(86_400)

		for catalog in catalogs {
			for app in catalog.repository.apps where !SourceCollections.isHidden(app, in: catalog.repository, hidden: hidden) {
				let match = classifier.match(app)
				counts[match.category, default: 0] += 1

				let date = app.currentDate?.date ?? .distantPast
				let candidate = Candidate(
					entry: AppShelf.Entry(app: app, source: catalog.repository, sourceName: catalog.name, sourceURL: catalog.url),
					date: date > latest ? .distantPast : date,
					rank: match.rank
				)
				// Every build of an app shares one spot, taken by its newest
				let key = match.brand ?? app.id?.lowercased() ?? app.currentName.lowercased()
				guard var known = candidates[match.category]?[key] else {
					candidates[match.category, default: [:]][key] = candidate
					continue
				}
				known.copies += 1
				if candidate.date > known.date {
					known.entry = candidate.entry
					known.date = candidate.date
				}
				candidates[match.category]?[key] = known
			}
		}

		let shelves = AppCategory.allCases.compactMap { category -> AppShelf? in
			guard let count = counts[category], let apps = candidates[category] else { return nil }
			let top = apps.values.sorted(by: _isMorePopular).prefix(3).map(\.entry)
			return AppShelf(category: category, count: count, top: top)
		}
		let recent = candidates.values
			.flatMap(\.values)
			.filter { $0.date > .distantPast }
			.sorted { $0.date == $1.date ? _name($0) < _name($1) : $0.date > $1.date }
			.prefix(8)
			.map(\.entry)
		return (shelves, recent)
	}

	/// Well-known apps, then whatever most sources carry, then the newest
	nonisolated private static func _isMorePopular(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
		if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
		if lhs.copies != rhs.copies { return lhs.copies > rhs.copies }
		if lhs.date != rhs.date { return lhs.date > rhs.date }
		return _name(lhs) < _name(rhs)
	}

	nonisolated private static func _name(_ candidate: Candidate) -> String { candidate.entry.app.currentName }
}
