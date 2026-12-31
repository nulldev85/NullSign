//
//  CategoryCard.swift
//  NullSign
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

extension AppCategory: FolderTab {
	var title: String {
		switch self {
		case .social: .localized("Social")
		case .video: .localized("Video & Music")
		case .photo: .localized("Photo & Editing")
		case .games: .localized("Games")
		case .health: .localized("Health & Fitness")
		case .learning: .localized("Learning")
		case .tools: .localized("Tools")
		}
	}

	var systemImage: String {
		switch self {
		case .social: "person.2"
		case .video: "play.rectangle"
		case .photo: "camera"
		case .games: "gamecontroller"
		case .health: "heart"
		case .learning: "graduationcap"
		case .tools: "wrench.and.screwdriver"
		}
	}
}

// MARK: - Card
struct CategoryCard: View {
	let shelves: [AppShelf]
	@Binding var selection: AppCategory
	let onOpenCategory: (AppCategory) -> Void
	let onOpenApp: (AppShelf.Entry) -> Void

	var body: some View {
		FolderCard(tabs: shelves.map(\.category), selection: $selection, icons: _icons) { category in
			let top = _shelf(category)?.top ?? []
			ForEach(top) { entry in
				AppShelfRow(entry: entry, showsDivider: entry.id != top.last?.id) { onOpenApp(entry) }
			}
		} trailing: { category in
			Button {
				onOpenCategory(category)
			} label: {
				HStack(spacing: 5) {
					FolderCardDetail(text: .localized("%@ Apps", arguments: (_shelf(category)?.count ?? 0).formatted()))
					Image(systemName: "chevron.right")
						.font(.roundedUI(.footnote, weight: .heavy))
						.foregroundStyle(.white.opacity(0.62))
				}
				.padding(.vertical, 6)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.fixedSize()
		}
	}

	private func _icons(_ category: AppCategory) -> [CardIcon] {
		(_shelf(category)?.top ?? []).compactMap(\.icon)
	}

	private func _shelf(_ category: AppCategory) -> AppShelf? {
		shelves.first { $0.category == category }
	}
}

extension AppShelf.Entry {
	/// For the color of the card it's on
	var icon: CardIcon? {
		CardIcon(
			url: app.iconURL,
			relativeTo: sourceURL,
			fallbackAssetName: SourceBundledIcon.assetName(forBundleIdentifier: app.id)
		)
	}
}

// MARK: - Recently updated
struct RecentAppsCard: View {
	let entries: [AppShelf.Entry]
	let onOpenApp: (AppShelf.Entry) -> Void

	@ObservedObject private var _colors = IconColors.shared

	var body: some View {
		let icons = entries.compactMap(\.icon)

		VStack(spacing: 0) {
			ForEach(entries) { entry in
				AppShelfRow(entry: entry, showsDivider: entry.id != entries.last?.id) { onOpenApp(entry) }
			}
		}
		.padding(.horizontal, FolderCardMetrics.padding)
		.padding(.vertical, 6)
		.folderCardSurface(_colors.palette(for: icons))
		.loadsIconColors([icons])
	}
}

// MARK: - Row
struct AppShelfRow: View {
	let entry: AppShelf.Entry
	let showsDivider: Bool
	let onOpen: () -> Void

	static let iconSize: CGFloat = 48

	var body: some View {
		HStack(spacing: 12) {
			Button(action: onOpen) {
				HStack(spacing: 12) {
					SourceRemoteIcon(
						url: entry.app.iconURL,
						relativeTo: entry.sourceURL,
						size: Self.iconSize,
						fallbackAssetName: SourceBundledIcon.assetName(forBundleIdentifier: entry.app.id)
					)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.app.currentName)
							.font(.roundedUI(.body, weight: .semibold))
							.foregroundStyle(.white)
						Text(entry.subtitle)
							.font(.roundedUI(.subheadline))
							.foregroundStyle(.white.opacity(0.6))
					}
					.lineLimit(1)
					Spacer(minLength: 0)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(NullSignPressableStyle())

			DownloadButtonView(app: entry.app, source: entry.source, isOnCard: true)
				.layoutPriority(1)
		}
		.padding(.vertical, 8)
		.overlay(alignment: .bottom) {
			if showsDivider {
				FolderCardDivider()
					.padding(.leading, Self.iconSize + 12)
			}
		}
		.contextMenu {
			SourceAppMenu(
				app: entry.app,
				repository: entry.source,
				sourceID: SourcesViewModel.shared.sourceID(for: entry.source)
			)
		}
	}
}
