//
//  SigningCard.swift
//  NullSign
//

import SwiftUI
import PhotosUI
import NimbleViews
import NimbleExtensions

/// Everything that can be changed about an app before it's signed
struct SigningCard: View {
	enum Tab: CaseIterable, FolderTab {
		case app, certificate, tweaks, advanced

		var title: String {
			switch self {
			case .app: .localized("App")
			case .certificate: .localized("Certificate")
			case .tweaks: .localized("Tweaks")
			case .advanced: .localized("Advanced")
			}
		}

		var systemImage: String {
			switch self {
			case .app: "app"
			case .certificate: "checkmark.seal"
			case .tweaks: "puzzlepiece.extension"
			case .advanced: "gearshape"
			}
		}
	}

	let app: AppInfoPresentable
	@Binding var options: Options
	@Binding var appIcon: UIImage?
	let certificate: CertificatePair?
	var identifierSuggestion: String?
	/// Nothing when the certificate and properties are set somewhere else,
	/// such as a batch sharing them across every app
	var selectedCertificate: Binding<String>?

	@State private var _tab = Tab.app
	@State private var _isAltPickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _selectedPhoto: PhotosPickerItem?
	@State private var _description: String?
	@State private var _capabilities: CapabilityCheck?
	/// Entries in the selected entitlements file that don't cleanly match the
	/// selected certificate's profile. Reading both files is too slow for every redraw.
	@State private var _entitlementsFlagCount = 0

	init(
		app: AppInfoPresentable,
		options: Binding<Options>,
		appIcon: Binding<UIImage?>,
		certificate: CertificatePair?,
		identifierSuggestion: String? = nil,
		selectedCertificate: Binding<String>? = nil
	) {
		self.app = app
		self._options = options
		self._appIcon = appIcon
		self.certificate = certificate
		self.identifierSuggestion = identifierSuggestion
		self.selectedCertificate = selectedCertificate
		__description = State(initialValue: app.appDescription)
	}

	private var _tabs: [Tab] {
		selectedCertificate == nil ? [.app, .tweaks, .advanced] : Tab.allCases
	}

	private var _supportsPlatform: Bool {
		certificate.map { Storage.shared.certificate($0, supports: app.platform) } ?? true
	}

	private var _activeInjectionCount: Int {
		options.tweakInjections?.filter(\.enabled).count ?? 0
	}

	/// The ones on each tab's rows, which color the card
	private func _icons(_ tab: Tab) -> [CardIcon] {
		switch tab {
		case .app:
			return [appIcon.map { CardIcon($0, key: "custom-\($0.hash)") } ?? CardIcon(app: app)]
		case .certificate:
			return [CardIcon(systemImage: "checkmark.seal", tint: _needsAttention(.certificate) ? NullSignStyle.warning : nil)]
		case .tweaks:
			return ["syringe", "doc.text.magnifyingglass", "shippingbox"].map { CardIcon(systemImage: $0) }
		case .advanced:
			return ["checkmark.seal", "doc.text", "slider.horizontal.3", "checkmark.shield"].map { CardIcon(systemImage: $0) }
		}
	}

	/// A problem on a closed tab would otherwise go unseen
	private func _needsAttention(_ tab: Tab) -> Bool {
		switch tab {
		case .app, .tweaks: false
		case .certificate: certificate == nil || !_supportsPlatform || (_capabilities?.problemCount ?? 0) > 0
		case .advanced: _entitlementsFlagCount > 0
		}
	}

	// MARK: Body
	var body: some View {
		FolderCard(tabs: _tabs, selection: $_tab, needsAttention: _needsAttention, icons: _icons) { tab in
			switch tab {
			case .app: _appRows
			case .certificate: _certificateRows
			case .tweaks: _tweakRows
			case .advanced: _advancedRows
			}
		}
		.sheet(isPresented: $_isAltPickerPresenting) {
			NavigationStack {
				SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: true)
			}
		}
		.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
		.onChange(of: _selectedPhoto) { newValue in
			guard let newValue else { return }

			Task {
				if
					let data = try? await newValue.loadTransferable(type: Data.self),
					let image = UIImage(data: data)?.resizeToSquare()
				{
					appIcon = image
				}
			}
		}
		// Runs again on the way back from the editor
		.task(id: [certificate?.uuid, options.appEntitlementsFile?.path]) {
			guard let fileURL = options.appEntitlementsFile else {
				_entitlementsFlagCount = 0
				return
			}
			let dict = (NSDictionary(contentsOf: fileURL) as? [String: Any]) ?? [:]
			_entitlementsFlagCount = PlistDiff.flaggedCount(in: dict, against: PlistDiff.grantedEntitlements(for: certificate))
		}
		.task(id: [certificate?.uuid, options.appIdentifier]) {
			guard selectedCertificate != nil, let certificate else {
				_capabilities = nil
				return
			}
			let check = await CapabilityCheck.run(app: app, certificate: certificate, identifier: options.appIdentifier)
			if !Task.isCancelled { _capabilities = check }
		}
	}
}

