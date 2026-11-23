//
//  InstallRoute.swift
//  NullSign
//

import Foundation

/// How an iPhone install reaches iOS. iOS only takes installs over HTTPS
/// from a certificate it trusts, so NullSign serves apps from its own server
/// on this device with a certificate it made here, which you trust once.
/// Nothing outside the device is involved.
enum InstallRoute: String, CustomStringConvertible {
	/// Fully local, with the certificate NullSign makes on this device.
	case onDevice

	var description: String {
		switch self {
		case .onDevice: "on-device certificate"
		}
	}

	/// The routes that can work right now. Empty until the one-time
	/// certificate setup is done.
	static func candidates() -> [InstallRoute] {
		[.onDevice].filter(\.isAvailable)
	}

	private var isAvailable: Bool {
		switch self {
		case .onDevice:
			try? LocalCertificate.prepare()
			return LocalCertificate.isTrusted
		}
	}
}
