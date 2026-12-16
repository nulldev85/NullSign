//
//  AppleTVInstaller.swift
//  NullSign
//

import Foundation
import IDevice
import IDeviceSwift

/// Installs apps on the paired Apple TV over NullSign's own connection.
///
/// An install request that doesn't say which app it is can sit in tvOS's
/// install queue at 0% until someone opens the app on the TV. So the
/// package request names the app's bundle ID, and if the TV still doesn't
/// start, the app is sent the way Xcode sends it: unpacked, as a developer
/// install, which replaces the queued request.
enum AppleTVInstaller {
	enum Method: CustomStringConvertible {
		/// The packaged .ipa, named by its bundle ID.
		case package(URL)
		/// The unpacked .app folder, as a developer install.
		case developer(URL)

		var description: String {
			switch self {
			case .package: "package"
			case .developer: "developer"
			}
		}
	}

	struct Failure: LocalizedError {
		let message: String
		var errorDescription: String? { message }
	}

	/// Maximum concurrent AFC channels opened on the single RSD tunnel.
	/// Kept modest (4) so small-file/folder RTTs overlap without pressuring
	/// tvOS's afcd or the underlying userspace TCP stack.
	private static let _maxUploadWorkers = 4

	/// Cap on concurrent large-file (> 512 KiB) streams. Two bulk lanes overlap
	/// idevice's 1 MiB AFC write/ACK round-trips across multi-framework bundles
	/// while keeping peak bytes in flight modest (~2 MiB) for jktcp and leaving
	/// the remaining channels free for small files.
	private static let _maxConcurrentLargeFiles = 2

	/// Files larger than this count against `_maxConcurrentLargeFiles`.
	private static let _largeFileThreshold = 512 * 1024

	/// Matches idevice's internal 1 MiB AFC write packet size (`MAX_TRANSFER`).
	private static let _uploadChunkSize = 1024 * 1024