// MARK: - Extension: View (App)
extension SigningCard {
	@ViewBuilder
	private var _appRows: some View {
		_iconMenu
		FolderCardDivider()
		_link(.localized("Name"), systemImage: "character.cursor.ibeam", value: options.appName ?? app.name ?? String.localized("Unknown")) {
			SigningPropertiesView(
				title: .localized("Name"),
				initialValue: options.appName ?? (app.name ?? ""),
				bindingValue: $options.appName,
				originalValue: app.name
			)
		}
		NullSignSettingsDivider()
		_link(.localized("Identifier"), systemImage: "person.text.rectangle", value: options.appIdentifier ?? app.identifier ?? String.localized("Unknown")) {
			SigningPropertiesView(
				title: .localized("Identifier"),
				initialValue: options.appIdentifier ?? (app.identifier ?? ""),
				bindingValue: $options.appIdentifier,
				originalValue: app.originalIdentifier ?? app.identifier,
				suggestion: identifierSuggestion,
				identitiesOf: app
			)
		}
		NullSignSettingsDivider()
		_link(.localized("Version"), systemImage: "number", value: options.appVersion ?? app.version ?? String.localized("Unknown")) {
			SigningPropertiesView(
				title: .localized("Version"),
				initialValue: options.appVersion ?? (app.version ?? ""),
				bindingValue: $options.appVersion,
				originalValue: app.version
			)
		}
		NullSignSettingsDivider()
		_link(.localized("Description"), systemImage: "text.alignleft", value: _description ?? String.localized("None")) {
			SigningDescriptionView(
				title: .localized("Description"),
				initialValue: _description ?? "",
				onSave: { newValue in
					Storage.shared.updateDescription(for: app, description: newValue)
					_description = newValue
				}
			)
		}
		.copyableText(_description ?? "")
	}

