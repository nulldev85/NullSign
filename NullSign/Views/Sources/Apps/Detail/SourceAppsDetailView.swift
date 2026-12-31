//
//  SourceAppsDetailView.swift
//  NullSign
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews
import NimbleExtensions
import Nuke
import NukeUI

// MARK: - SourceAppsDetailView
/// An app in a source. The page takes its colors from the app's icon.
struct SourceAppsDetailView: View {
	@ObservedObject private var _appNavigationManager = AppNavigationManager.shared
	@ObservedObject private var _collections = SourceCollections.shared
	@Environment(\.dismiss) private var _dismiss
	@State private var _isScreenshotPreviewPresented = false
	@State private var _isCertificatesPresented = false
	@State private var _selectedScreenshotIndex = 0
	@State private var _learnedIcon: URL?
	@State private var _icon: UIImage?
	@State private var _palette = AppPalette.neutral
	/// An older version picked in the version card, nil for the latest
	@State private var _picked: ASRepository.App.Version?

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: []
	) private var _certificates: FetchedResults<CertificatePair>

	var source: ASRepository
	var app: ASRepository.App
	/// Picks this app instead of downloading it
	var choice: SourceChoice? = nil

	private var _iconURL: URL? { _learnedIcon ?? app.iconURL }
	private var _version: ASRepository.App.Version? { _picked ?? app.currentAppVersion }

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(spacing: 16) {
				_header
				_versionCard
				_tweaks
				_overview
				_screenshots
				_whatsNew
				_links
				_information
				_permissions
			}
			.padding(.horizontal, 20)
			.padding(.bottom, 24)
			.frame(maxWidth: 700)
			.frame(maxWidth: .infinity)
		}
		.background { _background }
		.safeAreaInset(edge: .bottom, spacing: 0) { _actionBar }
		.tint(_palette.line)
		.nullSignTypography()
		.navigationTitle("")
		.navigationBarTitleDisplayMode(.inline)
		.toolbarBackground(.hidden, for: .navigationBar)
		.toolbar(.hidden, for: .tabBar)
		.navigationDestination(isPresented: $_isCertificatesPresented) { CertificatesView() }
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			if let screenshotURLs = app.screenshotURLs {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
		.onAppear(perform: _showListIcon)
		.task(id: _iconURL) { await _loadIcon() }
		.onReceive(NotificationCenter.default.publisher(for: GitHubAppInfo.didLearn)) { _ in
			_learnedIcon = app.id.flatMap(GitHubAppInfo.icon)
		}
		.onChange(of: _appNavigationManager.pendingAppNavigation) { pending in
			// if a new navigation is waiting, pop back so SourceAppsView can handle it
			if pending != nil {
				_dismiss()
			}
		}
	}

	/// The icon from the list is there already, so the page opens with it and its color
	private func _showListIcon() {
		guard _icon == nil, let url = _iconURL, let image = RowIcon.cached(url) else { return }
		_icon = image
		_palette = AppPalette.read(from: image)
	}

	private func _loadIcon() async {
		var image: UIImage?
		if let url = _iconURL {
			image = SourceAssetURL.inlineImage(from: url)
			if image == nil { image = try? await ImagePipeline.shared.image(for: url) }
		}
		guard !Task.isCancelled else { return }
		let fallback = SourceBundledIcon.assetName(forBundleIdentifier: app.id) ?? "App_Unknown"
		guard let image = image ?? _icon ?? UIImage(named: fallback) else { return }
		_icon = image
		let palette = await Task.detached(priority: .userInitiated) { AppPalette.read(from: image) }.value
		guard !Task.isCancelled else { return }
		withAnimation(.easeOut(duration: 0.35)) { _palette = palette }
	}
}

// MARK: - SourceAppsDetailView (Extension): Top
extension SourceAppsDetailView {
	private var _background: some View {
		ZStack {
			AppPalette.page
			RadialGradient(
				stops: [
					.init(color: _palette.glow, location: 0),
					.init(color: _palette.glow.opacity(0.55), location: 0.45),
					.init(color: _palette.glow.opacity(0), location: 1)
				],
				center: UnitPoint(x: 0.5, y: 0.09),
				startRadius: 0,
				endRadius: 430
			)
		}
		.ignoresSafeArea()
	}

