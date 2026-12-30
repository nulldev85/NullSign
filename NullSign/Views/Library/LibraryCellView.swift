//
//  LibraryCellView.swift
//  NullSign
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import NimbleExtensions
import NimbleViews

// MARK: - View
/// A library app as a NullSign card: icon, name and version, bundle ID,
/// platform and status, and one primary action.
struct LibraryCellView: View {
	@Environment(\.editMode) private var editMode

	var app: AppInfoPresentable
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	@Binding var selectedAppUUIDs: Set<String>
	var isHighlighted: Bool = false
	var isInstalled: Bool = false
	var prefersOpenAction: Bool = false
	var update: AppUpdate?
	var onUpdate: ((AppUpdate) -> Void)?
	var onSelectMore: (() -> Void)?
	var onRemoveFromInstalled: (() -> Void)?

	@ObservedObject private var _offload = AppOffload.shared

	private let _cardShape = RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous)

	// MARK: Selections
	private var _isSelected: Bool {
		guard let uuid = app.uuid else { return false }
		return selectedAppUUIDs.contains(uuid)
	}

	private func _toggleSelection() {
		guard let uuid = app.uuid else { return }
		NBHaptic.selection()
		if selectedAppUUIDs.contains(uuid) {
			selectedAppUUIDs.remove(uuid)
		} else {
			selectedAppUUIDs.insert(uuid)
		}
	}

	// MARK: Body
	var body: some View {
		let isEditing = editMode?.wrappedValue == .active

		HStack(spacing: 12) {
			if isEditing {
				_selectionIndicator
					.transition(.opacity)
			}

			_appIcon

			VStack(alignment: .leading, spacing: 2) {
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					Text(app.name ?? .localized("Unknown"))
						.font(.roundedUI(.headline))
						.foregroundStyle(.white)
						.lineLimit(1)
					if let version = app.versionLabel, !version.isEmpty {
						Text(version)
							.font(.roundedUI(.subheadline))
							.foregroundStyle(NullSignStyle.faint)
							.lineLimit(1)
							.layoutPriority(-1)
					}
				}
				Text(app.identifier ?? .localized("Unknown"))
					.font(.roundedUI(.subheadline))
					.foregroundStyle(NullSignStyle.muted)
					.lineLimit(1)
					.minimumScaleFactor(0.85)
				HStack(spacing: 6) {
					PlatformBadge(platform: app.platform)
					_status
				}
				.padding(.top, 4)
			}

			Spacer(minLength: 4)

			if !isEditing {
				_primaryAction
			}
		}
		.padding(14)
		.nullSignSurface()
		.overlay {
			if isHighlighted {
				_cardShape.strokeBorder(NullSignStyle.accent.opacity(0.9), lineWidth: 2)
			} else if isEditing && _isSelected {
				_cardShape.strokeBorder(NullSignStyle.accent, lineWidth: 2)
			}
		}
		.animation(.easeInOut(duration: 0.3), value: isHighlighted)
		.contentShape(_cardShape)
		.onTapGesture {
			if isEditing {
				_toggleSelection()
			} else {
				selectedInfoAppPresenting = AnyApp(base: app)
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			if !isEditing {
				if let onRemoveFromInstalled {
					Button(role: .destructive) {
						onRemoveFromInstalled()
					} label: {
						Label(.localized("Remove"), systemImage: "trash")
					}
					.tint(NullSignStyle.danger)
				} else {
					Button(.localized("Delete"), systemImage: "trash", role: Confirmation.deleteApps.swipeRole(forOne: true)) {
						Confirmation.delete([app])
					}
					.tint(NullSignStyle.danger)
				}
			}
		}
		.swipeActions(edge: .leading, allowsFullSwipe: false) {
			if !isEditing && onRemoveFromInstalled == nil {
				Button {
					selectedSigningAppPresenting = AnyApp(base: app)
				} label: {
					Label(app.isSigned ? String.localized("Re-sign") : String.localized("Sign"), systemImage: "signature")
				}
				.tint(NullSignStyle.purple)

				Button {
					selectedInfoAppPresenting = AnyApp(base: app)
				} label: {
					Label(.localized("Get Info"), systemImage: "info.circle")
				}
				.tint(NullSignStyle.raisedPanel)
			}
		}
		.contextMenu {
			if !isEditing {
				LibraryAppMenu(
					app: app,
					selectedInfoAppPresenting: $selectedInfoAppPresenting,
					selectedSigningAppPresenting: $selectedSigningAppPresenting,
					onUpdate: onUpdate,
					onSelectMore: onSelectMore
				)
			}
		}
		.accessibilityAddTraits(isEditing && _isSelected ? .isSelected : [])
	}
}

// MARK: - Extension: View
extension LibraryCellView {
	private var _appIcon: some View {
		FRAppIconView(app: app, size: 56)
			.id(_offload.contains(app))
			.overlay(alignment: .topTrailing) {
				if update != nil {
					Circle()
						.fill(NullSignStyle.accent)
						.frame(width: 12, height: 12)
						.overlay(Circle().strokeBorder(NullSignStyle.groupedSurface, lineWidth: 2))
						.offset(x: 4, y: -4)
						.accessibilityLabel(.localized("Update Available"))
				}
			}
	}

	private var _selectionIndicator: some View {
		Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
			.font(.roundedUI(.title2, weight: .regular))
			.symbolRenderingMode(.palette)
			.foregroundStyle(_isSelected ? Color.white : NullSignStyle.faint, _isSelected ? NullSignStyle.accent : NullSignStyle.faint)
	}

