//
//  SettingsView.swift
//  NullSign
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import NimbleViews
import UIKit
import Darwin
import IDeviceSwift

// MARK: - View
/// NullSign's Settings: the signing identity, then every settings page on a
/// card with a tab for each group. NullSign's donation card and its alternate app
/// icons (Feather and NullSign artwork) aren't part of NullSign.
struct SettingsView: View {
    @ObservedObject private var _selfUpdate = SelfUpdateManager.shared
    @ObservedObject private var _appleTV = AppleTVManager.shared
    @AppStorage("Feather.installationMethod") private var _installationMethod = 0
    @State private var _isCertificatesPresenting = false
    @State private var _search = ""
    @AppStorage("NullSign.settingsTab") private var _tab = Tab.signing

    // MARK: Fetch
    @FetchRequest(
        entity: CertificatePair.entity(),
        sortDescriptors: CertificatePair.sortDescriptors,
        animation: .snappy
    ) private var _certificates: FetchedResults<CertificatePair>

    private let _githubUrl = "https://github.com/nulldev85/NullSign"

    private var _build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    // MARK: Body
    var body: some View {
        NBNavigationView(.localized("Settings"), displayMode: .inline) {
            ScrollView {
                VStack(spacing: 20) {
                    NullSignSearchField(prompt: .localized("Search Settings"), text: $_search)

                    if _query.isEmpty {
                        NullSignIdentityCard(certificate: NullSignIdentity.activeCertificate(in: Array(_certificates))) {
                            _isCertificatesPresenting = true
                        }

                        FolderCard(tabs: Tab.allCases, selection: $_tab, icons: { $0.icons }) { tab in
                            switch tab {
                            case .signing: _signingRows
                            case .app: _appRows
                            case .files: _filesRows
                            case .maintenance: _maintenanceRows
                            case .about: _aboutRows
                            }
                        }

                        Text("Apps are signed on this device. Certificates and passwords never leave it.")
                            .font(.roundedUI(.footnote))
                            .foregroundStyle(NullSignStyle.faint)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 12)
                    } else {
                        _results
                    }
                }
                .padding(.horizontal, FolderCardMetrics.margin)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .nullSignPage()
            .navigationDestination(isPresented: $_isCertificatesPresenting) {
                CertificatesView()
            }
        }
        .tint(NullSignStyle.accent)
        .nullSignTypography()
    }
}

// MARK: - Search
extension SettingsView {
    private var _query: String {
        _search.trimmingCharacters(in: .whitespaces)
    }

    private var _pageMatches: [SettingsPage] {
        SettingsPage.allCases.filter { $0.title.localizedCaseInsensitiveContains(_query) }
    }

    private var _settingMatches: [(page: SettingsPage, title: String)] {
        SettingsPage.allCases.flatMap { page in
            page.settings
                .filter { $0.localizedCaseInsensitiveContains(_query) }
                .map { (page, $0) }
        }
    }

    @ViewBuilder
    private var _results: some View {
        if _pageMatches.isEmpty && _settingMatches.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(NullSignStyle.faint)
                Text(verbatim: String.localized("No settings match “%@”.", arguments: _query))
                    .font(.roundedUI(.subheadline))
                    .foregroundStyle(NullSignStyle.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        } else {
            if !_pageMatches.isEmpty {
                NullSignSettingsSection(.localized("Pages")) {
                    ForEach(Array(_pageMatches.enumerated()), id: \.offset) { index, page in
                        if index > 0 { NullSignSettingsDivider() }
                        _searchLink(SettingsRoute(page: page), title: page.title, detail: nil, systemImage: page.systemImage)
                    }
                }
            }
            if !_settingMatches.isEmpty {
                NullSignSettingsSection(.localized("Settings")) {
                    ForEach(Array(_settingMatches.enumerated()), id: \.offset) { index, match in
                        if index > 0 { NullSignSettingsDivider() }
                        _searchLink(
                            SettingsRoute(page: match.page, focus: match.title),
                            title: match.title,
                            detail: match.page.title,
                            systemImage: match.page.systemImage
                        )
                    }
                }
            }
        }
    }

