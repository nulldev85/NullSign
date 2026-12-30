//
//  Storage+Certificate.swift
//  NullSign
//
//  Created by samara on 16.04.2025.
//

import CoreData
import UIKit.UIImpactFeedbackGenerator
import Zsign

// MARK: - Class extension: certificate
extension Storage {
	func addCertificate(
		uuid: String,
		password: String? = nil,
		nickname: String? = nil,
		ppq: Bool = false,
		expiration: Date,
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		context.performAndWait {
			let generator = UIImpactFeedbackGenerator(style: .light)
		
			let new = CertificatePair(context: context)
			new.uuid = uuid
			new.date = Date()
			new.password = password
			new.ppQCheck = ppq
			new.expiration = expiration
			new.nickname = nickname
			new.isDefault = isDefault
			new.sortIndex = _nextCertificateSortIndex()
			Storage.shared.revokagedCertificate(for: new)
			saveContext()
			CertificateReminders.reschedule()
			generator.impactOccurred()
			completion(nil)
		}
	}
	
	func deleteCertificate(for cert: CertificatePair) {
		if let url = getUuidDirectory(for: cert) {
			try? FileManager.default.removeItem(at: url)
		}
		let keys = [Self.selectedCertificateKey, Self.selfUpdateCertificateKey]
			+ AppPlatform.allCases.map(Self._certificateKey(for:))
		for key in keys where UserDefaults.standard.string(forKey: key) == cert.uuid {
			UserDefaults.standard.removeObject(forKey: key)
		}
		context.delete(cert)
		saveContext()
		CertificateReminders.reschedule()
	}

	// MARK: Selection
	/// The chosen certificates are remembered by uuid, so reordering or
	/// deleting others never changes which one is used.
	static let selectedCertificateKey = "feather.selectedCertificate"
	static let selfUpdateCertificateKey = "Feather.selfUpdateCertificate"

	/// The certificate selected in Certificates, else the first in the list.
	var selectedCertificate: CertificatePair? {
		getAllCertificates().selected(UserDefaults.standard.string(forKey: Self.selectedCertificateKey))
	}

	func certificate(for uuid: String?) -> CertificatePair? {
		guard let uuid, !uuid.isEmpty else { return nil }
		return getAllCertificates().first { $0.uuid == uuid }
	}

	/// Earlier builds remembered a position in the newest-first list. Turns
	/// those into uuids, once; the list keeps that order until it's rearranged.
	func migrateCertificateSelection() {
		let defaults = UserDefaults.standard
		let certificates = getAllCertificates()

		for (old, new) in [("feather.selectedCert", Self.selectedCertificateKey), ("Feather.selfUpdateCertIndex", Self.selfUpdateCertificateKey)] {
			guard let index = defaults.object(forKey: old) as? Int else { continue }
			if certificates.indices.contains(index), defaults.string(forKey: new) == nil {
				defaults.set(certificates[index].uuid, forKey: new)
			}
			defaults.removeObject(forKey: old)
		}
	}
	
	func revokagedCertificate(for cert: CertificatePair) {
		guard !cert.revoked else { return }
		
		Zsign.checkRevokage(
			provisionPath: Storage.shared.getFile(.provision, from: cert)?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? ""
		) { (status, _, _) in
			if status == 1 {
				DispatchQueue.main.async {
					cert.revoked = true
					self.saveContext()
				}
			}
		}
	}
	
	enum FileRequest: String {
		case certificate = "p12"
		case provision = "mobileprovision"
	}
	
	func getFile(_ type: FileRequest, from cert: CertificatePair) -> URL? {
		guard let url = getUuidDirectory(for: cert) else {
			return nil
		}
		
		return FileManager.default.getPath(in: url, for: type.rawValue)
	}
	
	func getProvisionFileDecoded(for cert: CertificatePair) -> Certificate? {
		guard let url = getFile(.provision, from: cert) else {
			return nil
		}
		
		let read = CertificateReader(url)
		return read.decoded
	}
	
	func getUuidDirectory(for cert: CertificatePair) -> URL? {
		guard let uuid = cert.uuid else {
			return nil
		}
		
		return FileManager.default.certificates(uuid)
	}
	
	func getAllCertificates() -> [CertificatePair] {
		let fetchRequest: NSFetchRequest<CertificatePair> = CertificatePair.fetchRequest()
		fetchRequest.sortDescriptors = CertificatePair.sortDescriptors
		return (try? context.fetch(fetchRequest)) ?? []
	}

	func moveCertificates(fromOffsets source: IndexSet, toOffset destination: Int) {
		var certificates = getAllCertificates()
		certificates.move(fromOffsets: source, toOffset: destination)
		for (index, cert) in certificates.enumerated() {
			cert.sortIndex = Int32(index)
		}
		saveContext()
	}

