//
//  SourcesCellView.swift
//  NullSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews

// MARK: - View
/// A repository as a NullSign card: its icon, name, host and how many apps it
/// lists, with NullSign's favorite, hide-from-All, copy and delete actions.
struct SourcesCellView: View {
	@AppStorage("NullSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage(SourcesLayoutPicker.key) private var _isGrid = false
	@ObservedObject private var _viewModel = SourcesViewModel.shared
	@ObservedObject private var _collections = SourceCollections.shared

	var source: AltSource
	var isEditMode: Bool = false
	var isWide = false

	@State private var _isExcluded: Bool = false
	@State private var _isEditingUserAgent = false
	@State private var _isCreatingGroup = false
	@State private var _isAddingToken = false

	private var _sourceIdentifier: String {
		source.identifier ?? source.sourceURL?.absoluteString ?? ""
	}

	private var _repository: ASRepository? {
		_viewModel.sources[source]
	}

	// MARK: Body
	var body: some View {
		let card = _content
			.onAppear { _isExcluded = SourceExclusions.isExcluded(_sourceIdentifier) }
		.sheet(isPresented: $_isEditingUserAgent) {
			SourceUserAgentView(source: source)
				.adaptiveSheetSizing()
		}
		.sheet(isPresented: $_isAddingToken) {
			NBNavigationView("") {
				GitHubTokensView()
					.toolbar { NBToolbarButton(role: .close) }
			}
			.adaptiveSheetSizing()
		}
		.sheet(isPresented: $_isCreatingGroup) {
			SourceGroupEditorView(selection: [source])
		}

		if isEditMode {
			card
		} else {
			card
				.swipeActions(edge: .leading) {
					_favoriteAction()
				}
				.swipeActions {
					_deleteAction(role: Confirmation.deleteSources.swipeRole(forOne: true))
						.tint(NullSignStyle.danger)
					_excludeAction()
					_contextActions(for: source)
				}
				.contextMenu {
					_favoriteAction()
					_groupMenu()
					_contextActions(for: source)
					_excludeAction()
					if let _gitHub {
						Divider()
						Button(.localized("Open in GitHub"), systemImage: "arrow.up.forward.app") {
							UIApplication.shared.open(_gitHub.page())
						}
						_toggle(.localized("Pre-releases"), systemImage: "testtube.2", \.prereleases, of: _gitHub)
						_toggle(.localized("Nightly Builds"), systemImage: "moon.stars", \.nightlies, of: _gitHub)
						GitHubTokenPicker(source: _gitHub.id) {
							Task { await _viewModel.reload([source]) }
						} title: {
							Label(.localized("GitHub Token"), systemImage: "key")
						}
					}
					Button(.localized("User-Agent"), systemImage: "network") {
						Presentation.afterDismiss { _isEditingUserAgent = true }
					}
					Divider()
					_deleteAction()
				}
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	private var _gitHub: GitHubSource? { source.sourceURL.flatMap(GitHubSource.init) }
	private var _count: Int? { _showsAppCount ? _repository?.apps.count : nil }

	@ViewBuilder
	private var _content: some View {
		if _isGrid {
			CollectionTile(
				title: source.name ?? _repository?.name ?? .localized("Unknown"),
				caption: _count.map(ASRepository.countTitle) ?? _displayHost,
				badge: isEditMode ? nil : (_isExcluded ? "eye.slash" : nil),
				previews: isEditMode && isWide ? [] : _repository?.previewIcons ?? [],
				isWide: isWide
			) {
				_icon(size: 44)
			}
		} else {
			HStack(spacing: 12) {
				_icon(size: 46)

				VStack(alignment: .leading, spacing: 2) {
					HStack(spacing: 6) {
						Text(source.name ?? _repository?.name ?? .localized("Unknown"))
							.font(.roundedUI(.headline))
							.foregroundStyle(.white)
							.lineLimit(1)
						if _collections.isFavorite(source) {
							Image(systemName: "star.fill")
								.font(.roundedUI(size: 11, weight: .bold))
								.foregroundStyle(NullSignStyle.yellow)
								.accessibilityLabel(.localized("Favorite"))
						}
					}

					Text(_displayHost)
						.font(.roundedUI(.subheadline))
						.foregroundStyle(NullSignStyle.muted)
						.lineLimit(1)

					_status
						.padding(.top, 2)
				}

				Spacer(minLength: 8)

				if !isEditMode {
					Image(systemName: "chevron.right")
						.font(.roundedUI(.footnote, weight: .semibold))
						.foregroundStyle(NullSignStyle.faint)
				}
			}
			.padding(16)
			.nullSignSurface()
			.contentShape(RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous))
		}
	}

	private func _icon(size: CGFloat) -> some View {
		SourceRemoteIcon(
			url: _repository?.currentIconURL ?? source.iconURL,
			relativeTo: source.sourceURL,
			size: size,
			fallbackAssetName: SourceBundledIcon.assetName(for: _repository)
		)
	}

	@ViewBuilder
	private var _status: some View {
		HStack(spacing: 6) {
			if !_viewModel.isFinished {
				ProgressView()
					.controlSize(.mini)
			} else {
				Circle()
					.fill(_repository == nil ? NullSignStyle.danger : (_isOutOfDate ? NullSignStyle.warning : NullSignStyle.success))
					.frame(width: 6, height: 6)
			}
			Text(_statusText)
				.font(.roundedUI(.caption))
				.foregroundStyle(_statusColor)
				.lineLimit(1)
			if _isExcluded {
				Text("· \(String.localized("Hidden from All"))")
					.font(.roundedUI(.caption))
					.foregroundStyle(NullSignStyle.faint)
					.lineLimit(1)
			}
		}
	}

	private var _statusColor: Color {
		if !_viewModel.isFinished {
			return NullSignStyle.muted
		}
		if _repository == nil {
			return NullSignStyle.danger
		}
		return _isOutOfDate ? NullSignStyle.warning : NullSignStyle.muted
	}

	/// Showing a saved copy because the last refresh failed.
	private var _isOutOfDate: Bool {
		guard _repository != nil, let url = source.sourceURL?.absoluteString else { return false }
		return _viewModel.refreshFailures.contains(url)
	}

	private var _statusText: String {
		if !_viewModel.isFinished {
			return .localized("Updating…")
		}
		guard let repository = _repository else {
			return .localized("Couldn't load · pull to retry")
		}
		if _isOutOfDate {
			return String.localized("Couldn't refresh · showing saved copy")
		}
		return ASRepository.countTitle(repository.apps.count)
	}

	private var _displayHost: String {
		guard let url = source.sourceURL else { return .localized("Repository") }
		return url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
	}

	private func _favoriteAction() -> some View {
		let isFavorite = _collections.isFavorite(source)
		return Button {
			_collections.toggleFavorite(source)
		} label: {
			Label(
				isFavorite ? .localized("Unfavorite") : .localized("Favorite"),
				systemImage: isFavorite ? "star.slash" : "star"
			)
		}
		.tint(NullSignStyle.yellow)
	}

	private func _groupMenu() -> some View {
		Menu {
			ForEach(_collections.groups) { group in
				Button {
					_collections.toggle(source, in: group)
				} label: {
					if group.sources.contains(_sourceIdentifier) {
						Label(group.name, systemImage: "checkmark")
					} else {
						Text(group.name)
					}
				}
			}
			Button(.localized("New Group"), systemImage: "plus") {
				_isCreatingGroup = true
			}
		} label: {
			Label(.localized("Add to Group"), systemImage: "rectangle.stack")
		}
	}

	private func _toggle(_ title: String, systemImage: String, _ option: WritableKeyPath<GitHubSource, Bool>, of gitHub: GitHubSource) -> some View {
		Toggle(title, systemImage: systemImage, isOn: Binding(
			get: { gitHub[keyPath: option] },
			set: { isOn in
				if option == \.nightlies, isOn, GitHubTokens.shared.all.isEmpty { _isAddingToken = true }
				var gitHub = gitHub
				gitHub[keyPath: option] = isOn
				source.sourceURL = gitHub.url
				Storage.shared.saveContext()
				Task { await _viewModel.reload([source]) }
			}
		))
	}

	private func _deleteAction(role: ButtonRole? = .destructive) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: role) {
			Confirmation.delete([source])
		}
		.tint(NullSignStyle.danger)
	}