    private func _searchLink(_ route: SettingsRoute, title: String, detail: String?, systemImage: String) -> some View {
        NavigationLink {
            Group {
                if let focus = route.focus {
                    SettingsFocusedPage(page: route.page, focus: focus)
                } else {
                    route.page.destination
                }
            }
            .nullSignPage()
        } label: {
            NullSignSettingsRow(title: title, detail: detail, systemImage: systemImage)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tabs
extension SettingsView {
    enum Tab: String, CaseIterable, FolderTab {
        case signing, app, files, maintenance, about

        var title: String {
            switch self {
            case .signing: .localized("Signing")
            case .app: .localized("App")
            case .files: .localized("Files")
            case .maintenance: .localized("Maintenance")
            case .about: .localized("About")
            }
        }

        var systemImage: String {
            switch self {
            case .signing: "checkmark.seal"
            case .app: "gearshape"
            case .files: "folder"
            case .maintenance: "wrench.and.screwdriver"
            case .about: "info.circle"
            }
        }

        /// The ones on its rows below, which color the card.
        var icons: [CardIcon] {
            let symbols = switch self {
            case .signing: ["checkmark.seal", "signature", "puzzlepiece.extension", "arrow.down.app", "appletv.fill"]
            case .app: ["circle.lefthalf.filled", "square.stack.3d.up", "externaldrive.connected.to.line.below", "arrow.down.circle", "bell.badge", "hand.raised", "arrow.triangle.2.circlepath"]
            case .files: ["shippingbox", "externaldrive.badge.wifi", "folder"]
            case .maintenance: ["internaldrive", "clock", "list.bullet", "clock.arrow.circlepath", "trash"]
            case .about: ["info.circle", "exclamationmark.bubble", "safari"]
            }
            return symbols.map { CardIcon(systemImage: $0) }
        }
    }
}

// MARK: - Rows
extension SettingsView {
    private var _signingRows: some View {
        Group {
            _link(.localized("Certificates"), systemImage: "checkmark.seal", value: _certificates.count.description) {
                CertificatesView()
            }
            NullSignSettingsDivider()
            _link(.localized("Signing Defaults"), systemImage: "signature") {
                ConfigurationView()
            }
            NullSignSettingsDivider()
            _link(.localized("Tweaks"), systemImage: "puzzlepiece.extension") {
                TweakLibraryList().navigationTitle(.localized("Tweaks"))
            }
            NullSignSettingsDivider()
            _link(
                .localized("Installation Method"),
                systemImage: "arrow.down.app",
                value: _installationMethod == 0 ? String.localized("Server") : String.localized("Pairing")
            ) {
                InstallationView()
            }
            NullSignSettingsDivider()
            _link(
                .localized("Apple TV"),
                systemImage: "appletv.fill",
                value: _appleTV.pairedDevice?.name ?? String.localized("Not Paired")
            ) {
                AppleTVPairingView()
            }
        }
    }

    private var _appRows: some View {
        Group {
            _link(.localized("Appearance"), systemImage: "circle.lefthalf.filled") {
                AppearanceView()
            }
            NullSignSettingsDivider()
            _link(.localized("Tab Bar"), systemImage: "square.stack.3d.up") {
                TabBarSettingsView()
            }
            NullSignSettingsDivider()
            _link(.localized("Sources"), systemImage: "externaldrive.connected.to.line.below") {
                SourcesSettingsView()
            }
            NullSignSettingsDivider()
            _link(.localized("Downloads"), systemImage: "arrow.down.circle") {
                DownloadsSettingsView()
            }
            NullSignSettingsDivider()
            _link(.localized("Notifications"), systemImage: "bell.badge") {
                ToastSettingsView()
            }
            NullSignSettingsDivider()
            _link(.localized("Confirmations"), systemImage: "hand.raised") {
                ConfirmationsView()
            }
            NullSignSettingsDivider()
            _link(
                .localized("Updates"),
                systemImage: "arrow.triangle.2.circlepath",
                value: _selfUpdate.available != nil ? String.localized("Available") : nil
            ) {
                UpdatesSettingsView()
            }
        }
    }

    private var _filesRows: some View {
        Group {
            _link(.localized("Files & Compression"), systemImage: "shippingbox") {
                FilesCompressionView()
            }
            NullSignSettingsDivider()
            _link(.localized("Web Manager"), systemImage: "externaldrive.badge.wifi") {
                WebManagerView()
            }
            NullSignSettingsDivider()
            Menu {
                Button(.localized("Open Documents"), systemImage: "folder") {
                    UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
                }
                Button(.localized("Open Archives"), systemImage: "archivebox") {
                    UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
                }
                Button(.localized("Open Certificates"), systemImage: "checkmark.seal") {
                    UIApplication.open(FileManager.default.certificates.toSharedDocumentsURL()!)
                }
            } label: {
                NullSignSettingsRow(title: .localized("Open in Files"), detail: nil, systemImage: "folder")
            }
            .buttonStyle(.plain)
        }
    }

    private var _maintenanceRows: some View {
        Group {
            _link(.localized("Storage"), systemImage: "internaldrive") {
                StorageView()
            }
            NullSignSettingsDivider()
            _link(.localized("History"), systemImage: "clock") {
                InstallHistoryView()
            }
            NullSignSettingsDivider()
            _link(.localized("Activity Logs"), systemImage: "list.bullet") {
                LogsHistoryView()
            }
            NullSignSettingsDivider()
            _link(.localized("Backup & Restore"), systemImage: "clock.arrow.circlepath") {
                BackupView()
            }
            NullSignSettingsDivider()
            _link(.localized("Reset"), systemImage: "trash") {
                ResetView()
            }
        }
    }

    private var _aboutRows: some View {
        Group {
            _link(
                .localized("About NullSign"),
                systemImage: "info.circle",
                value: "\(Bundle.main.version) (\(_build))"
            ) {
                AboutView()
            }
            NullSignSettingsDivider()
            Button {
                _submitFeedback()
            } label: {
                NullSignSettingsRow(title: .localized("Submit Feedback"), detail: nil, systemImage: "exclamationmark.bubble", showsChevron: false)
            }
            .buttonStyle(.plain)
            NullSignSettingsDivider()
            Button {
                UIApplication.open(_githubUrl)
            } label: {
                NullSignSettingsRow(title: .localized("GitHub Repository"), detail: nil, systemImage: "safari", showsChevron: false)
            }
            .buttonStyle(.plain)
        }
    }

    /// A settings row that opens a screen.
    private func _link<Destination: View>(
        _ title: String,
        systemImage: String,
        value: String? = nil,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
                .nullSignPage()
        } label: {
            NullSignSettingsRow(title: title, detail: nil, systemImage: systemImage, value: value)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Feedback
extension SettingsView {
    private func _submitFeedback() {
        let bugAction: UIAlertAction = .init(title: .localized("Bug Report"), style: .default) { _ in
            UIApplication.open(_makeGitHubIssueURL(url: _githubUrl))
        }

        let chooseAction: UIAlertAction = .init(title: .localized("Other"), style: .default) { _ in
            UIApplication.open(URL(string: "\(_githubUrl)/issues/new/choose")!)
        }

        UIAlertController.showAlertWithCancel(
            title: .localized("Submit Feedback"),
            message: nil,
            actions: [bugAction, chooseAction]
        )
    }

    private func _makeGitHubIssueURL(url: String) -> String {
        var configurationSection = "### App Configuration:\n"

        switch UserDefaults.standard.integer(forKey: "Feather.installationMethod") {
        case 0: // Server
            configurationSection += "- Install method: `Server`\n"
            configurationSection += "  - On-device certificate trusted: `\(LocalCertificate.isTrusted)`\n"
        case 1: // idevice
            let pairingPath = HeartbeatManager.pairingFile()
            let pairingExists = FileManager.default.fileExists(atPath: pairingPath)
            let pairingStatus = pairingExists ? "`Present`" : "`Not Present`"
            configurationSection += "- Install method: `idevice`\n"
            configurationSection += "  - Pairing file: \(pairingStatus)\n"
        default:
            configurationSection += "- Install method: `Unknown`\n"
        }

        let body = """
		### Device Information
		- Device: `\(MobileGestalt().getStringForName("PhysicalHardwareNameString") ?? "Unknown")`
		- iOS Version: `\(UIDevice.current.systemVersion)`
		- App Version: `\(Bundle.main.version)`

		\(configurationSection)

		### Issue Description
		<!-- Describe your issue here -->

		### Steps to Reproduce
		1.
		2.
		3.

		### Expected Behavior

		### Actual Behavior
		"""
        let encodedTitle = "[Bug] replace this with a descriptive title "
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let encodedBody = body
			.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return "\(url)/issues/new?template=bug.yml&title=\(encodedTitle)&text=\(encodedBody)"
    }
}
