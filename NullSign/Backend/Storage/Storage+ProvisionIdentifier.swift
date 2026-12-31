//
//  Storage+ProvisionIdentifier.swift
//  NullSign
//

import Foundation

extension Storage {
	/// A certificate's profile never changes, so it's only read once
	private static let _applicationIdentifiers = NSCache<NSString, NSString>()

	/// The bundle identifier `certificate`'s profile wants for an app, nil when any will do
	func provisionIdentifier(for certificate: CertificatePair?, app identifier: String?) -> String? {
		guard let certificate, let applicationIdentifier = _applicationIdentifier(of: certificate) else { return nil }
		return Self.matching(applicationIdentifier.drop { $0 != "." }.dropFirst(), identifier: identifier)
	}

	private func _applicationIdentifier(of certificate: CertificatePair) -> String? {
		let key = certificate.uuid.map { $0 as NSString }
		if let key, let cached = Self._applicationIdentifiers.object(forKey: key) { return cached as String }
		guard let identifier = getProvisionFileDecoded(for: certificate)?.Entitlements?["application-identifier"]?.value as? String else { return nil }
		if let key { Self._applicationIdentifiers.setObject(identifier as NSString, forKey: key) }
		return identifier
	}

	/// `com.example.*` keeps the app's own identifier behind the prefix
	static func matching(_ pattern: Substring, identifier: String?) -> String? {
		guard pattern.hasSuffix("*") else { return pattern.isEmpty ? nil : String(pattern) }

		let prefix = pattern.dropLast()
		guard !prefix.isEmpty, let identifier, !identifier.hasPrefix(prefix) else { return nil }
		return prefix + identifier
	}
}
