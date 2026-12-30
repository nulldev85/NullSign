//
//  AppInstaller.swift
//  NullSign
//

import Combine
import Foundation
import SwiftUI
import IDeviceSwift

@MainActor
final class AppInstaller: ObservableObject {
	enum Outcome {
		case installed
		case cancelled
		case exported(URL?)
	}

	let app: AppInfoPresentable
	let viewModel: InstallerStatusViewModel

	@Published var fallbackPage: URL?
	/// Set once an Apple TV install has sat on "Installing" for a while, so
	/// the card can say how to get it moving.
	@Published var appleTVIsStalled = false

	private let _isSharing: Bool
	/// tvOS apps install on the paired Apple TV over Wi-Fi, whatever method
	/// iPhone apps use.
	private let _isAppleTV: Bool
	private let _installationMethod = AppInstaller.effectiveInstallationMethod()
	private let _useShareSheet = UserDefaults.standard.bool(forKey: "Feather.useShareSheetForArchiving")

	private var _server: ServerInstaller?
	private var _archive: ArchiveHandler?
	private var _packageTask: Task<(package: URL, exported: URL?), Error>?
	private var _progressTask: Task<Void, Never>?
	private var _stallWatch: Task<Void, Never>?
	/// What the Apple TV had installed before this install, when it could be
	/// asked. The inner `nil` means it had no copy.
	private var _tvCopyBefore: AppleTVLink.InstalledCopy??
	private var _installEndedByCheck = false
	/// The fallback install sent when the TV leaves the first one queued.
	private var _developerInstall: Task<Void, Error>?
	private var _triedDeveloperInstall = false
	private var _statusObserver: AnyCancellable?
	private var _progressObserver: AnyCancellable?
	private var _runTask: Task<Void, Never>?
	/// iOS won't show the install prompt while NullSign is in the background,
	/// so it's asked again on return instead of counting as declined.
	private var _promptedInBackground = false
	private var _completion: ((Result<Outcome, Error>) -> Void)?
	private var _hasFinished = false
	private var _declineObserver: NSObjectProtocol?
	private var _declineCheck: DispatchWorkItem?
	private var _installedBefore: InstalledAppState?
	private var _packageSize = 0
	private var _payloadSentAt: Date?

	init(app: AppInfoPresentable, isSharing: Bool = false) {
		self.app = app
		self._isSharing = isSharing
		let isAppleTV = !isSharing && app.platform == .tvOS
		self._isAppleTV = isAppleTV
		self.viewModel = InstallerStatusViewModel(isIdevice: isAppleTV || _installationMethod == 1)
	}

	/// iPhone apps installed through the local server and iOS's install prompt.
	private var _usesServer: Bool { !_isAppleTV && _installationMethod == 0 }

