//
//  AppsHomeView.swift
//  NullSign
//

import SwiftUI
import NimbleViews
import NimbleExtensions

/// The Apps page: every source's apps in one place, sorted by what they're for
struct AppsHomeView: View {
	@ObservedObject private var _model = AppShelves.shared
	@ObservedObject var viewModel: SourcesViewModel
	@AppStorage("NullSign.appsCategory") private var _category = AppCategory.social

	let sources: [AltSource]
	let onRefresh: () async -> Void
	let onOpenCategory: (AppCategory) -> Void
	let onOpenAll: () -> Void
	let onOpenApp: (AppShelf.Entry) -> Void

	private var _failed: Bool {
		_model.hasLoaded && viewModel.isFinished && sources.allSatisfy { viewModel.sources[$0] == nil }
	}

	var body: some View {
		ScrollView {
			Group {
				if !_model.shelves.isEmpty {
					VStack(alignment: .leading, spacing: 28) {
						CategoryCard(shelves: _model.shelves, selection: $_category, onOpenCategory: onOpenCategory, onOpenApp: onOpenApp)
						let recent = _model.recent(besides: _model.shelves.first { $0.category == _category } ?? _model.shelves.first)
						if !recent.isEmpty { _recentList(recent) }
					}
					.padding(.horizontal, 16)
				} else if _failed {
					SourceEmptyState(
						icon: "exclamationmark.arrow.triangle.2.circlepath",
						title: .localized("Couldn't load apps"),
						message: .localized("The source returned no data. Check your connection, or that the source is still online, then try again."),
						actionTitle: .localized("Retry")
					) {
						Task { await onRefresh() }
					}
					.padding(.top, 80)
				} else {
					NBSkeletonList()
				}
			}
			.frame(maxWidth: 700)
			.frame(maxWidth: .infinity)
			.padding(.top, 12)
			.padding(.bottom, 24)
		}
		.refreshable { await onRefresh() }
		.onAppear { _model.show(sources) }
		.onChange(of: sources) { _model.show($0) }
	}

	private func _recentList(_ recent: [AppShelf.Entry]) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline) {
				Text(.localized("Recently Updated"))
					.font(.roundedUI(.title2, weight: .heavy))
					.foregroundStyle(.white)
					.accessibilityAddTraits(.isHeader)
				Spacer(minLength: 8)
				Button(.localized("See All"), action: onOpenAll)
					.font(.roundedUI(.body, weight: .medium))
					.foregroundStyle(NullSignStyle.accent)
			}
			.padding(.horizontal, 4)

			VStack(spacing: 0) {
				ForEach(recent) { entry in
					AppShelfRow(entry: entry, showsDivider: entry.id != recent.last?.id) { onOpenApp(entry) }
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 6)
			.nullSignSurface()
		}
	}
}

/// Switches between the tab's two pages from where a title would be
struct SourcesPageTitles: View {
	enum Page: CaseIterable {
		case apps, sources

		var title: String {
			switch self {
			case .apps: .localized("Apps")
			case .sources: .localized("Sources")
			}
		}
	}

	let selection: Page
	let onSelect: (Page) -> Void

	var body: some View {
		HStack(spacing: 16) {
			ForEach(Page.allCases, id: \.self) { page in
				Button {
					guard page != selection else { return }
					NBHaptic.tap()
					onSelect(page)
				} label: {
					// The bar doesn't grow with the text size, so neither do these
					Text(page.title)
						.font(.roundedUI(size: 28, weight: .heavy))
						.foregroundStyle(page == selection ? Color.white : Color.white.opacity(0.38))
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityAddTraits(page == selection ? .isSelected : [])
			}
		}
		.fixedSize()
	}
}
