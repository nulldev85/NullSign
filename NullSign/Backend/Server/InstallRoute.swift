//
//  InstallRoute.swift
//  NullSign
//

import Foundation

/// How an iPhone install reaches iOS. iOS only takes installs over HTTPS, so
/// NullSign needs either a certificate for its own server on the device or a
/// public site that hands iOS the install manifest.
///
/// Before each install NullSign tries these in order (your choice first) and
/// uses the first that actually answers, so a missing certificate or a site
/// that's down never stops installs on its own.
enum InstallRoute: String, CustomStringConvertible {
	/// Fully Local, with the downloaded certificate.
	case hosted
	/// Fully Local, with the certificate NullSign makes on this device.
	case onDevice
	/// Semi Local: a public site serves the manifest, the app comes from here.
	case semiLocal

	var description: String {
		switch self {
		case .hosted: "Fully Local (downloaded certificate)"
		case .onDevice: "Fully Local (on-device certificate)"
		case .semiLocal: "Semi Local"
		}
	}

	/// Every route that could work right now, the one picked in Settings first.
	static func candidates() -> [InstallRoute] {
		let preferred: [InstallRoute]
		if UserDefaults.standard.integer(forKey: "Feather.serverMethod") == 1 {
			preferred = [.semiLocal, .onDevice, .hosted]
		} else if LocalCertificate.isEnabled {
			preferred = [.onDevice, .hosted, .semiLocal]
		} else {
			preferred = [.hosted, .onDevice, .semiLocal]
		}
		return preferred.filter(\.isAvailable)
	}

	private var isAvailable: Bool {
		switch self {
		case .hosted:
			// Only a certificate that hasn't expired yet.
			guard let pair = ServerInstaller.certificatePair() else { return false }
			return ServerInstaller.certificateExpiry(pair.crt) > Date()
		case .onDevice:
			// Only once you've set it up: trusting the profile is up to you.
			guard LocalCertificate.hasAuthority else { return false }
			try? LocalCertificate.prepare()
			return LocalCertificate.isTrusted
		case .semiLocal:
			return true
		}
	}
}