	/// The installation type iPhone apps use. Installing over a pairing file
	/// can't work without this iPhone's pairing file, so until one is
	/// imported NullSign installs through the local server. An Apple TV
	/// pairing is separate and doesn't count.
	nonisolated static func effectiveInstallationMethod() -> Int {
		let method = UserDefaults.standard.integer(forKey: "Feather.installationMethod")
		if method == 1, !FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile()) {
			return 0
		}
		return method
	}

	/// tvOS only accepts an app whose embedded profile is current and lists
	/// the Apple TV. Say which of those is wrong instead of tvOS's "A valid
	/// provisioning profile for this executable was not found".
	private func _verifyProfileForAppleTV() throws {
		guard let directory = Storage.shared.getAppDirectory(for: app) else { return }
		let profileURL = directory.appendingPathComponent("embedded.mobileprovision")

		guard FileManager.default.fileExists(atPath: profileURL.path) else {
			throw Self.error(.localized("This copy was signed without its provisioning profile, so Apple TV won't accept it. Sign it again, then install."))
		}
		guard let profile = CertificateReader(profileURL).decoded else { return }

		if profile.ExpirationDate < Date() {
			throw Self.error(.localized("The provisioning profile in this app has expired. Sign it again with a current certificate."))
		}
		if !profile.Platform.contains(where: { $0.lowercased().contains("tvos") || $0.lowercased().contains("appletv") }) {
			throw Self.error(.localized("This app was signed with a profile that doesn't include tvOS. Sign it again with your Apple TV certificate."))
		}
	}

	/// tvOS's "A valid provisioning profile for this executable was not found"
	/// almost always means the profile doesn't list this Apple TV.
	private func _explainAppleTVFailure(_ error: Error) -> Error {
		let message = error.localizedDescription
		guard message.contains("0xe8008015") || message.localizedCaseInsensitiveContains("valid provisioning profile") else {
			return error
		}
		let udid = AppleTVManager.shared.pairedDevice?.udid ?? ""
		var listed: Bool?
		if !udid.isEmpty,
		   let directory = Storage.shared.getAppDirectory(for: app),
		   let profile = CertificateReader(directory.appendingPathComponent("embedded.mobileprovision")).decoded,
		   profile.ProvisionsAllDevices != true,
		   let devices = profile.ProvisionedDevices {
			listed = devices.contains { $0.caseInsensitiveCompare(udid) == .orderedSame }
		}

		let explanation: String
		if listed == false {
			explanation = .localized("Apple TV refused the app because your provisioning profile doesn't include this Apple TV. Ask your certificate provider to add its UDID, %@, then sign the app again with the new profile.", arguments: udid)
		} else if !udid.isEmpty {
			explanation = .localized("Apple TV refused the provisioning profile. Make sure your certificate provider added this Apple TV's UDID, %@, to your tvOS profile, then sign the app again.", arguments: udid)
		} else {
			explanation = .localized("Apple TV refused the provisioning profile. Make sure your certificate provider added this Apple TV's UDID to your tvOS profile, then sign the app again.")
		}
		return Self.error(explanation + "\n\n" + message)
	}

	/// Apple TV apps go over unpacked, as a developer install, the way Xcode
	/// sends them: tvOS starts those right away, while a packaged install can
	/// sit queued at 0% until the app is opened on the TV.
	///
	/// The Wi-Fi connection to an Apple TV doesn't always open on the first
	/// try. Until the app starts uploading, a failed attempt is retried on a
	/// fresh connection; a refusal after that (a profile problem, say) isn't.
	private func _installOnAppleTV() async throws {
		guard let id = app.identifier else {
			throw Self.error(.localized("This app has no bundle identifier."))
		}
		let appURL = Storage.shared.getAppDirectory(for: app)
		let attempts = 3
		for attempt in 1...attempts {
			try await _connectAppleTV()
			FileLogger.log("installing \(id) on Apple TV \(AppleTVManager.shared.pairedDevice?.name ?? "?"), attempt \(attempt)", category: "install")
			let needsPrecheck = _tvCopyBefore == nil
			do {
				if let appURL {
					_triedDeveloperInstall = true
					try await _sendToAppleTV(.developer(appURL), bundleID: id, checkBeforeCopy: needsPrecheck)
				} else {
					try await _sendPackageToAppleTV(bundleID: id, checkBeforeCopy: needsPrecheck)
				}
				_markAppleTVInstalled()
				return
			} catch {
				if let developerInstall = _developerInstall {
					// The developer install replaces a queued package request,
					// which then ends with an error; its outcome is what counts.
					FileLogger.log("first request ended (\(error.localizedDescription)), waiting on the developer install", category: "install")
					try await developerInstall.value
					_markAppleTVInstalled()
					return
				}
				let started: Bool
				switch viewModel.status {
				case .installing, .completed: started = true
				default: started = viewModel.uploadProgress > 0
				}
				if started, appURL != nil, !Self._isProfileRefusal(error), !Task.isCancelled {
					// Should a TV turn down developer installs, the packaged app
					// still has a way in.
					FileLogger.error("developer install failed (\(error.localizedDescription)), sending the package instead", category: "install")
					viewModel.resetProgress()
					try await _sendPackageToAppleTV(bundleID: id, checkBeforeCopy: false)
					_markAppleTVInstalled()
					return
				}
				guard attempt < attempts, !started, !Task.isCancelled else { throw error }
				FileLogger.error("Apple TV attempt \(attempt) failed before uploading: \(error.localizedDescription)", category: "install")
				viewModel.resetProgress()
				try await Task.sleep(nanoseconds: 1_500_000_000)
			}
		}
	}

	private func _sendPackageToAppleTV(bundleID: String, checkBeforeCopy: Bool = false) async throws {
		let (packageUrl, _) = try await _package()
		try await _sendToAppleTV(.package(packageUrl), bundleID: bundleID, checkBeforeCopy: checkBeforeCopy)
	}

	private func _sendToAppleTV(_ method: AppleTVInstaller.Method, bundleID: String, checkBeforeCopy: Bool = false) async throws {
		if case .developer = method { viewModel.updatePackageProgress(1) }
		viewModel.updateStatus(.sendingPayload)
		try await AppleTVInstaller.install(
			method,
			bundleID: bundleID,
			checkBeforeCopy: checkBeforeCopy,
			onBeforeCopy: { [weak self] before in
				_ = Task { @MainActor in self?._tvCopyBefore = .some(before) }
			},
			onUpload: { [weak self] value in Task { @MainActor in self?.viewModel.updateUploadProgress(value) } },
			onInstalling: { [weak self] in Task { @MainActor in self?.viewModel.updateStatus(.installing) } },
			onProgress: { [weak self] value in Task { @MainActor in self?.viewModel.updateInstallProgress(value) } }
		)
	}

	/// A provisioning profile the TV won't accept fails either way.
	private static func _isProfileRefusal(_ error: Error) -> Bool {
		let message = "\(error.localizedDescription) \(error)"
		return message.contains("0xe8008015") || message.contains("ApplicationVerificationFailed")
	}

	private func _markAppleTVInstalled() {
		guard !_hasFinished else { return }
		viewModel.updateStatus(.completed(.success(())))
	}

	/// If the Apple TV sits on "Installing", NullSign keeps checking what the
	/// TV actually has. When the new copy is already there, the install is
	/// done even if the TV never said so, and NullSign finishes. Where the TV
	/// lets NullSign close apps it does that too, and the card explains how
	/// to close the app by hand, which gets a stuck install moving.
	private func _watchAppleTVStall() {
		guard _stallWatch == nil, let id = app.identifier else { return }
		_stallWatch = Task { [weak self] in
			for (check, delay) in ([8, 7, 10, 10, 15, 15, 20, 20, 30] as [UInt64]).enumerated() {
				try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
				guard let self, !Task.isCancelled, !self._hasFinished,
					  case .installing = self.viewModel.status else { return }
				self.appleTVIsStalled = true
				FileLogger.log("Apple TV install still waiting at \(Int(self.viewModel.installProgress * 100))%", category: "install")

				if let now = await AppleTVLink.installedCopy(of: id) {
					FileLogger.log("Apple TV now has \(now?.description ?? "no copy of \(id)")", category: "install")
					if let now, case .some(let before) = self._tvCopyBefore, now != before,
					   !self._hasFinished, case .installing = self.viewModel.status {
						FileLogger.log("the new copy is on the Apple TV, finishing", category: "install")
						self._installEndedByCheck = true
						self.viewModel.updateStatus(.completed(.success(())))
						return
					}
				}

				if check >= 1, self.viewModel.installProgress == 0, self._developerInstall == nil, !self._triedDeveloperInstall,
				   let appURL = Storage.shared.getAppDirectory(for: self.app) {
					// The TV has the app queued but hasn't started on it. Sent
					// the way Xcode sends apps, it installs right away and
					// replaces the queued request.
					FileLogger.log("Apple TV hasn't started installing, sending it as a developer install", category: "install")
					self._developerInstall = Task { [weak self] in
						do {
							try await AppleTVInstaller.install(
								.developer(appURL),
								bundleID: id,
								onUpload: { _ in },
								onInstalling: {},
								onProgress: { [weak self] value in Task { @MainActor in self?.viewModel.updateInstallProgress(value) } }
							)
							self?._markAppleTVInstalled()
						} catch {
							FileLogger.error("developer install failed: \(error.localizedDescription)", category: "install")
							throw error
						}
					}
				}

				if AppleTVAppCloser.mayBeAvailable, !Task.isCancelled {
					await AppleTVAppCloser.close(id, cycleIfIdle: true)
				}
			}
		}
	}

	/// Ends the search and points the device connection back at this iPhone.
	private func _releaseAppleTV() {
		_stallWatch?.cancel()
		_stallWatch = nil
		guard _isAppleTV else { return }
		// The install's own connection may still be waiting on the TV, so it's
		// left alone rather than closed underneath it.
		guard !_installEndedByCheck else { return }
		// Discovery keeps running while an Apple TV is paired, so its address
		// and port stay current for the next install.
		if HeartbeatManager.shared.isAppleTVTarget {
			HeartbeatManager.shared.usePhoneTarget()
		}
	}

	/// A restart gives an Apple TV a new port, and its address can change, so
	/// NullSign looks for the paired Apple TV again before connecting.
	private func _connectAppleTV() async throws {
		let manager = AppleTVManager.shared
		if let paired = manager.pairedDevice {
			let deadline = Date().addingTimeInterval(6)
			while Date() < deadline, !manager.discovered.contains(where: {
				$0.connectionPort != nil && ($0.name == paired.name || $0.host == paired.host)
			}) {
				try await Task.sleep(nanoseconds: 250_000_000)
			}
		}
		try manager.prepareForInstall()
	}

	deinit {
		_archive?.cleanup()
		_progressTask?.cancel()
		_stallWatch?.cancel()
		_declineCheck?.cancel()
		if let _declineObserver { NotificationCenter.default.removeObserver(_declineObserver) }
	}

	func start(remaining: Int = 1, completion: @escaping (Result<Outcome, Error>) -> Void) {
		guard _completion == nil, !_hasFinished else { return }
		_completion = completion

		// NullSign can install its own update: the package is served before iOS
		// closes NullSign to replace it, and if anything fails iOS keeps the
		// installed version.

		_statusObserver = viewModel.$status
			.receive(on: DispatchQueue.main)
			.sink { [weak self] in self?._handle($0) }

		if !_isSharing {
			JobActivity.shared.begin(.installing, app.name ?? .localized("Unknown"), remaining: remaining)
			_progressObserver = viewModel.objectWillChange
				.throttle(for: 1, scheduler: RunLoop.main, latest: true)
				.sink { [viewModel] in JobActivity.shared.updateInstall(viewModel.overallProgress) }
		}

		_runTask = Task { await _run() }
	}

	/// iOS is showing (or about to show) the install prompt.
	var isAwaitingPrompt: Bool {
		switch viewModel.status {
		case .ready, .sendingManifest: true
		default: false
		}
	}

	func stop() {
		_hasFinished = true
		_releaseAppleTV()
		_completion = nil
		_disarmDeclineWatch()
		_statusObserver = nil
		_progressObserver = nil
		_progressTask?.cancel()
		_progressTask = nil
		_runTask?.cancel()
		_runTask = nil
		_release()
	}

	private func _release() {
		_packageTask?.cancel()
		_packageTask = nil
		_server = nil
		_archive?.cleanup()
		_archive = nil
	}

	// MARK: Pipeline

	private func _run() async {
		let keepAlive = BackgroundTaskManager(
			taskName: "Install",
			expirationTitle: .localized("Installation continuing"),
			expirationBody: .localized("The installation will continue when you reopen the app")
		)
		keepAlive.start()
		defer { keepAlive.stop() }

		do {
			if _isAppleTV {
				// Fail before packaging when no Apple TV is paired.
				if AppleTVManager.shared.pairedDevice == nil {
					try AppleTVManager.shared.prepareForInstall()
				}
				try _verifyProfileForAppleTV()
				// Find the Apple TV on the network while the app is packaged.
				AppleTVManager.shared.startScanning()
			}

			if _isAppleTV {
				try await _installOnAppleTV()
				return
			}

			let (packageUrl, exported) = try await _package()

			guard !_isSharing else {
				_finish(.success(.exported(_useShareSheet ? exported : nil)))
				return
			}

			if _installationMethod == 1 {
				// An Apple TV install leaves the connection pointed at the TV.
				if HeartbeatManager.shared.isAppleTVTarget {
					HeartbeatManager.shared.usePhoneTarget()
					HeartbeatManager.shared.start(true)
				}
				try await InstallationProxy(viewModel: viewModel)
					.install(at: packageUrl, suspend: app.identifier == Bundle.main.bundleIdentifier!)
			} else {
				await _serveForOTA(packageUrl)
			}
		} catch {
			_progressTask?.cancel()
			_finish(.failure(error))
		}
	}

	private func _package() async throws -> (package: URL, exported: URL?) {
		let handler = ArchiveHandler(app: app, viewModel: viewModel)
		_archive = handler
		let isSharing = _isSharing
		let useShareSheet = _useShareSheet

		let task = Task.detached(priority: .userInitiated) {
			try await handler.move()
			try Task.checkCancellation()
			let package = try await handler.archive(forExport: isSharing)
			try Task.checkCancellation()

			guard isSharing else { return (package: package, exported: URL?.none) }
			return (package: package, exported: try await handler.moveToArchive(package, shouldOpen: !useShareSheet))
		}
		_packageTask = task
		return try await task.value
	}

	/// Serves the app from NullSign's own server on this device, with the
	/// certificate made here. Until that certificate is trusted, it opens the
	/// one-time setup instead of failing quietly.
	private func _serveForOTA(_ packageUrl: URL) async {
		let routes = InstallRoute.candidates()
		FileLogger.log("install routes to try: \(routes.isEmpty ? "none, the on-device certificate isn't trusted yet" : routes.map(\.description).joined(separator: ", "))", category: "install")
		guard !routes.isEmpty else {
			LocalCertificateSetup.shared.present()
			viewModel.status = .broken(Self.error(.localized("Finish NullSign's one-time setup first: install its profile, then trust it. It takes about 30 seconds and then installs just work.")))
			return
		}

		var lastFailure: Error?
		for route in routes {
			let server: ServerInstaller
			do {
				server = try ServerInstaller(app: app, viewModel: viewModel, route: route)
			} catch {
				lastFailure = error
				continue
			}
			server.packageUrl = packageUrl
			_packageSize = (try? packageUrl.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0

			var failure = server.startupError
			if failure == nil {
				failure = await server.selfCheck()
			}

			if let failure {
				FileLogger.error("\(route) can't install right now: \(failure.localizedDescription)", category: "install")
				lastFailure = failure
				continue
			}

			_server = server
			if let id = app.identifier {
				_installedBefore = InstalledAppState.current(for: id)
			}
			FileLogger.log("sending \(app.identifier ?? "?") \(app.version ?? "?") via \(route), installed: \(_installedBefore?.description ?? "none")", category: "install")
			viewModel.status = .ready
			return
		}

		viewModel.status = .broken(lastFailure ?? Self.error(.localized("Could not build the installation link, check your connection and try again.")))
	}

	// MARK: Status

	private func _handle(_ status: InstallerStatusViewModel.InstallerStatus) {
		switch status {
		case .ready where _usesServer:
			_armDeclineWatch()
			_openInstall(_server?.iTunesLink)
		case .sendingManifest where _progressTask == nil:
			_armDeclineWatch()
		case .sendingPayload:
			fallbackPage = nil
			_disarmDeclineWatch()
			if _usesServer { _startProgressPolling() }
			if _usesServer, _isSelfUpdate {
				// You've tapped Install, so get out of iOS's way now. The
				// server keeps sending the update from the background.
				_stepAsideForSelfUpdate(reason: "iOS started downloading the update")
			}
		case .installing where _usesServer:
			_payloadSentAt = _payloadSentAt ?? Date()
			_startProgressPolling()
			if _isSelfUpdate {
				_stepAsideForSelfUpdate(reason: "the update was sent")
				// Normally the progress watch lets go once iOS has the whole
				// update; this covers an iOS that never reports it.
				DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
					self?._letGoForSelfUpdate(reason: "30 seconds after sending the update")
				}
			}
		case .installing where _isAppleTV:
			_watchAppleTVStall()
		case .completed(let result):
			_progressTask?.cancel()
			_progressTask = nil
			_finish(result.map { .installed })
		case .broken(let error):
			_progressTask?.cancel()
			_progressTask = nil
			_finish(.failure(error))
		default:
			break
		}
	}

	private func _openInstall(_ link: String?) {
		guard let link, let url = URL(string: link) else {
			_finish(.failure(Self.error(.localized("Could not build the installation link, check your connection and try again."))))
			return
		}

		FileLogger.log("opening \(link)", category: "install")

		_promptedInBackground = UIApplication.shared.applicationState == .background
		UIApplication.shared.open(url) { [weak self] opened in
			FileLogger.log("itms-services accepted by iOS: \(opened)", category: "install")

			guard !opened else { return }
			guard self?._promptedInBackground == false else {
				return FileLogger.error("iOS refused the scheme in the background, asking again on return", category: "install")
			}
			FileLogger.error("iOS refused the scheme, falling back to the redirect page", category: "install")
			self?.fallbackPage = self?._server?.pageEndpoint
		}
	}

	// Declining iOS's install prompt never reports back.
	private func _armDeclineWatch() {
		guard _declineObserver == nil else { return }

		_declineObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?._scheduleDeclineCheck(after: 3)
		}

		_scheduleDeclineCheck(after: 60)
	}

	private func _scheduleDeclineCheck(after delay: TimeInterval) {
		_declineCheck?.cancel()

		let work = DispatchWorkItem { [weak self] in
			// Coming back checks again; until then the prompt can still be answered.
			guard let self, self.fallbackPage == nil, UIApplication.shared.applicationState == .active else { return }
			switch self.viewModel.status {
			case .ready, .sendingManifest: Task { await self._cancelIfIdle() }
			default: break
			}
		}

		_declineCheck = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	// Slow manifest fetch can mimic a decline.
	private func _cancelIfIdle() async {
		if let id = app.identifier, (await UIApplication.installProgress(for: id) ?? 0) > 0 {
			// iOS took the update but may not fetch it while NullSign is on
			// screen, so step aside instead of waiting for it.
			if _usesServer, _isSelfUpdate {
				_stepAsideForSelfUpdate(reason: "iOS accepted the update")
			}
			return
		}
		switch viewModel.status {
		case .ready where _promptedInBackground, .sendingManifest where _promptedInBackground:
			// Easy to miss while NullSign was closed, so ask once more.
			_promptedInBackground = false
			_scheduleDeclineCheck(after: 60)
			_openInstall(_server?.iTunesLink)
		case .ready, .sendingManifest: _finish(.success(.cancelled))
		default: break
		}
	}

	private func _disarmDeclineWatch() {
		_declineCheck?.cancel()
		_declineCheck = nil

		if let _declineObserver {
			NotificationCenter.default.removeObserver(_declineObserver)
		}
		_declineObserver = nil
	}

	private func _finish(_ result: Result<Outcome, Error>) {
		guard !_hasFinished else { return }
		_hasFinished = true
		_releaseAppleTV()
		_disarmDeclineWatch()
		_statusObserver = nil
		_progressObserver = nil
		fallbackPage = nil

		var result = result
		if _isAppleTV, case .failure(let error) = result {
			let explained = _explainAppleTVFailure(error)
			result = .failure(explained)
			if viewModel.isFailed { viewModel.status = .broken(explained) }
		}
		if case .failure(let error) = result, !viewModel.isFailed {
			viewModel.status = .broken(error)
		}
		if case .failure(let error) = result {
			FileLogger.error("\(app.identifier ?? "?") failed: \(error.localizedDescription)", category: "install")
		}
		if case .success(.installed) = result {
			InstallHistory.shared.record(app, .installed)
		}

		let completion = _completion
		_completion = nil
		_release()
		completion?(result)
	}

	static let detectsRejectionKey = "NullSign.detectFailedInstalls"

	private static var detectsRejection: Bool {
		UserDefaults.standard.object(forKey: detectsRejectionKey) as? Bool ?? true
	}

	private static func error(_ message: String) -> Error {
		NSError(domain: "Install", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
	}

	/// iOS won't replace an app that's on screen, and may not even fetch its
	/// update while it is. So once you've tapped Install, NullSign goes to
	/// the Home Screen but keeps itself (and its install server) running in
	/// the background until iOS has the whole update. Then it lets go of
	/// every keep-alive, and iOS closes it and puts the new version in place.
	private var _isSelfUpdate: Bool { app.identifier == Bundle.main.bundleIdentifier }
	private var _hasSteppedAside = false
	private var _hasLetGo = false

	private func _stepAsideForSelfUpdate(reason: String) {
		guard _isSelfUpdate, !_hasSteppedAside, !viewModel.isFailed else { return }
		_hasSteppedAside = true
		FileLogger.log("stepping aside for NullSign's own update: \(reason)", category: "install")
		DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
			UIApplication.shared.perform(#selector(NSXPCConnection.suspend))
		}
		// Should iOS never report progress or finish, don't stay awake forever.
		DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
			self?._letGoForSelfUpdate(reason: "90 seconds after stepping aside")
		}
	}

	private func _letGoForSelfUpdate(reason: String) {
		guard _isSelfUpdate, !_hasLetGo else { return }
		_stepAsideForSelfUpdate(reason: reason)
		_hasLetGo = true
		FileLogger.log("letting iOS close NullSign for its update: \(reason)", category: "install")
		_server?.endKeepAlive()
		BackgroundTaskManager.stopAll()
	}

	// MARK: Progress

	private func _startProgressPolling() {
		guard _progressTask == nil, let bundleID = app.identifier else { return }
		let before = _installedBefore
		// installd can sit on one value for minutes while it unpacks and verifies a big app.
		let stallLimit = 60 + 60 * Double(_packageSize) / 1_000_000_000

		_progressTask = Task.detached(priority: .utility) { [weak self, viewModel] in
			var startedAt: Date?
			var peak = 0.0
			var logged = -1.0
			var last = 0.0
			var lastChange = Date()
			var zeroSince: Date?
			var nextStateCheck = Date()

			while !Task.isCancelled {
				let raw = await UIApplication.installProgress(for: bundleID) ?? 0.0
				let now = Date()
				let payloadSentAt = await self?._payloadSentAt

				// Until the payload is sent, only a finished install ends the watch.
				if startedAt == nil, raw > 0, payloadSentAt != nil || raw > 0.6 {
					startedAt = now
					lastChange = now
				}
				let hasStarted = startedAt != nil
				peak = max(peak, raw)
				if raw != last {
					last = raw
					lastChange = now
				}
				zeroSince = raw == 0 ? zeroSince ?? now : nil

				if abs(raw - logged) >= 0.1 || (raw == 0) != (logged == 0) {
					FileLogger.log("progress \(bundleID): \(raw)", category: "install")
					logged = raw
				}

				// iOS has the whole update once its progress passes the download
				// stage; only then can NullSign get out of the way without
				// cutting the transfer short.
				if raw >= 0.6 {
					await self?._letGoForSelfUpdate(reason: "iOS has the whole update")
				}

				// The drop back to zero at the end is installd finishing, not progress going backwards.
				if raw > 0 {
					let value = min(1.0, max(0.0, (raw - 0.6) / 0.3))
					await MainActor.run {
						if viewModel.installProgress != value {
							viewModel.installProgress = value
						}
					}
				}

				var endReason: String?
				if hasStarted, let zeroSince, now.timeIntervalSince(zeroSince) > 2 {
					endReason = "progress ended"
				} else if !hasStarted, let payloadSentAt, now.timeIntervalSince(payloadSentAt) > 120 {
					endReason = "never started"
				} else if hasStarted, now.timeIntervalSince(lastChange) > stallLimit {
					endReason = "progress stuck at \(raw) for \(Int(stallLimit))s"
				} else if now >= nextStateCheck {
					// Tiny apps can finish between samples, and iOS doesn't always reset progress afterwards.
					nextStateCheck = now.addingTimeInterval(1)
					if let current = InstalledAppState.current(for: bundleID), current != before {
						endReason = "installed app changed"
					}
				}

				if let endReason {
					FileLogger.log("install watch ended: \(endReason)", category: "install")
					await self?._verifyInstall(started: hasStarted, peak: peak, before: before)
					break
				}

				// Small apps finish within seconds and need dense samples; long installs don't.
				let isLongInstall = startedAt.map { now.timeIntervalSince($0) > 5 } ?? false
				try? await Task.sleep(nanoseconds: isLongInstall ? 250_000_000 : 50_000_000)
			}
		}
	}

	// installd only reaches 0.88 once it accepts the app.
	private func _verifyInstall(started: Bool, peak: Double, before: InstalledAppState?) {
		let after = app.identifier.flatMap(InstalledAppState.current(for:))
		let replaced = after != nil && after != before
		FileLogger.log("install ended, started=\(started), peak=\(peak), installed: \(after?.description ?? "none"), replaced=\(replaced)", category: "install")

		if peak < 0.85, !replaced, Self.detectsRejection {
			FileLogger.error("iOS rejected \(app.identifier ?? "?") \(app.version ?? "?")", category: "install")
			let message: String = started || after != nil
				? .localized("iOS couldn't install the app. If a copy is already installed, delete it and try again.")
				: .localized("iOS never started installing the app. Try again.")
			viewModel.status = .broken(Self.error(message))
			return
		}

		viewModel.installProgress = 1.0
		viewModel.status = .completed(.success(()))
	}
}