	@ViewBuilder
	private func _contextActions(for source: AltSource) -> some View {
		Button(.localized("Copy Source URL"), systemImage: "doc.on.clipboard") {
			UIPasteboard.general.string = source.sourceURL?.absoluteString
			UINotificationFeedbackGenerator().notificationOccurred(.success)
		}
		.tint(NullSignStyle.accent)
	}

	@ViewBuilder
	private func _excludeAction() -> some View {
		Button {
			let newValue = !_isExcluded
			SourceExclusions.setExcluded(_sourceIdentifier, excluded: newValue)
			_isExcluded = newValue
		} label: {
			Label(
				_isExcluded ? .localized("Show in All") : .localized("Hide from All"),
				systemImage: _isExcluded ? "eye" : "eye.slash"
			)
		}
		.tint(NullSignStyle.warning)
	}
}

extension ASRepository {
	/// Repos list many versions of the same app in a row, so only take each once
	var previewIcons: [URL] {
		var seen: Set<String> = []
		return Array(apps.prefix(60).filter { seen.insert($0.id ?? $0.currentName).inserted }.compactMap(\.iconURL).prefix(3))
	}

	static func countTitle(_ count: Int) -> String {
		count < 1000
			? .localized("%lld Apps", arguments: count)
			: .localized("%@ Apps", arguments: count.formatted(.number.notation(.compactName)))
	}
}