	/// New certificates go to the top of the list.
	private func _nextCertificateSortIndex() -> Int32 {
		let request: NSFetchRequest<CertificatePair> = CertificatePair.fetchRequest()
		request.sortDescriptors = CertificatePair.sortDescriptors
		request.fetchLimit = 1
		return ((try? context.fetch(request))?.first?.sortIndex ?? 1) - 1
	}
}

extension CertificatePair {
	/// The order people arrange; certificates never moved stay newest first.
	static let sortDescriptors = [
		NSSortDescriptor(keyPath: \CertificatePair.sortIndex, ascending: true),
		NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)
	]
}

extension Collection where Element == CertificatePair {
	/// The certificate with this uuid, else the first.
	func selected(_ uuid: String?) -> CertificatePair? {
		first { $0.uuid == uuid } ?? first
	}
}

// MARK: - Platforms (NullSign)
/// iPhone apps are signed with a certificate whose provisioning profile
/// covers iOS, and Apple TV apps with one that covers tvOS. The certificate
/// selected in Certificates is used whenever it fits the app; otherwise
/// NullSign uses the one last used for that platform, else the first that fits.
extension Storage {
	fileprivate static func _certificateKey(for platform: AppPlatform) -> String {
		"feather.selectedCert.\(platform.rawValue)"
	}

	/// A certificate's profile never changes, so its platforms are read once.
	private static let _platformCache = NSCache<NSString, NSArray>()

	private func _platforms(of cert: CertificatePair) -> [String]? {
		if let uuid = cert.uuid, let cached = Self._platformCache.object(forKey: uuid as NSString) as? [String] {
			return cached
		}
		guard let profile = getProvisionFileDecoded(for: cert) else { return nil }
		let platforms = profile.Platform.map { $0.lowercased() }
		if let uuid = cert.uuid {
			Self._platformCache.setObject(platforms as NSArray, forKey: uuid as NSString)
		}
		return platforms
	}

	func certificate(_ cert: CertificatePair, supports platform: AppPlatform) -> Bool {
		guard let platforms = _platforms(of: cert) else {
			// An unreadable profile is never assumed to cover Apple TV.
			return platform == .iOS
		}
		switch platform {
		case .iOS:
			// Profiles that name no platform predate the field and are iOS.
			return platforms.isEmpty || platforms.contains { $0.contains("ios") || $0.contains("iphone") }
		case .tvOS:
			return platforms.contains { $0.contains("tvos") || $0.contains("appletv") }
		}
	}

	/// The certificate to sign an app for this platform with.
	func preferredCertificate(for platform: AppPlatform) -> CertificatePair? {
		let certificates = getAllCertificates()
		let selected = certificates.selected(UserDefaults.standard.string(forKey: Self.selectedCertificateKey))

		if let selected, certificate(selected, supports: platform) {
			return selected
		}
		if let uuid = UserDefaults.standard.string(forKey: Self._certificateKey(for: platform)),
		   let remembered = certificates.first(where: { $0.uuid == uuid && certificate($0, supports: platform) }) {
			return remembered
		}
		if let first = certificates.first(where: { certificate($0, supports: platform) }) {
			return first
		}
		// No certificate fits an iPhone app: fall back to the selected one so
		// signing can still say what's wrong.
		return platform == .iOS ? selected : nil
	}

	/// Remembers the certificate chosen for apps of this platform.
	func rememberCertificate(_ cert: CertificatePair, for platform: AppPlatform) {
		guard certificate(cert, supports: platform), let uuid = cert.uuid else { return }
		UserDefaults.standard.set(uuid, forKey: Self._certificateKey(for: platform))
	}

	/// The certificate to sign an app with: the chosen one when its profile
	/// covers the app's platform, else that platform's preferred certificate.
	func signingCertificate(for app: AppInfoPresentable, chosen: CertificatePair?) -> CertificatePair? {
		let platform = app.platform
		if let chosen, certificate(chosen, supports: platform) { return chosen }
		return preferredCertificate(for: platform) ?? chosen
	}

	/// Carries NullSign 1.x's choices into 2.0, once. 1.x remembered the
	/// iPhone certificate on its own, apart from the selected one, which could
	/// be left on an Apple TV certificate.
	func migrateNullSign1CertificateChoice() {
		let key = "nullsign.didMigrate1xCertificateChoice"
		guard !UserDefaults.standard.bool(forKey: key) else { return }
		UserDefaults.standard.set(true, forKey: key)

		guard
			let uuid = UserDefaults.standard.string(forKey: Self._certificateKey(for: .iOS)),
			let cert = certificate(for: uuid),
			certificate(cert, supports: .iOS)
		else {
			return
		}
		UserDefaults.standard.set(uuid, forKey: Self.selectedCertificateKey)
	}
}
