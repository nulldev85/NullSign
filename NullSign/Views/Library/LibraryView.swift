//
//  ContentView.swift
//  NullSign
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews
import NimbleExtensions

// MARK: - View
/// NullSign's Signer tab: the library in NullSign's look (overview, signing
/// identity, search and scope, app cards), on NullSign's library behavior
/// (reordering, batch sign/install/delete, update routing, install queue).
struct LibraryView: View {
    /// Watching the observer itself would redraw everything on every tab switch.
    @State private var _highlightedUUID: String?
    @ObservedObject private var _updateChecker = AppUpdateChecker.shared
    @ObservedObject private var _selfUpdate = SelfUpdateManager.shared
    @ObservedObject private var _installQueue = InstallQueue.shared
    @ObservedObject private var _installedTracker = InstalledAppsTracker.shared
    @ObservedObject private var _iconColors = IconColors.shared
    @Environment(\.scenePhase) private var _scenePhase
    @State private var _selfUpdateNotes: SelfUpdateRelease?
    @AppStorage("NullSign.libraryShowsUpdates") private var _showsUpdates = true
    @Environment(\.accessibilityReduceMotion) private var _reduceMotion
    @State private var _updateRoute: UpdateRoute?

    @State private var _selectedInfoAppPresenting: AnyApp?
    @State private var _selectedSigningAppPresenting: AnyApp?
    @State private var _isDownloadingPresenting = false
    @State private var _alertDownloadString: String = "" // for _isDownloadingPresenting
    @State private var _isCertificatesPresenting = false
    @State private var _isHistoryPresenting = false
    @State private var _isCheckingForUpdates = false

    // MARK: Selection State
    @State private var _selectedAppUUIDs: Set<String> = []
    @State private var _editMode: EditMode = .inactive
    @State private var _batchRequest: BatchRequest?

    @State private var _searchText = ""
    @State private var _selectedScope: Scope = .all
    @AppStorage("NullSign.librarySort") private var _sortRaw = ""
    @State private var _sizes: [String: Int64] = [:]

    @State private var scrollProxy: ScrollViewProxy?

    @Namespace private var _namespace