	private var _header: some View {
		VStack(spacing: 6) {
			FloatingAppIcon(icon: _icon, palette: _palette)
				.padding(.bottom, 10)
			Text(AppTweaks.title(app.currentName))
				.font(.roundedUI(.largeTitle, weight: .heavy))
				.multilineTextAlignment(.center)
				.lineLimit(2)
				.minimumScaleFactor(0.6)
			HStack(spacing: 7) {
				if let version = _version?.version ?? app.currentVersion, !version.isEmpty {
					Text(version)
						.font(.system(.subheadline, design: .monospaced))
						.fontDesignIfAvailable(.monospaced)
						.truncationMode(.middle)
				}
				if let date = _date {
					Text(verbatim: "·")
					Text(date).layoutPriority(1)
				}
			}
			.font(.roundedUI(.subheadline, weight: .semibold))
			.foregroundStyle(.white.opacity(0.7))
			.lineLimit(1)
		}
		.frame(maxWidth: .infinity)
		.padding(.top, 4)
		.padding(.bottom, 14)
	}

	private var _date: String? {
		guard let date = _picked == nil ? app.currentDate?.date : _picked?.date?.date else { return nil }
		if abs(date.timeIntervalSinceNow) < 7 * 86_400 {
			return date.formatted(.relative(presentation: .named))
		}
		let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
		let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
		return date.formatted(isThisYear ? format : format.year())
	}
}

// MARK: - SourceAppsDetailView (Extension): Cards
extension SourceAppsDetailView {
	private var _foundTweaks: [AppTweak] {
		AppTweaks.find(name: app.currentName, subtitle: app.subtitle, version: app.currentVersion)
	}

	private var _versionCard: some View {
		// The source names tweaks for its latest version only
		let tweak = _picked == nil ? _foundTweaks.first { $0.version != nil } : nil
		return VStack(alignment: .leading, spacing: 14) {
			VStack(alignment: .leading, spacing: 4) {
				Text(.localized(tweak == nil ? "Version" : "Build"))
					.font(.roundedUI(.subheadline, weight: .medium))
					.foregroundStyle(.white.opacity(0.68))
				HStack(spacing: 10) {
					_versionPicker(tweak)
					_favoriteButton
					Spacer(minLength: 0)
				}
			}
			Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
			_facts
		}
		.padding(18)
		.background(alignment: .topTrailing) {
			TwistedLines(color: _palette.line)
				.frame(width: 122, height: 122)
				.offset(x: 27, y: -20)
				.accessibilityHidden(true)
		}
		.clipShape(RoundedRectangle(cornerRadius: AppPalette.cornerRadius, style: .continuous))
		.appPageCard(_palette, strength: 1)
	}

	@ViewBuilder
	private func _versionPicker(_ tweak: AppTweak?) -> some View {
		let versions = (app.versions ?? []).prefix(20)
		if versions.count > 1 {
			Menu {
				ForEach(Array(versions.enumerated()), id: \.offset) { index, version in
					Button {
						NBHaptic.selection()
						withAnimation(.easeInOut(duration: 0.2)) { _picked = index == 0 ? nil : version }
					} label: {
						if version == _version {
							Label(version.label, systemImage: "checkmark")
						} else {
							Text(version.label)
						}
					}
				}
			} label: {
				_versionName(tweak, hasMore: true)
			}
			.buttonStyle(.plain)
			.accessibilityHint(String.localized("Previous Versions"))
		} else {
			_versionName(tweak, hasMore: false)
		}
	}

	private func _versionName(_ tweak: AppTweak?, hasMore: Bool) -> some View {
		let version = _version?.version ?? app.currentVersion ?? .localized("Unknown")
		let build = _version?.build.flatMap { $0.isEmpty || $0 == version ? nil : $0 }
		return HStack(spacing: 9) {
			Text(tweak?.name ?? version)
				.font(.roundedUI(.title2, weight: .heavy))
				.foregroundStyle(.white)
				.layoutPriority(1)
			if let detail = tweak?.version ?? build {
				Text(detail)
					.font(.system(.body, design: .monospaced))
					.fontDesignIfAvailable(.monospaced)
					.foregroundStyle(.white.opacity(0.7))
			}
			if hasMore {
				Image(systemName: "chevron.up.chevron.down")
					.font(.roundedUI(.subheadline, weight: .bold))
					.foregroundStyle(_palette.line)
			}
		}
		.lineLimit(1)
		.minimumScaleFactor(0.7)
		.contentShape(Rectangle())
	}

