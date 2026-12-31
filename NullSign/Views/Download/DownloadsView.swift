//
//  DownloadsView.swift
//  NullSign
//

import SwiftUI
import CoreData
import NimbleViews

struct DownloadsView: View {
	@ObservedObject private var _manager = DownloadManager.shared
	@ObservedObject private var _history = DownloadHistory.shared
	@ObservedObject private var _navigator = DownloadsNavigator.shared

	@State private var _search = ""
	@State private var _filter = Filter.all
	@State private var _editMode = EditMode.inactive
	@State private var _selection = Set<String>()
	@State private var _isAddingURL = false
	@ObservedObject private var _colors = IconColors.shared
	/// Asking the library for this is a fetch, too slow for every redraw
	@State private var _library: Set<String> = []

	private var _isEditing: Bool { _editMode.isEditing }
	private var _isEmpty: Bool { _manager.downloads.isEmpty && _history.records.isEmpty }

	var body: some View {
		NBNavigationView(.localized("Downloads")) {
			List(selection: _isEditing ? $_selection : nil) {
				if !_isEmpty { _card }
			}
			.listStyle(.plain)
			.environment(\.defaultMinListRowHeight, 0)
			.scrollContentBackground(.hidden)
			.pinnedSearch(text: $_search, prompt: .localized("Search"))
			.overlay { _empty }
			.nullSignPage()
			.tabPage()
			.toolbar { _toolbar }
			.environment(\.editMode, $_editMode)
			.selectionActionBar(isActive: _isEditing && !_selection.isEmpty, actions: _selectionActions)
			.animation(.smooth, value: _manager.downloads.map(\.id))
			.animation(.smooth, value: _history.records.map(\.id))
			.animation(.smooth, value: _isEditing)
			.urlImportAlert(isPresented: $_isAddingURL)
		}
		.onAppear {
			_navigator.isPageVisible = true
			_library = Storage.shared.libraryUUIDs
		}
		.onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: Storage.shared.context)) { _ in
			_library = Storage.shared.libraryUUIDs
		}
		.onDisappear { _navigator.isPageVisible = false }
		.onChange(of: _manager.failedDownloads.isEmpty) { isEmpty in
			if !isEmpty, _navigator.isPageVisible { _navigator.acknowledgeFailures() }
		}
		.onChange(of: _isEmpty) { if $0 { _endEditing() } }
	}
}

// MARK: - Content
private extension DownloadsView {
	enum Filter: CaseIterable, FolderTab {
		case all, active, finished, failed

		var title: String {
			switch self {
			case .all: .localized("All")
			case .active: .localized("Active")
			case .finished: .localized("Completed")
			case .failed: .localized("Failed")
			}
		}

		var systemImage: String {
			switch self {
			case .all: "tray.full"
			case .active: "arrow.down.circle"
			case .finished: "checkmark.circle"
			case .failed: "exclamationmark.triangle"
			}
		}
	}

	/// Everything on the card, top to bottom
	struct Row: Identifiable {
		enum Kind {
			case summary
			case active(Download)
			case label(String, count: Int)
			case record(DownloadRecord)
			case empty
		}

		/// Not a plain string, or the list would let people select the labels too
		struct ID: Hashable { let value: String }

		let id: ID
		let kind: Kind

		init(_ id: String, _ kind: Kind) {
			self.id = ID(value: id)
			self.kind = kind
		}

		var height: CGFloat {
			switch kind {
			case .summary: 180
			case .active, .record: 72
			case .label: 38
			case .empty: 150
			}
		}
	}

