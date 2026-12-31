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
		(_shelf(category)?.top ?? []).compactMap { entry in
			CardIcon(
				url: entry.app.iconURL,
				relativeTo: entry.sourceURL,
				fallbackAssetName: SourceBundledIcon.assetName(forBundleIdentifier: entry.app.id)
			)
		}
	}

	private func _shelf(_ category: AppCategory) -> AppShelf? {
		shelves.first { $0.category == category }
	}
}

// MARK: - Row
struct AppShelfRow: View {
	let entry: AppShelf.Entry
	let showsDivider: Bool
	let onOpen: () -> Void

	private let _iconSize: CGFloat = 48

	var body: some View {
		HStack(spacing: 12) {
			Button(action: onOpen) {
				HStack(spacing: 12) {
					SourceRemoteIcon(
						url: entry.app.iconURL,
						relativeTo: entry.sourceURL,
						size: _iconSize,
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
					.padding(.leading, _iconSize + 12)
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
