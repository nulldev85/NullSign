//
//  DownloadButtonView.swift
//  NullSign
//
//  Created by samsam on 7/25/25.
//
import SwiftUI
import Combine
import AltSourceKit
import NimbleViews
import NimbleExtensions
import CoreData

struct DownloadButtonView: View {
	let app: ASRepository.App
	/// The source this button is shown in; downloads are credited to it.
	let source: ASRepository
	/// Set on an app's page, where the button fills the width in its color.
	var fill: Color? = nil
	/// An older version picked on the app's page, instead of the latest
	var olderVersion: ASRepository.App.Version? = nil
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var _updateChecker = AppUpdateChecker.shared

	@State private var _copy: LibraryCopy?
	@State private var _hasChecked = false
	@State private var _hasAppeared = false

	private let tabSelection = TabSelectionObserver.shared

	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: []
	) private var signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: []
	) private var importedApps: FetchedResults<Imported>

	private var _hasUpdate: Bool {
		_updateChecker.updates.contains { update in
			update.candidates.contains { $0.app.currentUniqueId == app.currentUniqueId }
		}
	}

	var body: some View {
		let download = downloadManager.download(of: app)
		ZStack {
			if let download {
				if let fill {
					WideDownloadProgress(download: download, fill: fill)
						.transition(.opacity)
				} else {
					DownloadProgressButton(download: download)
						.transition(.scale.combined(with: .opacity))
				}
			} else if let olderVersion {
				_pill(.localized("Get"), systemImage: "clock.arrow.circlepath") { _download(olderVersion) }
			} else if let copy = _copy {
				if _hasUpdate {
					if fill != nil {
						_pill(.localized("Update"), systemImage: "arrow.down.circle", action: _update)
					} else {
						UpdateCapsuleButton(action: _update)
							.transition(.scale.combined(with: .opacity))
					}
				} else if AppUpdateChecker.isNewerVersion(copy.version, than: app.currentVersion ?? copy.version) {
					_pill(.localized("Get"), systemImage: "clock.arrow.circlepath", style: .quiet, action: _download)
				} else if let fill {
					_wideLibraryButtons(copy, fill: fill)
				} else {
					_libraryPill(copy)
				}
			} else if _hasChecked {
				_pill(.localized("Get"), systemImage: "arrow.down.circle", action: _download)
			}
		}
		.onAppear {
			_findCopy()
			// Delay setting hasAppeared to prevent initial animation
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
				_hasAppeared = true
			}
		}
		.onChange(of: signedApps.count) { _ in _findCopy() }
		.onChange(of: importedApps.count) { _ in _findCopy() }
		.onReceive(NotificationCenter.default.publisher(for: AppOrigins.didChange).receive(on: DispatchQueue.main)) { _ in _findCopy() }
		.animation(_hasAppeared ? .easeInOut(duration: 0.25) : nil, value: download != nil)
		.animation(_hasAppeared ? .easeInOut(duration: 0.25) : nil, value: _copy)
	}

	private func _wideLibraryButtons(_ copy: LibraryCopy, fill: Color) -> some View {
		HStack(spacing: 10) {
			Button {
				NBHaptic.tap()
				tabSelection.navigateToLibraryWithHighlight(uuid: copy.uuid)
			} label: {
				WideActionLabel(title: .localized("View in Library"), systemImage: "square.grid.2x2", fill: fill)
			}
			.buttonStyle(NullSignPressableStyle())

			Menu {
				_libraryActions(copy)
			} label: {
				WideActionLabel(systemImage: "chevron.down", fill: Color(white: 0.17))
					.frame(width: WideActionLabel.height)
					.accessibilityLabel(String.localized("Options"))
			}
			.buttonStyle(.plain)
		}
		.transition(.opacity)
	}

	private func _libraryPill(_ copy: LibraryCopy) -> some View {
		HStack(spacing: 0) {
			Menu {
				_libraryActions(copy)
			} label: {
				Text(.localized(copy.isSigned ? "Signed" : "Imported"))
					.font(.headline.bold())
					.fixedSize()
					.foregroundStyle(.secondary)
					.padding(.leading, 14)
					.padding(.trailing, 10)
					.padding(.vertical, 6)
					.contentShape(Rectangle())
			} primaryAction: {
				NBHaptic.tap()
				tabSelection.navigateToLibraryWithHighlight(uuid: copy.uuid)
			}

			Capsule()
				.fill(Color(.separator))
				.frame(width: 1, height: 16)

			Menu {
				_libraryActions(copy)
			} label: {
				Image(systemName: "chevron.down")
					.font(.footnote.bold())
					.foregroundStyle(.secondary)
					.padding(.leading, 9)
					.padding(.trailing, 12)
					.frame(maxHeight: .infinity)
					.contentShape(Rectangle())
					.accessibilityLabel(String.localized("Options"))
			}
		}
		.fixedSize()
		.background(Color(.quaternarySystemFill), in: Capsule())
		.buttonStyle(.plain)
		.transition(.scale.combined(with: .opacity))
	}

	@ViewBuilder
	private func _libraryActions(_ copy: LibraryCopy) -> some View {
		Button(copy.downloadTitle, systemImage: "arrow.down.circle", action: _download)
		let versions = SourceAppActions.versions(of: app)
		if versions.count > 1 {
			Menu {
				ForEach(Array(versions.enumerated()), id: \.offset) { _, version in
					Button(SourceAppActions.title(of: version, in: app), systemImage: "arrow.down") { _download(version) }
				}
			} label: {
				Label(.localized("Previous Versions"), systemImage: "square.and.arrow.down.on.square")
			}
		}

		Section {
			if copy.isSigned {
				Button(.localized("Open"), systemImage: "app.badge.checkmark") {
					copy.app?.identifier.map(UIApplication.openApp(with:))
				}
			}
			if !copy.isOffloaded {
				Button(.localized("Install"), systemImage: "square.and.arrow.down") {
					copy.app.map { InstallQueue.shared.enqueue($0) }
				}
				Button(.localized(copy.isSigned ? "Re-sign" : "Sign"), systemImage: "signature") {
					copy.app.map(SourceAppActions.sign)
				}
			}
		}

		Section {
			Button(.localized("View in Library"), systemImage: "square.grid.2x2") {
				tabSelection.navigateToLibraryWithHighlight(uuid: copy.uuid)
			}
		}
	}

	@ViewBuilder
	private func _pill(_ title: String, systemImage: String? = nil, style: RowPill.Style = .plain, action: @escaping () -> Void) -> some View {
		if let fill {
			Button {
				NBHaptic.tap()
				action()
			} label: {
				WideActionLabel(title: title, systemImage: systemImage, fill: fill)
			}
			.buttonStyle(NullSignPressableStyle())
			.transition(.opacity)
		} else {
			Button {
				NBHaptic.tap()
				action()
			} label: {
				RowPill(title: title, systemImage: systemImage, style: style)
			}
			.buttonStyle(.borderless)
			.transition(.scale.combined(with: .opacity))
		}
	}

	private func _download() { _download(nil) }

	/// Updates sign like the installed copy and install over it, as NullSign 1.x did.
	private func _update() {
		if let update = _updateChecker.update(offering: app),
		   let candidate = update.candidates.first(where: { $0.app.currentUniqueId == app.currentUniqueId }) {
			_updateChecker.startUpdate(candidate, for: update)
		} else {
			_download()
		}
	}

	private func _download(_ version: ASRepository.App.Version?) {
		SourceAppActions.download(app, from: SourcesViewModel.shared.sourceID(for: source), version: version)
	}

	private func _findCopy() {
		_copy = SourceAppActions.libraryCopy(of: app)
		_hasChecked = true
	}
}