	/// Uploads and installs. `onUpload` and `onProgress` get 0...1 values and
	/// `onInstalling` is called once the TV has the whole app.
	static func install(
		_ method: Method,
		bundleID: String,
		checkBeforeCopy: Bool = false,
		onBeforeCopy: (@Sendable (AppleTVLink.InstalledCopy?) -> Void)? = nil,
		onUpload: @escaping @Sendable (Double) -> Void,
		onInstalling: @escaping @Sendable () -> Void,
		onProgress: @escaping @Sendable (Double) -> Void
	) async throws {
		let heartbeat = HeartbeatManager.shared
		let host = heartbeat.ipAddress
		let port = heartbeat.port_rsd
		let pairingPath = heartbeat.activePairingPath

		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			Thread.detachNewThread {
				do {
					try _install(
						method,
						bundleID: bundleID,
						host: host,
						port: port,
						pairingPath: pairingPath,
						checkBeforeCopy: checkBeforeCopy,
						onBeforeCopy: onBeforeCopy,
						onUpload: onUpload,
						onInstalling: onInstalling,
						onProgress: onProgress
					)
					continuation.resume()
				} catch {
					continuation.resume(throwing: error)
				}
			}
		}
	}

	// MARK: - Steps

	private static func _install(
		_ method: Method,
		bundleID: String,
		host: String,
		port: UInt16,
		pairingPath: String,
		checkBeforeCopy: Bool,
		onBeforeCopy: (@Sendable (AppleTVLink.InstalledCopy?) -> Void)?,
		onUpload: @escaping @Sendable (Double) -> Void,
		onInstalling: @escaping @Sendable () -> Void,
		onProgress: @escaping @Sendable (Double) -> Void
	) throws {
		let totalStart = ProcessInfo.processInfo.systemUptime
		guard let link = AppleTVLink.connect(host: host, port: port, pairingPath: pairingPath) else {
			throw Failure(message: "Missing Pairing")
		}
		defer {
			rsd_handshake_free(link.handshake)
			adapter_free(link.adapter)
		}
		let connectMs = _elapsedMs(since: totalStart)

		// Reuse this same RSD tunnel for the pre-install lookup and optional
		// app close instead of opening two extra TLS/RSD handshakes.
		if checkBeforeCopy {
			let precheckStart = ProcessInfo.processInfo.systemUptime
			if let before = AppleTVLink.installedCopy(of: bundleID, adapter: link.adapter, handshake: link.handshake) {
				FileLogger.log("Apple TV has \(before?.description ?? "no copy of \(bundleID)") before installing", category: "install")
				onBeforeCopy?(before)
			}
			if AppleTVAppCloser.mayBeAvailable {
				AppleTVAppCloser.close(bundleID, adapter: link.adapter, handshake: link.handshake)
			}
			FileLogger.log("Apple TV connected in \(connectMs)ms, pre-check in \(_elapsedMs(since: precheckStart))ms", category: "install")
		} else {
			FileLogger.log("Apple TV connected in \(connectMs)ms", category: "install")
		}

		let staging = "/PublicStaging"
		let token = UUID().uuidString

		let remotePath: String
		let options = plist_new_dict()
		defer { plist_free(options) }

		let uploadStart = ProcessInfo.processInfo.systemUptime
		switch method {
		case .package(let url):
			remotePath = "\(staging)/\(token).ipa"
			try _uploadPackage(url, staging: staging, to: remotePath, link: link, onUpload: onUpload)
			plist_dict_set_item(options, "CFBundleIdentifier", plist_new_string(bundleID))
		case .developer(let appURL):
			let folder = "\(staging)/\(token)"
			remotePath = "\(folder)/\(appURL.lastPathComponent)"
			try _uploadFolder(appURL, staging: staging, folder: folder, to: remotePath, link: link, onUpload: onUpload)
			plist_dict_set_item(options, "PackageType", plist_new_string("Developer"))
			plist_dict_set_item(options, "CFBundleIdentifier", plist_new_string(bundleID))
		}
		let uploadMs = _elapsedMs(since: uploadStart)

		onInstalling()
		FileLogger.log("asking the Apple TV to install \(bundleID) as a \(method) install (upload \(uploadMs)ms)", category: "install")

		let installStart = ProcessInfo.processInfo.systemUptime
		var client: OpaquePointer?
		try _check(installation_proxy_connect_rsd(link.adapter, link.handshake, &client))
		guard let client else { throw Failure(message: "Cannot connect to the installer") }
		defer { installation_proxy_client_free(client) }

		let box = Unmanaged.passRetained(_ProgressBox(onProgress))
		defer { box.release() }
		switch method {
		case .package:
			try _check(installation_proxy_install_with_callback(client, remotePath, options, _progressCallback, box.toOpaque()))
		case .developer:
			try _check(installation_proxy_upgrade_with_callback(client, remotePath, options, _progressCallback, box.toOpaque()))
		}
		FileLogger.log(
			"Apple TV finished the \(method) install of \(bundleID) (install \(_elapsedMs(since: installStart))ms, total \(_elapsedMs(since: totalStart))ms)",
			category: "install"
		)
	}

	private static func _uploadPackage(
		_ url: URL,
		staging: String,
		to remotePath: String,
		link: (adapter: OpaquePointer, handshake: OpaquePointer),
		onUpload: @escaping @Sendable (Double) -> Void
	) throws {
		var afc: OpaquePointer?
		try _check(afc_client_connect_rsd(link.adapter, link.handshake, &afc))
		guard let afc else { throw Failure(message: "Cannot connect to AFC") }
		defer { afc_client_free(afc) }

		_ = AppleTVLink.ok(afc_make_directory(afc, staging), "make staging folder")
		let data = try Data(contentsOf: url, options: .mappedIfSafe)
		let total = max(data.count, 1)
		var written = 0
		var lastReported = -1.0
		try _upload(data, to: remotePath, afc: afc) { delta in
			written += delta
			let fraction = min(1.0, Double(written) / Double(total))
			if fraction >= 1.0 || fraction - lastReported >= 0.01 {
				lastReported = fraction
				onUpload(fraction)
			}
		}
		if lastReported < 1.0 { onUpload(1) }
	}

	private static func _upload(
		_ data: Data,
		to remotePath: String,
		afc: OpaquePointer,
		shouldStop: () -> Bool = { false },
		onBytes: (Int) -> Void
	) throws {
		var handle: OpaquePointer?
		try _check(afc_file_open(afc, remotePath, AfcWrOnly, &handle))
		guard let handle else { throw Failure(message: "Error writing to AFC") }

		var written = 0
		var failure: Error?
		if !data.isEmpty {
			data.withUnsafeBytes { raw in
				guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
				while written < data.count {
					if shouldStop() { return }
					let length = min(_uploadChunkSize, data.count - written)
					do {
						try _check(afc_file_write(handle, base.advanced(by: written), length))
					} catch {
						failure = error
						return
					}
					written += length
					onBytes(length)
				}
			}
		}
		let closed = afc_file_close(handle)
		if let failure { _ = AppleTVLink.ok(closed, "close upload"); throw failure }
		try _check(closed)
	}

	private struct _UploadFile: Sendable {
		let localURL: URL
		let remotePath: String
		let size: Int
	}

	private static func _uploadFolder(
		_ local: URL,
		staging: String,
		folder: String,
		to remote: String,
		link: (adapter: OpaquePointer, handshake: OpaquePointer),
		onUpload: @escaping @Sendable (Double) -> Void
	) throws {
		guard let walker = FileManager.default.enumerator(atPath: local.path) else {
			throw Failure(message: "Couldn't read \(local.lastPathComponent)")
		}

		var foldersByDepth: [Int: [String]] = [:]
		var totalFolderCount = 0
		var files: [_UploadFile] = []
		while let relative = walker.nextObject() as? String {
			let attributes = walker.fileAttributes ?? [:]
			let type = (attributes[.type] as? FileAttributeType) ?? (attributes[.type] as? String).map(FileAttributeType.init(rawValue:))
			let target = "\(remote)/\(relative)"
			if type == .typeSymbolicLink {
				FileLogger.log("skipping link \(relative) for the Apple TV", category: "install")
			} else if type == .typeDirectory {
				let depth = relative.reduce(0) { $0 + ($1 == "/" ? 1 : 0) }
				foldersByDepth[depth, default: []].append(target)
				totalFolderCount += 1
			} else {
				let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
				files.append(_UploadFile(localURL: local.appendingPathComponent(relative), remotePath: target, size: size))
			}
		}

		// Open AFC clients sequentially on this thread so the Rust FFI never
		// sees concurrent mutable borrows of `adapter` or `handshake`. Once
		// connected, each client owns an independent StreamHandle on the
		// shared jktcp adapter and is used exclusively by one worker thread.
		let desiredWorkers = min(_maxUploadWorkers, max(1, max(files.count, totalFolderCount)))
		var clients: [OpaquePointer] = []
		clients.reserveCapacity(desiredWorkers)
		defer {
			for client in clients {
				afc_client_free(client)
			}
		}

		var primary: OpaquePointer?
		try _check(afc_client_connect_rsd(link.adapter, link.handshake, &primary))
		guard let primary else { throw Failure(message: "Cannot connect to AFC") }
		clients.append(primary)

		if desiredWorkers > 1 {
			for _ in 1..<desiredWorkers {
				var extra: OpaquePointer?
				if let err = afc_client_connect_rsd(link.adapter, link.handshake, &extra) {
					idevice_error_free(err)
					break
				}
				if let extra {
					clients.append(extra)
				}
			}
		}

		let mkdirStart = ProcessInfo.processInfo.systemUptime
		_ = AppleTVLink.ok(afc_make_directory(primary, staging), "make staging folder")
		_ = AppleTVLink.ok(afc_make_directory(primary, folder), "make upload folder")
		_ = AppleTVLink.ok(afc_make_directory(primary, remote), "make app folder")

		// Create subdirectories level-by-level so every parent exists before
		// its children while sibling directories run in parallel.
		for depth in foldersByDepth.keys.sorted() {
			guard let level = foldersByDepth[depth], !level.isEmpty else { continue }
			if clients.count == 1 || level.count == 1 {
				for dir in level {
					_ = AppleTVLink.ok(afc_make_directory(primary, dir), "make \(dir)")
				}
			} else {
				_runParallel(clients: Array(clients.prefix(min(clients.count, level.count)))) { workerIndex, workerCount, afc in
					var i = workerIndex
					while i < level.count {
						_ = AppleTVLink.ok(afc_make_directory(afc, level[i]), "make \(level[i])")
						i += workerCount
					}
				}
			}
		}
		let mkdirMs = _elapsedMs(since: mkdirStart)

		let maxBulk = min(_maxConcurrentLargeFiles, clients.count)
		let totalBytes = max(files.reduce(0) { $0 + $1.size }, 1)
		let sizeMB = String(format: "%.1f", Double(totalBytes) / (1024 * 1024))
		FileLogger.log(
			"uploading \(files.count) files (\(sizeMB) MB, \(totalFolderCount) folders in \(mkdirMs)ms) to Apple TV across \(clients.count) AFC channel(s) (max \(maxBulk) bulk)",
			category: "install"
		)

		let largeFiles = files.filter { $0.size > _largeFileThreshold }.sorted { $0.size > $1.size }
		let smallFiles = files.filter { $0.size <= _largeFileThreshold }.sorted { $0.size > $1.size }
		let coordinator = _UploadCoordinator(
			large: largeFiles,
			small: smallFiles,
			maxLargeInFlight: maxBulk,
			totalBytes: totalBytes,
			onUpload: onUpload
		)

		_runParallel(clients: clients) { workerIndex, _, afc in
			let prefersLarge = workerIndex < maxBulk
			while let next = coordinator.nextFile(allowLarge: prefersLarge) {
				defer { if next.isLarge { coordinator.finishLarge() } }
				do {
					try autoreleasepool {
						let data = try Data(contentsOf: next.file.localURL, options: .mappedIfSafe)
						try _upload(
							data,
							to: next.file.remotePath,
							afc: afc,
							shouldStop: { coordinator.hasFailed },
							onBytes: { coordinator.recordBytes($0) }
						)
					}
				} catch {
					coordinator.recordFailure(error)
					return
				}
			}
		}

		if let failure = coordinator.failure {
			throw failure
		}
		onUpload(1)
	}

	/// Runs `work` concurrently with one dedicated AFC client per worker thread,
	/// running worker 0 inline on the current thread and joining every spawned
	/// worker before returning.
	private static func _runParallel(
		clients: [OpaquePointer],
		work: @escaping @Sendable (_ workerIndex: Int, _ workerCount: Int, _ afc: OpaquePointer) -> Void
	) {
		let count = clients.count
		guard count > 1 else {
			if let first = clients.first { work(0, 1, first) }
			return
		}

		let group = DispatchGroup()
		for index in 1..<count {
			let afc = clients[index]
			group.enter()
			Thread.detachNewThread {
				defer { group.leave() }
				work(index, count, afc)
			}
		}
		work(0, count, clients[0])
		group.wait()
	}

	private static func _elapsedMs(since start: TimeInterval) -> Int {
		max(0, Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded()))
	}

	// MARK: - Helpers

	private final class _UploadCoordinator: @unchecked Sendable {
		private let _lock = NSLock()
		private let _large: [_UploadFile]
		private let _small: [_UploadFile]
		private let _maxLargeInFlight: Int
		private let _totalBytes: Int
		private let _onUpload: @Sendable (Double) -> Void

		private var _largeIndex = 0
		private var _smallIndex = 0
		private var _largeInFlight = 0
		private var _uploadedBytes = 0
		private var _lastReported = -1.0
		private var _failure: Error?

		init(
			large: [_UploadFile],
			small: [_UploadFile],
			maxLargeInFlight: Int,
			totalBytes: Int,
			onUpload: @escaping @Sendable (Double) -> Void
		) {
			self._large = large
			self._small = small
			self._maxLargeInFlight = max(1, maxLargeInFlight)
			self._totalBytes = max(totalBytes, 1)
			self._onUpload = onUpload
		}

		func nextFile(allowLarge: Bool) -> (file: _UploadFile, isLarge: Bool)? {
			_lock.lock()
			defer { _lock.unlock() }
			guard _failure == nil else { return nil }
			if allowLarge, _largeInFlight < _maxLargeInFlight, _largeIndex < _large.count {
				let file = _large[_largeIndex]
				_largeIndex += 1
				_largeInFlight += 1
				return (file, true)
			}
			if _smallIndex < _small.count {
				let file = _small[_smallIndex]
				_smallIndex += 1
				return (file, false)
			}
			if _largeInFlight < _maxLargeInFlight, _largeIndex < _large.count {
				let file = _large[_largeIndex]
				_largeIndex += 1
				_largeInFlight += 1
				return (file, true)
			}
			return nil
		}

		func finishLarge() {
			_lock.lock()
			_largeInFlight = max(0, _largeInFlight - 1)
			_lock.unlock()
		}

		func recordBytes(_ delta: Int) {
			guard delta > 0 else { return }
			var report: Double?
			_lock.lock()
			_uploadedBytes += delta
			let fraction = min(1.0, Double(_uploadedBytes) / Double(_totalBytes))
			if fraction >= 1.0 || fraction - _lastReported >= 0.01 {
				_lastReported = fraction
				report = fraction
			}
			_lock.unlock()
			if let report {
				_onUpload(report)
			}
		}

		func recordFailure(_ error: Error) {
			_lock.lock()
			if _failure == nil { _failure = error }
			_lock.unlock()
		}

		var hasFailed: Bool {
			_lock.lock()
			defer { _lock.unlock() }
			return _failure != nil
		}

		var failure: Error? {
			_lock.lock()
			defer { _lock.unlock() }
			return _failure
		}
	}

	private final class _ProgressBox {
		let report: (Double) -> Void
		init(_ report: @escaping (Double) -> Void) { self.report = report }
	}

	private static let _progressCallback: @convention(c) (UInt64, UnsafeMutableRawPointer?) -> Void = { progress, context in
		guard let context else { return }
		Unmanaged<_ProgressBox>.fromOpaque(context).takeUnretainedValue().report(Double(progress) / 100)
	}

	private static func _check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
		guard let error else { return }
		let message = error.pointee.message.map { String(cString: $0) } ?? "code \(error.pointee.code)"
		idevice_error_free(error)
		throw Failure(message: message)
	}
}