	private var _favoriteButton: some View {
		let isFavorite = _collections.isFavorite(app, in: source)
		return Button {
			NBHaptic.tap()
			_collections.toggleFavorite(app, in: source)
		} label: {
			Image(systemName: isFavorite ? "star.fill" : "star")
				.font(.roundedUI(.body, weight: .semibold))
				.foregroundStyle(isFavorite ? Color(red: 1, green: 0.82, blue: 0.4) : .white.opacity(0.45))
				.frame(width: 34, height: 34)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(isFavorite ? String.localized("Unfavorite") : .localized("Favorite"))
	}

	@ViewBuilder
	private var _facts: some View {
		let facts = _factList
		HStack(alignment: .top, spacing: 12) {
			ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
				if index > 0 { Spacer(minLength: 0) }
				VStack(alignment: index == 0 ? .leading : index == facts.count - 1 ? .trailing : .center, spacing: 2) {
					Text(fact.title)
						.font(.roundedUI(.footnote, weight: .medium))
						.foregroundStyle(.white.opacity(0.6))
					Text(fact.value)
						.font(.roundedUI(.callout, weight: .semibold))
						.foregroundStyle(.white)
						.minimumScaleFactor(0.7)
				}
				.lineLimit(1)
				.accessibilityElement(children: .combine)
			}
		}
	}

	private var _factList: [(title: String, value: String)] {
		var facts: [(title: String, value: String)] = []
		if let name = source.name, !name.isEmpty {
			facts.append((.localized("From"), name))
		}
		if let size = _size {
			facts.append((.localized("Size"), size))
		}
		if let minimum = _version?.minOSVersion, minimum.majorVersion > 0 {
			let system = app.currentName.localizedCaseInsensitiveContains("tvOS") ? "tvOS" : "iOS"
			let minor = minimum.minorVersion > 0 ? ".\(minimum.minorVersion)" : ""
			facts.append((.localized("Needs"), "\(system) \(minimum.majorVersion)\(minor)+"))
		}
		return facts
	}

	private var _size: String? {
		if let size = _version?.size, size > 0 { return Int64(clamping: size).formattedByteCount }
		guard _picked == nil, let size = app.size, size > 0 else { return nil }
		return size.formattedByteCount
	}

	@ViewBuilder
	private var _tweaks: some View {
		let tweaks = _picked == nil ? _foundTweaks : []
		if !tweaks.isEmpty {
			VStack(alignment: .leading, spacing: 12) {
				Text(tweaks.count == 1 ? String.localized("Includes 1 tweak") : .localized("Includes %lld tweaks", arguments: tweaks.count))
					.font(.roundedUI(.title3, weight: .bold))
					.foregroundStyle(.white)
					.padding(.leading, 18)
					.accessibilityAddTraits(.isHeader)
				ForEach(tweaks) { tweak in
					HStack(spacing: 14) {
						Image(systemName: tweak.known?.symbol ?? "puzzlepiece.extension")
							.font(.roundedUI(.title3, weight: .semibold))
							.foregroundStyle(.white)
							.frame(width: 44, height: 44)
							.background(_palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
							.accessibilityHidden(true)
						VStack(alignment: .leading, spacing: 2) {
							Text(tweak.known?.name ?? tweak.name)
								.font(.roundedUI(.headline, weight: .bold))
								.foregroundStyle(.white)
							if let known = tweak.known {
								Text(verbatim: known.about)
									.font(.roundedUI(.subheadline))
									.foregroundStyle(NullSignStyle.muted)
									.fixedSize(horizontal: false, vertical: true)
							} else if let version = tweak.version {
								Text(verbatim: "\(String.localized("Version")) \(version)")
									.font(.roundedUI(.subheadline))
									.foregroundStyle(NullSignStyle.muted)
							}
						}
						Spacer(minLength: 0)
					}
					.padding(16)
					.appPageCard(_palette)
					.accessibilityElement(children: .combine)
				}
			}
			.padding(.vertical, 4)
		}
	}

	private func _card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(title)
				.font(.roundedUI(.callout, weight: .bold))
				.foregroundStyle(.white)
				.accessibilityAddTraits(.isHeader)
			content()
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(16)
		.appPageCard(_palette)
	}