private extension Download {
	var phaseChanges: AnyPublisher<Void, Never> {
		Publishers.MergeMany(
			$progress.map { _ in }.eraseToAnyPublisher(),
			$unpackageProgress.map { _ in }.eraseToAnyPublisher(),
			$isPaused.map { _ in }.eraseToAnyPublisher(),
			$isImporting.map { _ in }.eraseToAnyPublisher(),
			$isSigning.map { _ in }.eraseToAnyPublisher()
		)
		.receive(on: DispatchQueue.main)
		.eraseToAnyPublisher()
	}
}

/// The button along the bottom of an app's page.
struct WideActionLabel: View {
	static let height: CGFloat = 54

	var title: String? = nil
	var systemImage: String? = nil
	let fill: Color

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
		HStack(spacing: 9) {
			if let systemImage { Image(systemName: systemImage) }
			if let title { Text(title).lineLimit(1).minimumScaleFactor(0.7) }
		}
		.font(.roundedUI(.headline, weight: .bold))
		.foregroundStyle(.white)
		.padding(.horizontal, 12)
		.frame(maxWidth: .infinity)
		.frame(height: Self.height)
		.background(fill, in: shape)
		.overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
		.contentShape(shape)
	}
}

/// Fills up as the app downloads. A tap cancels, while it still can.
private struct WideDownloadProgress: View {
	let download: Download
	let fill: Color
	@State private var _phase: DownloadPhase = .queued
	@State private var _progress: Double = 0

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
		Button {
			guard download.canCancel else { return }
			NBHaptic.tap()
			DownloadManager.shared.cancelDownload(download)
		} label: {
			HStack(spacing: 9) {
				Image(systemName: _phase.icon)
				Text(_phase.title).lineLimit(1)
				Spacer(minLength: 8)
				if _phase == .downloading || _phase == .paused {
					Text(_progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
				}
				if download.canCancel {
					Image(systemName: "xmark").font(.footnote.bold()).opacity(0.7)
				}
			}
			.font(.roundedUI(.headline, weight: .bold))
			.foregroundStyle(.white)
			.padding(.horizontal, 18)
			.frame(height: WideActionLabel.height)
			.background {
				GeometryReader { bar in
					ZStack(alignment: .leading) {
						Color(white: 0.17)
						fill.frame(width: bar.size.width * min(max(_progress, 0), 1))
					}
				}
				.animation(.easeOut(duration: 0.3), value: _progress)
			}
			.clipShape(shape)
			.overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
			.contentShape(shape)
		}
		.buttonStyle(NullSignPressableStyle())
		.accessibilityHint(download.canCancel ? String.localized("Cancel") : "")
		.onReceive(download.phaseChanges) {
			_phase = download.phase
			_progress = download.phaseProgress
		}
	}
}

struct DownloadProgressButton: View {
	let download: Download
	@State private var _phase: DownloadPhase = .queued
	@State private var _progress: Double = 0

	private var _symbol: String {
		switch _phase {
		case .importing: "archivebox"
		case .signing: "signature"
		default: "square.fill"
		}
	}

	var body: some View {
		ZStack {
			DownloadPhaseRing(phase: _phase, progress: _progress, size: 31, lineWidth: 2.3)
			Image(systemName: _symbol)
				.foregroundStyle(_phase.tint)
				.font(.footnote.bold())
		}
		.contentShape(Circle())
		.onTapGesture {
			if download.canCancel {
				DownloadManager.shared.cancelDownload(download)
			}
		}
		.onReceive(download.phaseChanges) {
			_phase = download.phase
			_progress = download.phaseProgress
		}
	}
}