    // MARK: Fetch
    @FetchRequest(
        entity: Signed.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Signed.sortIndex, ascending: true)],
        animation: .snappy
    ) private var _signedApps: FetchedResults<Signed>

    @FetchRequest(
        entity: Imported.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Imported.sortIndex, ascending: true)],
        animation: .snappy
    ) private var _importedApps: FetchedResults<Imported>

    @FetchRequest(
        entity: CertificatePair.entity(),
        sortDescriptors: CertificatePair.sortDescriptors,
        animation: .snappy
    ) private var _certificates: FetchedResults<CertificatePair>

    // MARK: Computed Properties
    private var filteredSignedApps: [Signed] {
        _sorted(_signedApps.filter(_matches))
    }

    private var filteredImportedApps: [Imported] {
        _sorted(_importedApps.filter(_matches))
    }

    private var filteredInstalledApps: [AnyApp] {
        var seen: Set<String> = []
        let all: [AppInfoPresentable] = _signedApps.map { $0 as AppInfoPresentable }
            + _importedApps.map { $0 as AppInfoPresentable }
        return all.compactMap { app in
            guard let id = app.identifier, _installedTracker.isInstalled(id) else { return nil }
            guard seen.insert(id).inserted else { return nil }
            guard _searchText.isEmpty || (app.name?.localizedCaseInsensitiveContains(_searchText) ?? false) else { return nil }
            return AnyApp(base: app)
        }
    }

    private var filteredStandaloneInstalledRecords: [InstalledAppRecord] {
        let libraryIDs = Set(_signedApps.compactMap(\.identifier) + _importedApps.compactMap(\.identifier))
        return _installedTracker.records.filter { record in
            guard !libraryIDs.contains(record.bundleID) else { return false }
            return _searchText.isEmpty || record.name.localizedCaseInsensitiveContains(_searchText)
        }
    }

    private var _installedCount: Int {
        var seen: Set<String> = []
        let all: [AppInfoPresentable] = _signedApps.map { $0 as AppInfoPresentable }
            + _importedApps.map { $0 as AppInfoPresentable }
        for app in all {
            if let id = app.identifier, _installedTracker.isInstalled(id) {
                seen.insert(id)
            }
        }
        for record in _installedTracker.records {
            seen.insert(record.bundleID)
        }
        return seen.count
    }

    private var _installedRefreshKey: String {
        (_signedApps.compactMap(\.identifier) + _importedApps.compactMap(\.identifier))
            .sorted()
            .joined(separator: "\n")
    }

    private func _isInstalled(_ app: AppInfoPresentable) -> Bool {
        _installedTracker.isInstalled(app.identifier)
    }

    private func _refreshInstalledApps() {
        let ids = _signedApps.compactMap(\.identifier) + _importedApps.compactMap(\.identifier)
        _installedTracker.refresh(libraryBundleIDs: ids)
    }

    private func _matches(_ app: AppInfoPresentable) -> Bool {
        if _selectedScope == .updates, _update(for: app) == nil { return false }
        return _searchText.isEmpty || (app.name?.localizedCaseInsensitiveContains(_searchText) ?? false)
    }

    private func _update(for app: AppInfoPresentable) -> AppUpdate? {
        _updateChecker.update(for: app).flatMap { $0.libraryUUID == app.uuid ? $0 : nil }
    }

    private var shouldShowSignedSection: Bool {
        _selectedScope != .imported && _selectedScope != .installed
    }

    private var shouldShowImportedSection: Bool {
        _selectedScope != .signed && _selectedScope != .installed
    }

    private var _hasApps: Bool {
        !_signedApps.isEmpty || !_importedApps.isEmpty || !_installedTracker.records.isEmpty
    }

    private var _isEditing: Bool {
        _editMode.isEditing
    }

    private var _updateCount: Int {
        (_signedApps.map { $0 as AppInfoPresentable } + _importedApps.map { $0 as AppInfoPresentable })
            .filter { _update(for: $0) != nil }
            .count
    }

    // MARK: Body
    var body: some View {
        NBNavigationView(.localized("Signer"), displayMode: .inline) {
            mainContent
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if _hasApps {
                            Button {
                                _setEditing(!_isEditing)
                            } label: {
                                Text(_isEditing ? String.localized("Done") : String.localized("Select"))
                                    .font(.roundedUI(size: 15, weight: .bold))
                            }
                        }
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        if _hasApps && !_isEditing {
                            _updateCheckButton
                        }
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        if !_isEditing {
                            Menu {
                                importMenuActions
                                Section {
                                    Button(.localized("History"), systemImage: "clock") {
                                        _isHistoryPresenting = true
                                    }
                                }
                            } label: {
                                Label(.localized("Import"), systemImage: "plus")
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if _isEditing {
                        selectionActionBar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .environment(\.editMode, $_editMode)
                .navigationDestination(isPresented: $_isCertificatesPresenting) {
                    CertificatesView()
                }
                .navigationDestination(isPresented: $_isHistoryPresenting) {
                    InstallHistoryView().nullSignPage()
                }
                .sheet(item: $_selfUpdateNotes) { release in
                    SelfUpdateSheet(release: release)
                }
                .task {
                    // As in NullSign 1.x, opening the Signer looks for a newer
                    // NullSign (at most every six hours).
                    await _selfUpdate.checkIfNeeded()
                }
                .sheet(item: $_updateRoute) { route in
                    NavigationStack {
                        UpdatePickerView(route: route)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(.localized("Done")) { _updateRoute = nil }
                                }
                            }
                    }
                    .nullSignPage()
                }
                .sheet(item: $_selectedInfoAppPresenting) { app in
                    LibraryInfoView(app: app.base)
                        .nullSignTypography()
                }
                .fullScreenCover(item: $_batchRequest, onDismiss: InstallCleanup.flush) { request in
                    BatchSignView(apps: request.apps, mode: request.mode)
                        .nullSignTypography()
                }
                .fullScreenCover(item: $_selectedSigningAppPresenting) { app in
                    SigningView(app: app.base)
                        .nullSignTypography()
                        .compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
                }
                .alert(.localized("Import from URL"), isPresented: $_isDownloadingPresenting) {
                    urlImportAlert
                }
                .onChange(of: _editMode) { mode in
                    if mode == .inactive {
                        _selectedAppUUIDs.removeAll()
                    }
                }
                .onChange(of: _hasApps) { hasApps in
                    if !hasApps { _setEditing(false) }
                }
                // Watching all of it would redraw the library for every source that loads.
                .onReceive(SourcesViewModel.shared.$isFinished.dropFirst().receive(on: DispatchQueue.main)) { finished in
                    if finished { _isCheckingForUpdates = false }
                }
                .onAppear {
                    _refreshInstalledApps()
                }
                .task(id: _installedRefreshKey) {
                    _refreshInstalledApps()
                }
                .onChange(of: _scenePhase) { phase in
                    if phase == .active { _refreshInstalledApps() }
                }
                .task(id: _sort == .sizeLargest ? _signedApps.count + _importedApps.count : -1) {
                    await _loadSizes()
                }
                .onChange(of: _selectedScope) { scope in
                    if scope == .installed { _refreshInstalledApps() }
                }
                .onChange(of: _installQueue.apps.count) { _ in
                    _refreshInstalledApps()
                }
                .onChange(of: _installQueue.index) { _ in
                    _refreshInstalledApps()
                }
                .onChange(of: _installQueue.isFinished) { finished in
                    if finished {
                        _refreshInstalledApps()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            _refreshInstalledApps()
                        }
                    }
                }
        }
        .tint(NullSignStyle.accent)
    }

    // MARK: Main Content View
    private var mainContent: some View {
        ScrollViewReader { proxy in
            List {
                NullSignOverviewBanner(
                    title: "On this device",
                    value: (_signedApps.count + _importedApps.count).formatted(),
                    detail: "\(_signedApps.count) signed · \(_importedApps.count) imported",
                    systemImage: "checkmark.seal.fill"
                )
                .nullSignListRow(top: 0, bottom: 0, horizontal: 0)

                NullSignIdentityCard(certificate: NullSignIdentity.activeCertificate(in: Array(_certificates))) {
                    _isCertificatesPresenting = true
                }
                .nullSignListRow(top: 4, bottom: 6, horizontal: FolderCardMetrics.margin)

                if let release = _selfUpdate.available {
                    NullSignSelfUpdateBanner(selfUpdate: _selfUpdate, release: release) {
                        _selfUpdateNotes = release
                    }
                    .nullSignListRow(top: 4, bottom: 6, horizontal: FolderCardMetrics.margin)
                }

                if _hasApps {
                    _libraryTools
                        .nullSignListRow(top: 6, bottom: 14, horizontal: FolderCardMetrics.margin)

                    _card(_cardContent)

                    Color.clear
                        .frame(height: 20)
                        .nullSignListRow(top: 0, bottom: 0)
                } else {
                    _emptyLibrary
                        .nullSignListRow(top: 30, bottom: 30)
                }
            }
            .listStyle(.plain)
            // The card is made of rows, and some are short; don't pad them up to 44pt.
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            .nullSignPage()
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                scrollProxy = proxy
            }
            .onReceive(TabSelectionObserver.shared.$highlightedAppUUID) { uuid in
                if uuid != _highlightedUUID { _highlightedUUID = uuid }
            }
            .onChange(of: _highlightedUUID) { newUUID in
                if let uuid = newUUID {
                    withAnimation(.easeInOut(duration: 0.5)) {
                        proxy.scrollTo(uuid, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: Card
    /// What the open tab lists, and where each row sits on the card.
    private struct CardContent {
        let installed: [AnyApp]
        let records: [InstalledAppRecord]
        let signed: [Signed]
        let imported: [Imported]
        /// Only tabs that mix both kinds need to say which is which.
        let isLabeled: Bool
        let rows: FolderCardRows
        let tabs: [Scope]
        /// Counted once here, the card needs them in a few places.
        let counts: [Scope: Int]
        /// The top of every tab, for the card's color.
        let icons: [Scope: [CardIcon]]

        var recordsStart: Int { installed.count }
        var signedStart: Int { installed.count + records.count + (_hasSignedLabel ? 1 : 0) }
        var importedStart: Int { signedStart + signed.count + (_hasImportedLabel ? 1 : 0) }
        var isEmpty: Bool { installed.isEmpty && records.isEmpty && signed.isEmpty && imported.isEmpty }

        private var _hasSignedLabel: Bool { isLabeled && !signed.isEmpty }
        private var _hasImportedLabel: Bool { isLabeled && !imported.isEmpty }

        init(installed: [AnyApp], records: [InstalledAppRecord], signed: [Signed], imported: [Imported], isLabeled: Bool, tabs: [Scope], counts: [Scope: Int], icons: [Scope: [CardIcon]]) {
            self.installed = installed
            self.records = records
            self.signed = signed
            self.imported = imported
            self.isLabeled = isLabeled
            self.tabs = tabs
            self.counts = counts
            self.icons = icons

            func section(_ count: Int) -> [CGFloat] {
                guard count > 0 else { return [] }
                return (isLabeled ? [40] : []) + Array(repeating: 88, count: count)
            }
            let heights = Array(repeating: CGFloat(88), count: installed.count + records.count)
                + section(signed.count) + section(imported.count)
            rows = FolderCardRows(heights: heights.isEmpty ? [160] : heights)
        }
    }

    private var _cardContent: CardContent {
        let isInstalled = _selectedScope == .installed
        let updateCount = _updateCount
        let showsUpdates = updateCount > 0 || _selectedScope == .updates
        return CardContent(
            installed: isInstalled ? filteredInstalledApps : [],
            records: isInstalled ? filteredStandaloneInstalledRecords : [],
            signed: shouldShowSignedSection ? filteredSignedApps : [],
            imported: shouldShowImportedSection ? filteredImportedApps : [],
            isLabeled: _selectedScope == .all || _selectedScope == .updates,
            tabs: [.all, .installed, .signed, .imported] + (showsUpdates ? [.updates] : []),
            counts: [
                .all: _signedApps.count + _importedApps.count,
                .installed: _installedCount,
                .signed: _signedApps.count,
                .imported: _importedApps.count,
                .updates: updateCount
            ],
            icons: _icons
        )
    }

    /// Searching doesn't change these, or the color would follow along with every letter.
    private var _icons: [Scope: [CardIcon]] {
        let limit = IconColors.limit
        let signed = _sorted(Array(_signedApps)).map { $0 as AppInfoPresentable }
        let imported = _sorted(Array(_importedApps)).map { $0 as AppInfoPresentable }
        let all = signed + imported

        func icons(_ apps: [AppInfoPresentable]) -> [CardIcon] {
            apps.prefix(limit).map { CardIcon(app: $0) }
        }

        var seen: Set<String> = []
        // The card shows these unsorted.
        let library: [AppInfoPresentable] = _signedApps.map { $0 as AppInfoPresentable }
            + _importedApps.map { $0 as AppInfoPresentable }
        let installed = library.filter { app in
            guard let id = app.identifier, _installedTracker.isInstalled(id) else { return false }
            return seen.insert(id).inserted
        }
        let libraryIDs = Set(library.compactMap(\.identifier))
        let records = _installedTracker.records.filter { !libraryIDs.contains($0.bundleID) }.prefix(limit).map { record in
            CardIcon(key: "installed-\(record.bundleID)-\(record.installedAt.timeIntervalSince1970)") {
                InstalledAppsTracker.shared.iconImage(for: record.bundleID)
            }
        }

        return [
            .all: icons(all),
            .installed: Array((icons(installed) + records).prefix(limit)),
            .signed: icons(signed),
            .imported: icons(imported),
            .updates: icons(all.filter { _update(for: $0) != nil })
        ]
    }

    @ViewBuilder
    private func _card(_ content: CardContent) -> some View {
        let style = FolderCardStyle(tabs: content.tabs, selection: _selectedScope, palette: _iconColors.palette(for: content.icons[_selectedScope] ?? []))

        FolderCardHeader(tabs: content.tabs, selection: $_selectedScope, count: { content.counts[$0] }) { scope in
            FolderCardDetail(text: _detail(content.counts[scope] ?? 0))
        }
        .folderCardHeader(style, rows: content.rows)
        .loadsIconColors(content.tabs.map { content.icons[$0] ?? [] })
        .moveDisabled(true)

        ForEach(Array(content.installed.enumerated()), id: \.element.id) { index, entry in
            _cell(for: entry.base, prefersOpenAction: true)
                .folderCardRow(style, at: content.rows[index], dividerInset: 68)
        }
        ForEach(Array(content.records.enumerated()), id: \.element.id) { index, record in
            InstalledRecordCellView(record: record) {
                _installedTracker.removeRecord(bundleID: record.bundleID)
            }
            .folderCardRow(style, at: content.rows[content.recordsStart + index], dividerInset: 68)
        }

        if !content.signed.isEmpty {
            if content.isLabeled {
                _sectionLabel(.localized("Signed"), apps: content.signed.map { $0 as AppInfoPresentable }, systemImage: "checkmark.seal")
                    .folderCardRow(style, at: content.rows[content.signedStart - 1], padding: 10)
                    .moveDisabled(true)
            }
            ForEach(Array(content.signed.enumerated()), id: \.element.uuid) { index, app in
                _cell(for: app)
                    .folderCardRow(style, at: content.rows[content.signedStart + index], dividerInset: index == content.signed.count - 1 ? nil : 68)
            }
            .onMove(perform: _canReorder ? _moveSignedApps : nil)
        }

        if !content.imported.isEmpty {
            if content.isLabeled {
                _sectionLabel(.localized("Imported"), apps: content.imported.map { $0 as AppInfoPresentable }, systemImage: "tray.and.arrow.down")
                    .folderCardRow(style, at: content.rows[content.importedStart - 1], padding: 10)
                    .moveDisabled(true)
            }
            ForEach(Array(content.imported.enumerated()), id: \.element.uuid) { index, app in
                _cell(for: app)
                    .folderCardRow(style, at: content.rows[content.importedStart + index], dividerInset: 68)
            }
            .onMove(perform: _canReorder ? _moveImportedApps : nil)
        }

        if content.isEmpty {
            _noResults
                .folderCardRow(style, at: content.rows[0], padding: 24)
                .moveDisabled(true)
        }
    }

    private func _detail(_ count: Int) -> String {
        if _isEditing, !_selectedAppUUIDs.isEmpty {
            return .localized("%lld Selected", arguments: _selectedAppUUIDs.count)
        }
        return count == 1 ? .localized("1 App") : .localized("%@ Apps", arguments: count.formatted())
    }

    /// While selecting, a section's count shows how many of its apps are selected.
    private func _sectionLabel(_ title: String, apps: [AppInfoPresentable], systemImage: String) -> some View {
        let selected = apps.filter { app in
            guard let uuid = app.uuid else { return false }
            return _selectedAppUUIDs.contains(uuid)
        }.count

        return NullSignSectionLabel(
            title: _isEditing && selected > 0 ? "\(title) · \(selected) selected" : title,
            count: apps.count,
            prominent: true,
            systemImage: systemImage
        )
    }

    private func _cell(for app: AppInfoPresentable, prefersOpenAction: Bool = false) -> some View {
        LibraryCellView(
            app: app,
            selectedInfoAppPresenting: $_selectedInfoAppPresenting,
            selectedSigningAppPresenting: $_selectedSigningAppPresenting,
            selectedAppUUIDs: $_selectedAppUUIDs,
            isHighlighted: app.uuid == _highlightedUUID,
            isInstalled: _isInstalled(app),
            prefersOpenAction: prefersOpenAction,
            update: _showsUpdates || _selectedScope == .updates ? _update(for: app) : nil,
            onUpdate: _startUpdate,
            onSelectMore: { _beginSelection(with: app) },
            onRemoveFromInstalled: prefersOpenAction ? {
                if let bundleID = app.identifier {
                    _installedTracker.dismiss(bundleID: bundleID)
                }
            } : nil
        )
        .compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
        .id(app.uuid)
    }

    private func _startUpdate(_ update: AppUpdate) {
        if !_updateChecker.autoUpdate(update) {
            _updateRoute = UpdateRoute(key: update.id, sourceIDs: nil)
        }
    }

    // MARK: Tools
    private var _libraryTools: some View {
        HStack(spacing: 10) {
            NullSignSearchField(prompt: .localized("Search"), text: $_searchText)
            _sortMenu
        }
    }

    /// Refreshes every source; NullSign's update checker recomputes from them.
    private var _updateCheckButton: some View {
        Menu {
            Button(.localized("Check for Updates"), systemImage: "arrow.triangle.2.circlepath") {
                _checkForUpdates()
            }
            .disabled(_isCheckingForUpdates)
            Toggle(isOn: $_showsUpdates) {
                Label(.localized("Show Updates"), systemImage: "arrow.down.circle")
            }
        } label: {
            if _isCheckingForUpdates {
                ProgressView()
                    .controlSize(.small)
            } else {
                Text(_updateCheckTitle)
                    .font(.roundedUI(size: 15, weight: .bold))
                    .lineLimit(1)
            }
        } primaryAction: {
            _checkForUpdates()
        }
        // Toolbar menus don't always redraw their label when state changes,
        // which left the spinner running after the check finished.
        .id(_isCheckingForUpdates)
    }

    private var _updateCheckTitle: String {
        switch _updateCount {
        case 0: return .localized("Check for Updates")
        case 1: return .localized("1 Update")
        case let count: return "\(count) Updates"
        }
    }

    private func _checkForUpdates() {
        guard !_isCheckingForUpdates else { return }
        _isCheckingForUpdates = true
        Task {
            // NullSign's own update is checked alongside the library's.
            async let ownUpdate: Void = _selfUpdate.check()
            await SourcesViewModel.shared.fetchSources(Storage.shared.getSources(), refresh: true)
            await ownUpdate
            _isCheckingForUpdates = false
        }
    }

    // MARK: Empty States
    private var _emptyLibrary: some View {
        NullSignEmptyState(
            systemImage: "shippingbox",
            title: "No Apps Yet",
            message: _certificates.isEmpty
                ? "Import an IPA to get started. You'll also need a certificate, which you can add in Settings."
                : "Import an IPA from Files or a link to sign it."
        ) {
            VStack(spacing: 10) {
                Button {
                    _importFromFiles()
                } label: {
                    Text(.localized("Import from Files"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(NullSignPrimaryButtonStyle())

                Button {
                    _isDownloadingPresenting = true
                } label: {
                    Text(.localized("Import from URL"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(NullSignSecondaryButtonStyle())
            }
            // Size the stack to its widest label so both buttons hug their
            // text and still match each other.
            .fixedSize(horizontal: true, vertical: false)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var _noResults: some View {
        if _selectedScope == .updates && _searchText.isEmpty {
            NullSignEmptyState(
                systemImage: "checkmark.circle",
                title: .localized("Up to Date"),
                message: .localized("No newer version in your sources.")
            )
        } else {
            VStack(spacing: 8) {
                Text(_searchText.isEmpty ? (_selectedScope == .installed ? "No installed apps yet" : "Nothing here yet") : "No Results")
                    .font(.roundedUI(.headline))
                if !_searchText.isEmpty {
                    Text("No apps match “\(_searchText)”.")
                        .font(.roundedUI(.subheadline))
                        .foregroundStyle(NullSignStyle.muted)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Selection Action Bar
    private var selectionActionBar: some View {
        let selection = selectedApps()
        let canSign = selection.contains { !$0.isSigned }
        let canInstall = !selection.isEmpty && selection.allSatisfy { $0.isSigned }

        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text(_selectedAppUUIDs.isEmpty ? "Select apps" : "\(_selectedAppUUIDs.count) selected")
                    .font(.roundedUI(.headline))
                    .monospacedDigit()
                Spacer(minLength: 8)
                Button {
                    selectAllApps()
                } label: {
                    Text(areAllAppsSelected ? "Deselect All" : "Select All")
                }
                .buttonStyle(NullSignSecondaryButtonStyle(height: 36))
            }

            HStack(spacing: 8) {
                if canInstall {
                    _actionButton(.localized("Install"), systemImage: "square.and.arrow.down") {
                        _startBatch(.install)
                    }
                } else {
                    _actionButton(.localized("Sign"), systemImage: "signature", isDisabled: !canSign) {
                        _startBatch(.sign)
                    }
                    _actionButton(.localized("Sign & Install"), systemImage: "square.and.arrow.down.on.square", isDisabled: !canSign) {
                        _startBatch(.signAndInstall)
                    }
                }

                Button {
                    bulkDeleteSelectedApps()
                } label: {
                    Image(systemName: "trash")
                        .accessibilityLabel(.localized("Delete"))
                }
                .buttonStyle(NullSignPrimaryButtonStyle(height: 36, tint: NullSignStyle.danger))
                .disabled(_selectedAppUUIDs.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous))
        .background(NullSignStyle.groupedSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous).strokeBorder(NullSignStyle.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .reportsBottomBarHeight()
    }

    private func _actionButton(
        _ title: String,
        systemImage: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(NullSignPrimaryButtonStyle(height: 36))
        .disabled(isDisabled || _selectedAppUUIDs.isEmpty)
    }

    // MARK: Import
    @ViewBuilder
    private var importMenuActions: some View {
        Button(.localized("Import from Files"), systemImage: "folder") {
            _importFromFiles()
        }
        Button(.localized("Import from URL"), systemImage: "link") {
            Presentation.afterDismiss { _isDownloadingPresenting = true }
        }
    }

    private func _importFromFiles() {
        DocumentPicker.open([.ipa, .tipa], multiple: true, folder: .apps) { urls in
            for url in urls {
                DownloadManager.shared.startArchive(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
            }
        }
    }

    // MARK: URL Import Alert
    @ViewBuilder
    private var urlImportAlert: some View {
        TextField(.localized("URL"), text: $_alertDownloadString)
            .textInputAutocapitalization(.never)
        Button(.localized("Cancel"), role: .cancel) {
            _alertDownloadString = ""
        }
        Button(.localized("OK")) {
            if let url = URL(string: _alertDownloadString) {
                _ = DownloadManager.shared.startDownload(
                    from: url,
                    id: "FeatherManualDownload_\(UUID().uuidString)"
                )
            }
        }
    }
}

// MARK: - Extension: Batch
extension LibraryView {
    struct BatchRequest: Identifiable {
        let id = UUID()
        let apps: [AppInfoPresentable]
        let mode: BatchJobRunner.Mode
    }

    private func selectedApps() -> [AppInfoPresentable] {
        getAllApps().filter { app in
            guard let uuid = app.uuid else { return false }
            return _selectedAppUUIDs.contains(uuid)
        }
    }

    private func _setEditing(_ editing: Bool) {
        withAnimation(_reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.85)) {
            _editMode = editing ? .active : .inactive
            if !editing {
                _selectedAppUUIDs.removeAll()
            }
        }
    }

    private func _beginSelection(with app: AppInfoPresentable) {
        guard let uuid = app.uuid else { return }

        withAnimation {
            _editMode = .active
            _selectedAppUUIDs = [uuid]
        }
    }

    private func _startBatch(_ mode: BatchJobRunner.Mode) {
        let apps = selectedApps()
        guard !apps.isEmpty else { return }

        _batchRequest = BatchRequest(apps: apps, mode: mode)
        _selectedAppUUIDs.removeAll()
        _editMode = .inactive
    }
}

// MARK: - Extension: Reorder
extension LibraryView {
    private func _moveSignedApps(from source: IndexSet, to destination: Int) {
        var apps = filteredSignedApps
        apps.move(fromOffsets: source, toOffset: destination)

        for (index, app) in apps.enumerated() {
            app.sortIndex = Int32(index)
        }
        Storage.shared.saveContext()
    }

    private func _moveImportedApps(from source: IndexSet, to destination: Int) {
        var apps = filteredImportedApps
        apps.move(fromOffsets: source, toOffset: destination)

        for (index, app) in apps.enumerated() {
            app.sortIndex = Int32(index)
        }
        Storage.shared.saveContext()
    }
}

// MARK: - Extension: Bulk Delete
extension LibraryView {
    private func bulkDeleteSelectedApps() {
        Storage.shared.trashApps(selectedApps())
        _selectedAppUUIDs.removeAll()
        _editMode = .inactive
    }

    private func getAllApps() -> [AppInfoPresentable] {
        var allApps: [AppInfoPresentable] = []

        if shouldShowSignedSection {
            allApps.append(contentsOf: filteredSignedApps)
        }

        if shouldShowImportedSection {
            allApps.append(contentsOf: filteredImportedApps)
        }

        return allApps
    }

    private var areAllAppsSelected: Bool {
        let allApps = getAllApps()
        let allUUIDs = Set(allApps.compactMap { $0.uuid })
        return !allUUIDs.isEmpty && _selectedAppUUIDs == allUUIDs
    }

    private func selectAllApps() {
        if areAllAppsSelected {
            _selectedAppUUIDs.removeAll()
        } else {
            let allApps = getAllApps()
            _selectedAppUUIDs = Set(allApps.compactMap { $0.uuid })
        }
    }
}

// MARK: - Extension: View (Sort)
extension LibraryView {
    enum Scope: CaseIterable, FolderTab {
        case all
        case installed
        case signed
        case imported
        case updates

        var title: String {
            switch self {
            case .all: return .localized("All")
            case .installed: return .localized("Installed")
            case .signed: return .localized("Signed")
            case .imported: return .localized("Imported")
            case .updates: return .localized("Updates")
            }
        }

        var systemImage: String {
            switch self {
            case .all: "square.grid.2x2"
            case .installed: "app.badge.checkmark"
            case .signed: "signature"
            case .imported: "square.and.arrow.down"
            case .updates: "arrow.down.circle"
            }
        }
    }
}

// MARK: - Extension: Sort
extension LibraryView {
    private struct SortableApp<T: AppInfoPresentable>: SortableItem {
        let app: T
        let sortSize: Int64
        var sortName: String { app.name ?? "" }
        var sortDate: Date { app.date ?? .distantPast }
    }

    private var _sort: ItemSortOption? {
        ItemSortOption(rawValue: _sortRaw)
    }

    /// Dragging to rearrange only makes sense in the order people set.
    private var _canReorder: Bool {
        _searchText.isEmpty && _sort == nil
    }

    private func _sorted<T: AppInfoPresentable>(_ apps: [T]) -> [T] {
        guard let sort = _sort else { return apps }
        return apps
            .map { SortableApp(app: $0, sortSize: $0.uuid.flatMap { _sizes[$0] } ?? 0) }
            .sorted(by: sort.comparator())
            .map(\.app)
    }

    /// App sizes, measured off the main thread, only when sorting by size.
    private func _loadSizes() async {
        guard _sort == .sizeLargest else { return }

        let apps: [AppInfoPresentable] = Array(_signedApps) + Array(_importedApps)
        let missing = apps.compactMap { app -> (String, URL)? in
            guard let uuid = app.uuid, _sizes[uuid] == nil, let dir = Storage.shared.getUuidDirectory(for: app) else { return nil }
            return (uuid, dir)
        }
        guard !missing.isEmpty else { return }

        let sizes = await Task.detached(priority: .userInitiated) {
            missing.reduce(into: [String: Int64]()) { $0[$1.0] = FileManager.default.allocatedSize(at: $1.1) }
        }.value
        _sizes.merge(sizes) { $1 }
    }

    private var _sortMenu: some View {
        Menu {
            Picker(.localized("Sort By"), selection: $_sortRaw) {
                Label(.localized("Manual"), systemImage: "hand.draw").tag("")
                ForEach(ItemSortOption.allCases) { option in
                    Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(_sort == nil ? NullSignStyle.muted : NullSignStyle.accent)
                .frame(width: 46, height: 46)
                .background(NullSignStyle.groupedSurface, in: Circle())
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                }
                .accessibilityLabel(String.localized("Sort By"))
        }
    }
}