	@ViewBuilder
	private var _overview: some View {
		if let text = app.cleanedLocalizedDescription ?? app.subtitle, !text.isEmpty {
			_card(.localized("Overview")) {
				ExpandableText(text: text, lineLimit: 5, isOverview: true)
					.font(.roundedUI(.callout, weight: .medium))
			}
		}
	}

	@ViewBuilder
	private var _whatsNew: some View {
		let notes = _version?.localizedDescription ?? ""
		if !notes.isEmpty || app.versions != nil {
			_card(.localized("What's New")) {
				if !notes.isEmpty {
					ExpandableText(text: notes, lineLimit: 5, isOverview: true)
						.font(.roundedUI(.callout, weight: .medium))
						.id(_version?.id)
				}
				if app.versions != nil {
					NavigationLink {
						VersionHistoryView(app: app, source: source)
					} label: {
						_row(.localized("Version History"), systemImage: "clock.arrow.circlepath", trailing: "chevron.right")
					}
					.buttonStyle(.plain)
				}
			}
		}
	}

	@ViewBuilder
	private var _screenshots: some View {
		if let screenshotURLs = app.screenshotURLs, !screenshotURLs.isEmpty {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 12) {
					ForEach(screenshotURLs.indices, id: \.self) { index in
						LazyImage(url: screenshotURLs[index]) { state in
							if let image = state.image {
								image
									.resizable()
									.aspectRatio(contentMode: .fit)
									.frame(
										maxWidth: UIScreen.main.bounds.width - 40,
										maxHeight: 400
									)
									.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
									.overlay {
										RoundedRectangle(cornerRadius: 18, style: .continuous)
											.strokeBorder(.white.opacity(0.14), lineWidth: 1)
									}
									.onTapGesture {
										_selectedScreenshotIndex = index
										_isScreenshotPreviewPresented = true
									}
							}
						}
					}
				}
				.padding(.horizontal, 20)
				.compatScrollTargetLayout()
			}
			.compatScrollTargetBehavior()
			.padding(.horizontal, -20)
			.accessibilityLabel(String.localized("Screenshots"))
		}
	}

	private func _row(_ title: String, systemImage: String, trailing: String = "arrow.up.right") -> some View {
		HStack(spacing: 12) {
			Image(systemName: systemImage)
				.foregroundStyle(_palette.line)
				.frame(width: 24)
			Text(title).foregroundStyle(.white)
			Spacer(minLength: 0)
			Image(systemName: trailing)
				.font(.caption.bold())
				.foregroundStyle(.white.opacity(0.35))
		}
		.font(.roundedUI(.callout, weight: .semibold))
		.frame(minHeight: 40)
		.contentShape(Rectangle())
	}

	private var _links: some View {
		VStack(spacing: 4) {
			if let bundleID = app.bundleID {
				Button { SourceAppActions.openAppStore(bundleID) } label: {
					_row(.localized("View on App Store"), systemImage: "bag")
				}
			}
			if let page = SourceAppActions.gitHubPage(of: app, in: source) {
				Button { UIApplication.shared.open(page) } label: {
					_row(.localized("Open in GitHub"), systemImage: "chevron.left.forwardslash.chevron.right")
				}
			}
			ForEach(app.descriptionLinks) { link in
				Button { link.tag.open(link.url) } label: {
					_row(link.tag.title, systemImage: link.tag.symbol)
				}
			}
			Button(action: _share) {
				_row(.localized("Share"), systemImage: "square.and.arrow.up", trailing: "chevron.right")
			}
		}
		.buttonStyle(.plain)
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
		.appPageCard(_palette)
	}

	private func _share() {
		let sharedString = """
		\(app.currentName) - \(app.currentVersionLabel ?? "0")
		\(app.currentDescription ?? .localized("An awesome application"))
		---
		\(source.website?.absoluteString ?? source.name ?? "")
		"""
		UIActivityViewController.show(activityItems: [sharedString])
	}

	@ViewBuilder
	private var _information: some View {
		let all: [(title: String, value: String?)] = [
			(.localized("Developer"), app.developer),
			(.localized("Category"), app.category?.capitalized),
			(.localized("Version"), _version?.label ?? app.currentVersionLabel),
			(.localized("Identifier"), app.realIdentifier)
		]
		let rows = all.filter { $0.value?.isEmpty == false }
		if !rows.isEmpty {
			_card(.localized("Information")) {
				ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
					if index > 0 { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
					HStack(alignment: .firstTextBaseline, spacing: 16) {
						Text(row.title).foregroundStyle(NullSignStyle.muted)
						Spacer(minLength: 0)
						Text(row.value ?? "")
							.foregroundStyle(.white)
							.multilineTextAlignment(.trailing)
					}
					.font(.roundedUI(.subheadline, weight: .medium))
					.padding(.vertical, 3)
					.contentShape(Rectangle())
					.contextMenu {
						Button {
							UIPasteboard.general.string = row.value
						} label: {
							Label(.localized("Copy"), systemImage: "doc.on.doc")
						}
					}
				}
			}
		}
	}

	@ViewBuilder
	private var _permissions: some View {
		if let appPermissions = app.appPermissions {
			_card(.localized("Permissions")) {
				if let entitlements = appPermissions.entitlements {
					NBTitleWithSubtitleView(
						title: .localized("Entitlements"),
						subtitle: entitlements.map(\.name).joined(separator: "\n")
					)
				} else {
					Text(.localized("No Entitlements listed."))
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
				if let privacyItems = appPermissions.privacy {
					ForEach(privacyItems, id: \.self) { item in
						NBTitleWithSubtitleView(
							title: item.name,
							subtitle: item.usageDescription
						)
					}
				} else {
					Text(.localized("No Privacy Permissions listed."))
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			}
		}
	}
}

// MARK: - SourceAppsDetailView (Extension): Bottom
extension SourceAppsDetailView {
	private var _actionBar: some View {
		VStack(alignment: .leading, spacing: 10) {
			if let choice {
				Button {
					NBHaptic.tap()
					choice.select()
				} label: {
					WideActionLabel(
						title: .localized(choice.isSelected ? "Selected" : "Select"),
						systemImage: choice.isSelected ? "checkmark" : nil,
						fill: choice.isSelected ? Color(white: 0.17) : _palette.button
					)
				}
				.buttonStyle(NullSignPressableStyle())
			} else {
				if _certificates.isEmpty { _certificateNotice }
				DownloadButtonView(app: app, source: source, fill: _palette.button, olderVersion: _picked)
					.frame(maxWidth: .infinity, minHeight: WideActionLabel.height)
			}
		}
		.padding(.horizontal, 20)
		.padding(.top, 22)
		.padding(.bottom, 8)
		.frame(maxWidth: 700)
		.frame(maxWidth: .infinity)
		.reportsBottomBarHeight()
		.background {
			LinearGradient(
				stops: [
					.init(color: AppPalette.page.opacity(0), location: 0),
					.init(color: AppPalette.page.opacity(0.94), location: 0.3),
					.init(color: AppPalette.page, location: 1)
				],
				startPoint: .top,
				endPoint: .bottom
			)
			.ignoresSafeArea()
			.allowsHitTesting(false)
		}
	}

	/// Get still works without one: the app waits in Library, unsigned.
	private var _certificateNotice: some View {
		Button {
			_isCertificatesPresented = true
		} label: {
			HStack(alignment: .firstTextBaseline, spacing: 8) {
				Image(systemName: "xmark.octagon.fill")
				Text(.localized("There's no certificate to sign with. Tap to add one."))
					.multilineTextAlignment(.leading)
			}
			.font(.roundedUI(.footnote, weight: .semibold))
			.foregroundStyle(Color(red: 1, green: 0.36, blue: 0.3))
			.padding(.horizontal, 16)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

private extension View {
	/// The page's rounded design would win over a font's own.
	@ViewBuilder
	func fontDesignIfAvailable(_ design: Font.Design) -> some View {
		if #available(iOS 16.1, *) {
			fontDesign(design)
		} else {
			self
		}
	}
}

// MARK: - ASRepository.App Link Tag Helpers
extension ASRepository.App {
	var descriptionLinks: [TaggedLink] {
		LinkTagParser.links(in: localizedDescription)
	}

	var cleanedLocalizedDescription: String? {
		LinkTagParser.strip(from: localizedDescription)
	}
}