	private var _iconMenu: some View {
		Menu {
			Button(.localized("Select Alternative Icon"), systemImage: "app.dashed") {
				Presentation.afterDismiss { _isAltPickerPresenting = true }
			}
			Button(.localized("Choose from Files"), systemImage: "folder") {
				DocumentPicker.open([.image], folder: .icons) { urls in
					guard let url = urls.first else { return }
					appIcon = UIImage.fromFile(url)?.resizeToSquare()
				}
			}
			Button(.localized("Choose from Photos"), systemImage: "photo") {
				Presentation.afterDismiss { _isImagePickerPresenting = true }
			}
		} label: {
			HStack(spacing: 12) {
				if let appIcon {
					Image(uiImage: appIcon)
						.appIconStyle(size: 60)
				} else {
					FRAppIconView(app: app, size: 60)
				}
				VStack(alignment: .leading, spacing: 5) {
					Text(options.appName ?? app.name ?? String.localized("Unknown"))
						.font(.roundedUI(.headline))
						.foregroundStyle(.white)
						.lineLimit(2)
						.multilineTextAlignment(.leading)
					PlatformBadge(platform: app.platform)
				}
				Spacer(minLength: 4)
				RowPill(title: .localized("Icon"), style: .onCard)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.padding(.vertical, 10)
		.accessibilityLabel(String.localized("Change Icon"))
	}
}

// MARK: - Extension: View (Certificate)
extension SigningCard {
	@ViewBuilder
	private var _certificateRows: some View {
		if let selectedCertificate {
			if let certificate {
				NavigationLink {
					CertificatesView(selectedCert: selectedCertificate)
				} label: {
					HStack(spacing: 12) {
						CertificatesCellView(cert: certificate)
							// It loads its details once, so another certificate needs another cell
							.id(certificate.objectID)
						_chevron
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)

				if let check = _capabilities, !check.items.isEmpty {
					FolderCardDivider()
					NavigationLink {
						AppCapabilitiesView(check: check)
					} label: {
						NullSignSettingsRow(
							title: .localized("Capabilities"),
							detail: check.problemCount > 0 ? String.localized("Some features may not work with this certificate.") : nil,
							systemImage: check.problemCount > 0 ? "exclamationmark.triangle" : "checkmark.shield",
							value: check.problemCount > 0 ? check.problemCount.formatted() : nil,
							tint: check.problemCount > 0 ? NullSignStyle.warning : .white
						)
					}
					.buttonStyle(.plain)
				}
			} else {
				NavigationLink {
					CertificatesView(selectedCert: selectedCertificate)
				} label: {
					NullSignSettingsRow(
						title: .localized("No Certificate"),
						detail: .localized("Choose or import one to sign this app."),
						systemImage: "checkmark.seal",
						tint: NullSignStyle.warning
					)
				}
				.buttonStyle(.plain)
			}

			if !_supportsPlatform {
				Label(
					app.platform == .tvOS
						? String.localized("This certificate's profile doesn't include tvOS. Choose one that does to sign this Apple TV app.")
						: String.localized("This certificate is for Apple TV apps. Choose an iOS certificate to sign this iPhone app."),
					systemImage: "exclamationmark.triangle.fill"
				)
				.font(.roundedUI(.footnote))
				.foregroundStyle(NullSignStyle.warning)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.vertical, 10)
			}
		}
	}
}

// MARK: - Extension: View (Tweaks, Advanced)
extension SigningCard {
	@ViewBuilder
	private var _tweakRows: some View {
		_link(.localized("Tweaks"), systemImage: "syringe", value: _badge(_activeInjectionCount)) {
			SigningTweaksView(app: app, options: $options)
		}
		NullSignSettingsDivider()
		_link(.localized("Existing Dylibs"), systemImage: "doc.text.magnifyingglass", value: _badge(options.disInjectionFiles.count)) {
			SigningDylibView(app: app, options: $options.optional())
		}
		NullSignSettingsDivider()
		_link(.localized("Frameworks & PlugIns"), systemImage: "shippingbox", value: _badge(options.removeFiles.count)) {
			SigningFrameworksView(app: app, options: $options.optional())
		}
	}

	@ViewBuilder
	private var _advancedRows: some View {
		_link(
			.localized("Entitlements"),
			detail: .localized("Experimental"),
			systemImage: "checkmark.seal",
			value: _badge(_entitlementsFlagCount) ?? (options.appEntitlementsFile == nil ? nil : String.localized("Custom"))
		) {
			SigningEntitlementsView(bindingValue: $options.appEntitlementsFile, app: app, certificate: certificate)
		}
		NullSignSettingsDivider()
		_link(.localized("Info.plist"), detail: .localized("Experimental"), systemImage: "doc.text", value: _badge(options.infoPlistChangeCount)) {
			SigningInfoPlistView(app: app, options: $options)
		}

		if selectedCertificate != nil {
			NullSignSettingsDivider()
			_link(.localized("Properties"), systemImage: "slider.horizontal.3") {
				Form { SigningOptionsView(
					options: $options,
					temporaryOptions: OptionsManager.shared.options
				)}
				.scrollContentBackground(.hidden)
				.nullSignPage()
				.navigationTitle(.localized("Properties"))
			}
			NullSignSettingsDivider()
			_link(.localized("Scan for Escapes"), systemImage: "checkmark.shield") {
				EscapeScanPresenter.view(for: app, options: options, isPushed: true)
			}
		}
	}

	private func _badge(_ count: Int) -> String? {
		count > 0 ? count.formatted() : nil
	}

	private var _chevron: some View {
		Image(systemName: "chevron.right")
			.font(.roundedUI(.footnote, weight: .semibold))
			.foregroundStyle(NullSignStyle.faint)
	}

	private func _link<Destination: View>(
		_ title: String,
		detail: String? = nil,
		systemImage: String,
		value: String? = nil,
		@ViewBuilder destination: @escaping () -> Destination
	) -> some View {
		NavigationLink {
			destination()
		} label: {
			NullSignSettingsRow(title: title, detail: detail, systemImage: systemImage, value: value)
		}
		.buttonStyle(.plain)
	}
}