	func _matches(_ name: String, _ source: String? = nil) -> Bool {
		_search.isEmpty || [name, source].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(_search) }
	}

	var _downloads: [Download] {
		guard _filter == .all || _filter == .active else { return [] }
		return _manager.downloads.filter { _matches($0.fileName) }
	}

	var _failedRecords: [DownloadRecord] {
		guard _filter == .all || _filter == .failed else { return [] }
		return _history.records.filter { $0.failed && _matches($0.fileName, $0.sourceName) }
	}

	var _finishedRecords: [DownloadRecord] {
		guard _filter == .all || _filter == .finished else { return [] }
		return _history.records.filter { !$0.failed && _matches($0.fileName, $0.sourceName) }
	}

	func _count(_ filter: Filter) -> Int {
		switch filter {
		case .all: _manager.downloads.count + _history.records.count
		case .active: _manager.downloads.count
		case .finished: _history.records.count { !$0.failed }
		case .failed: _history.records.count(where: \.failed)
		}
	}

	/// The top of each tab. Searching doesn't change these, or the color would
	/// follow along with every letter.
	func _icons(_ filter: Filter) -> [CardIcon] {
		let limit = IconColors.limit
		let active = _manager.downloads.prefix(limit).compactMap { CardIcon(url: $0.iconURL) }
		func records(failed: Bool) -> [CardIcon] {
			_history.records.lazy.filter { $0.failed == failed }.prefix(limit).map { CardIcon(record: $0) }
		}
		switch filter {
		case .all: return Array((active + records(failed: true) + records(failed: false)).prefix(limit))
		case .active: return active
		case .finished: return records(failed: false)
		case .failed: return records(failed: true)
		}
	}

	var _rows: [Row] {
		var rows: [Row] = []

		let downloads = _downloads
		if !downloads.isEmpty, !_isEditing, _search.isEmpty { rows.append(Row("summary", .summary)) }
		rows += downloads.map { Row($0.id, .active($0)) }

		let failed = _failedRecords
		if !failed.isEmpty, _filter == .all {
			rows.append(Row("label.failed", .label(.localized("Failed"), count: failed.count)))
		}
		rows += failed.map { Row($0.id, .record($0)) }

		let days = Dictionary(grouping: _finishedRecords) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
		for (day, records) in days {
			rows.append(Row("label.\(day.timeIntervalSince1970)", .label(Self._dayFormatter.string(from: day), count: records.count)))
			rows += records.map { Row($0.id, .record($0)) }
		}

		return rows.isEmpty ? [Row("empty", .empty)] : rows
	}

	@ViewBuilder
	var _card: some View {
		let rows = _rows
		let places = FolderCardRows(heights: rows.map(\.height))
		let style = FolderCardStyle(tabs: Filter.allCases, selection: _filter, palette: _colors.palette(for: _icons(_filter)))

		FolderCardHeader(tabs: Filter.allCases, selection: $_filter, count: _count) { filter in
			FolderCardDetail(text: _count(filter).formatted())
		}
		.folderCardHeader(style, rows: places)
		.loadsIconColors(Filter.allCases.map(_icons))

		ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
			_rowView(row, isLastOfGroup: _endsGroup(rows, at: index), style: style, place: places[index])
		}
	}

	func _endsGroup(_ rows: [Row], at index: Int) -> Bool {
		guard index + 1 < rows.count else { return true }
		if case .label = rows[index + 1].kind { return true }
		return false
	}

	@ViewBuilder
	func _rowView(_ row: Row, isLastOfGroup: Bool, style: FolderCardStyle, place: FolderCardRows.Place) -> some View {
		let divider: CGFloat? = isLastOfGroup ? nil : 68
		switch row.kind {
		case .summary:
			DownloadsHero(downloads: _manager.downloads)
				.folderCardRow(style, at: place)
		case .active(let download):
			ActiveDownloadRow(download: download, isEditing: _isEditing) { _select(download.id) }
				.folderCardRow(style, at: place, dividerInset: divider)
				.tag(download.id)
		case .label(let title, let count):
			NullSignSectionLabel(title: title, count: count)
				.folderCardRow(style, at: place, padding: 10)
		case .record(let record):
			DownloadHistoryRow(record: record, isEditing: _isEditing, isInLibrary: _library.contains(record.libraryUUID ?? ""), onSelect: { _select(record.id) }) {
				_remove([record])
			}
			.folderCardRow(style, at: place, dividerInset: divider)
			.tag(record.id)
		case .empty:
			NullSignEmptyState(
				systemImage: _search.isEmpty ? "tray" : "magnifyingglass",
				title: _search.isEmpty ? .localized("Nothing Here") : .localized("No Results"),
				message: ""
			)
			.folderCardRow(style, at: place)
		}
	}

	@ViewBuilder
	var _empty: some View {
		if _isEmpty {
			NBContentUnavailable(
				.localized("No Downloads"),
				systemImage: "arrow.down.circle",
				description: .localized("Apps you download or import show up here.")
			) {
				Button { TabSelectionObserver.shared.open(.sources) } label: { RowPill(title: .localized("Browse Sources")) }
					.buttonStyle(.plain)
			}
		}
	}

	static let _dayFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateStyle = .medium
		formatter.doesRelativeDateFormatting = true
		return formatter
	}()
}

