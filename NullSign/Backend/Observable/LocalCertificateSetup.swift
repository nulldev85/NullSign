//
//  LocalCertificateSetup.swift
//  NullSign
//

import Foundation
import UIKit

/// The one-time setup that lets iOS trust NullSign's own install server:
/// install its profile, then turn on full trust for it.
@MainActor
final class LocalCertificateSetup: ObservableObject {
	static let shared = LocalCertificateSetup()

	@Published var isPresented = false
	@Published private(set) var isTrusted = false

	private init() {
		refresh()
	}

	/// Only installs through NullSign's server need it; pairing-file installs
	/// and Apple TV installs don't.
	var isNeeded: Bool {
		UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 0 && !isTrusted
	}

	func refresh() {
		try? LocalCertificate.prepare()
		isTrusted = LocalCertificate.isTrusted
	}

	func present() {
		refresh()
		guard !isTrusted else { return }
		isPresented = true
	}

	func presentIfNeeded() {
		refresh()
		if isNeeded { isPresented = true }
	}

	func installProfile() throws {
		try LocalCertificateProfileServer.open()
	}

	/// NullSign used to download a certificate from a server it doesn't run.
	/// It's not used any more, so its files go.
	nonisolated static func removeDownloadedCertificate() {
		let fm = FileManager.default
		for name in ["server.crt", "server.pem", "commonName.txt"] {
			let url = URL.documentsDirectory.appendingPathComponent(name)
			if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
		}
		// Semi Local is gone: everyone installs through the on-device server.
		UserDefaults.standard.set(0, forKey: "Feather.serverMethod")
	}
}