	@ViewBuilder
	private var _status: some View {
		if let update {
			Text(String.localized("Update to %@", arguments: update.best.versionLabel))
				.font(.roundedUI(.caption, weight: .regular))
				.foregroundStyle(NullSignStyle.accent)
				.lineLimit(1)
		} else if app.isSigned {
			HStack(spacing: 5) {
				if isInstalled {
					Circle()
						.fill(NullSignStyle.success)
						.frame(width: 6, height: 6)
				}
				if let certificate = Storage.shared.getCertificate(from: app) {
					if certificate.revoked {
						Text(.localized("Revoked"))
							.font(.roundedUI(.caption, weight: .regular))
							.foregroundStyle(NullSignStyle.danger)
					} else if let expiration = certificate.expiration {
						let label = NullSignValidity.shortLabel(for: expiration)
						Text(label.text)
							.font(.roundedUI(.caption))
							.foregroundStyle(label.tint)
					}
				} else if isInstalled {
					Text(.localized("Installed"))
						.font(.roundedUI(.caption))
						.foregroundStyle(NullSignStyle.success)
				}
			}
		} else {
			Text(isInstalled ? .localized("Installed") : .localized("Not signed"))
				.font(.roundedUI(.caption))
				.foregroundStyle(isInstalled ? NullSignStyle.success : NullSignStyle.faint)
		}
	}

	@ViewBuilder
	private var _primaryAction: some View {
		if _offload.contains(app) {
			// Offloaded: only the Library entry is left, the files come back from the source.
			Button {
				NBHaptic.tap()
				_offload.download(app)
			} label: {
				Text(.localized("Download"))
			}
			.buttonStyle(NullSignSecondaryButtonStyle(height: 32))
			.disabled(!_offload.canDownload(app))
		} else if let update, let onUpdate {
			Button {
				NBHaptic.tap()
				onUpdate(update)
			} label: {
				Text(.localized("Update"))
			}
			.buttonStyle(NullSignPrimaryButtonStyle(height: 32))
		} else if prefersOpenAction, isInstalled, app.platform != .tvOS, let bundleID = app.identifier {
			Button {
				NBHaptic.tap()
				UIApplication.openApp(with: bundleID)
			} label: {
				Text(.localized("Open"))
			}
			.buttonStyle(NullSignPrimaryButtonStyle(height: 32))
		} else if app.isSigned {
			Button {
				NBHaptic.tap()
				InstallQueue.shared.enqueue(app)
			} label: {
				Text(.localized("Install"))
			}
			.buttonStyle(NullSignPrimaryButtonStyle(height: 32))
			.disabled(Storage.shared.getCertificate(from: app)?.revoked == true)
		} else {
			Button {
				NBHaptic.tap()
				selectedSigningAppPresenting = AnyApp(base: app)
			} label: {
				Text(.localized("Sign"))
			}
			.buttonStyle(NullSignSecondaryButtonStyle(height: 32))
		}
	}
}

/// Card for an installed app whose signed IPA was removed from the Library
/// (for example by Automatic Cleanup).
struct InstalledRecordCellView: View {
	let record: InstalledAppRecord
	var onRemove: () -> Void

	private let _cardShape = RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous)

	var body: some View {
		HStack(spacing: 12) {
			Group {
				if let image = InstalledAppsTracker.shared.iconImage(for: record.bundleID) {
					Image(uiImage: image)
						.appIconStyle(size: 56)
				} else {
					Image("App_Unknown")
						.appIconStyle(size: 56)
				}
			}

			VStack(alignment: .leading, spacing: 2) {
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					Text(record.name)
						.font(.roundedUI(.headline))
						.foregroundStyle(.white)
						.lineLimit(1)
					if let version = record.versionLabel, !version.isEmpty {
						Text(version)
							.font(.roundedUI(.subheadline))
							.foregroundStyle(NullSignStyle.faint)
							.lineLimit(1)
							.layoutPriority(-1)
					}
				}
				Text(record.bundleID)
					.font(.roundedUI(.subheadline))
					.foregroundStyle(NullSignStyle.muted)
					.lineLimit(1)
					.minimumScaleFactor(0.85)
				HStack(spacing: 6) {
					PlatformBadge(platform: record.platform)
					HStack(spacing: 5) {
						Circle()
							.fill(NullSignStyle.success)
							.frame(width: 6, height: 6)
						if let expiration = record.certificateExpiration {
							let label = NullSignValidity.shortLabel(for: expiration)
							Text(label.text)
								.font(.roundedUI(.caption))
								.foregroundStyle(label.tint)
						} else {
							Text(.localized("Installed"))
								.font(.roundedUI(.caption))
								.foregroundStyle(NullSignStyle.success)
						}
					}
				}
				.padding(.top, 4)
			}

			Spacer(minLength: 4)

			if record.platform == .tvOS {
				Label(.localized("Apple TV"), systemImage: "appletv.fill")
					.font(.roundedUI(.caption, weight: .bold))
					.foregroundStyle(NullSignStyle.muted)
			} else {
				Button {
					NBHaptic.tap()
					UIApplication.openApp(with: record.bundleID)
				} label: {
					Text(.localized("Open"))
				}
				.buttonStyle(NullSignPrimaryButtonStyle(height: 32))
			}
		}
		.padding(14)
		.nullSignSurface()
		.contentShape(_cardShape)
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button(role: .destructive, action: onRemove) {
				Label(.localized("Remove"), systemImage: "trash")
			}
			.tint(NullSignStyle.danger)
		}
	}
}