// MARK: - Toolbar
private extension DownloadsView {
	@ToolbarContentBuilder
	var _toolbar: some ToolbarContent {
		ToolbarItem(placement: .topBarLeading) {
			if _isEditing {
				HStack(spacing: 12) {
					Button(.localized("Done"), action: _endEditing)
					Button(_isAllSelected ? .localized("Deselect All") : .localized("Select All")) {
						_selection = _isAllSelected ? [] : _visibleIDs
					}
				}
			} else if !_isEmpty {
				Button(.localized("Edit")) { _editMode = .active }
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if !_isEditing {
				Menu {
					Button(.localized("Import from Files"), systemImage: "folder") { FR.importAppsFromFiles() }
					Button(.localized("Import from URL"), systemImage: "globe") { _isAddingURL = true }
				} label: {
					Image(systemName: "plus").accessibilityLabel(String.localized("Add"))
				}
			}
		}

		ToolbarItem(placement: .topBarTrailing) {
			if !_isEditing {
				Menu { _menu } label: {
					Image(systemName: "ellipsis").accessibilityLabel(String.localized("Options"))
				}
			}
		}
	}

	@ViewBuilder
	var _menu: some View {
		let failed = _history.records.filter(\.failed)
		let finished = _history.records.filter { !$0.failed }

		Section {
			if failed.contains(where: \.canRetry) {
				Button(.localized("Retry All Failed"), systemImage: "arrow.clockwise") {
					failed.filter(\.canRetry).forEach(_manager.restart)
				}
			}
		}
		Section {
			if !finished.isEmpty {
				Button(.localized("Clear Completed"), systemImage: "checkmark.circle") { _remove(finished) }
			}
			if !failed.isEmpty {
				Button(.localized("Clear Failed"), systemImage: "exclamationmark.circle") { _remove(failed) }
			}
			if !finished.isEmpty, !failed.isEmpty {
				Button(.localized("Clear History"), systemImage: "trash", role: .destructive) {
					Confirmation.clearHistory.ask(.localized("Clear History"), button: .localized("Clear")) { _remove(_history.records) }
				}
			}
		}
		Section {
			Button(.localized("Settings"), systemImage: "gearshape") {
				Presentation.afterDismiss { AppNavigationManager.shared.open(.downloadSettings, in: .settings) }
			}
		}
	}
}

// MARK: - Selection
private extension DownloadsView {
	var _visibleIDs: Set<String> {
		Set(_downloads.map(\.id) + (_failedRecords + _finishedRecords).map(\.id))
	}

	var _isAllSelected: Bool { !_visibleIDs.isEmpty && _selection.isSuperset(of: _visibleIDs) }

	var _selectionActions: [SelectionBarAction] {
		let downloads = _manager.downloads.filter { _selection.contains($0.id) }
		let records = _history.records.filter { _selection.contains($0.id) }
		let paused = downloads.filter { $0.phase == .paused }
		let pausable = downloads.filter(\.canPause)
		let restartable = records.filter(\.canRestart)
		var actions: [SelectionBarAction] = []

		if !pausable.isEmpty {
			actions.append(.init(title: .localized("Pause"), systemImage: "pause") {
				_finish { pausable.forEach { $0.pause() } }
			})
		} else if !paused.isEmpty {
			actions.append(.init(title: .localized("Resume"), systemImage: "play") {
				_finish { paused.forEach { $0.resume() } }
			})
		}
		actions.append(.init(
			title: records.allSatisfy(\.failed) ? .localized("Retry") : .localized("Download Again"),
			systemImage: "arrow.clockwise",
			enabled: !restartable.isEmpty
		) {
			_finish { restartable.forEach(_manager.restart) }
		})
		let canCancel = downloads.contains(where: \.canCancel)
		actions.append(.init(title: .localized("Remove"), systemImage: "trash", role: .destructive, enabled: canCancel || !records.isEmpty) {
			let confirmation: Confirmation = canCancel ? .cancelDownloads : .clearHistory
			confirmation.ask(.localized("Remove %lld Downloads?", arguments: _selection.count), button: .localized("Remove")) {
				_finish {
					downloads.filter(\.canCancel).forEach(_manager.cancelDownload)
					if !records.isEmpty { _remove(records) }
				}
			}
		})
		return actions
	}

	func _finish(_ work: () -> Void) {
		work()
		_endEditing()
	}

	func _endEditing() {
		_editMode = .inactive
		_selection = []
	}

	func _select(_ id: String) {
		_editMode = .active
		_selection = [id]
	}

	func _remove(_ records: [DownloadRecord]) {
		_manager.dismissRecent(records)
		_history.remove(records)
	}
}
