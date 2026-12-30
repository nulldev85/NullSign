//
//  ZsignHandler.swift
//  NullSign
//
//  Created by samara on 17.04.2025.
//

import Foundation
import Zsign
import UIKit

final class ZsignHandler {
	private var _appUrl: URL
	private var _options: Options
	private var _certificate: CertificatePair?
	private let _profile: ProvisioningProfile?
	
	init(
		appUrl: URL,
		options: Options = OptionsManager.shared.options,
		cert: CertificatePair? = nil,
		profile: ProvisioningProfile? = nil
	) {
		self._appUrl = appUrl
		self._options = options
		self._certificate = cert
		self._profile = profile
	}
	
	func disinject() async throws {
		guard !_options.disInjectionFiles.isEmpty else {
			return
		}
		
		SigningLog.shared.info(.localized("Removing injected dylibs"))

		let bundle = Bundle(url: _appUrl)
		let execPath = _appUrl.appendingPathComponent(bundle?.exec ?? "").relativePath

		if !Zsign.removeDylibs(appExecutable: execPath, using: _options.disInjectionFiles) {
			throw SigningFileHandlerError.disinjectFailed
		}
	}
	
	func sign() async throws {
		guard let cert = _certificate else {
			throw SigningFileHandlerError.missingCertifcate
		}

		StdoutCapture.shared.start { SigningLog.shared.info($0) }
		defer { StdoutCapture.shared.stop() }

		let mainProfile = Storage.shared.getFile(.provision, from: cert)
		let provision = _profile?.url ?? mainProfile
		var succeeded = true
		let isSigned = Zsign.sign(
			appPath: _appUrl.relativePath,
			provisionPath: provision?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? "",
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			// Zsign's flag is inverted: true embeds the profile.
			removeProvision: !_removesProvisioningProfile(provision, main: mainProfile),
			completion: { succeeded = $0 }
		)
		guard isSigned, succeeded else { throw SigningFileHandlerError.signFailed }
	}

	/// The profile goes inside the app unless Remove Provisioning is on, and
	/// only the main profile can be left out, since the device already has it.
	/// Apple TV apps always carry theirs: an Apple TV has no profile installed
	/// until an app brings one, and without it tvOS refuses the app.
	private func _removesProvisioningProfile(_ provision: URL?, main: URL?) -> Bool {
		guard _options.removeProvisioning, provision?.lastPathComponent == main?.lastPathComponent else { return false }
		let info = NSDictionary(contentsOf: _appUrl.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
		return !TVIconSelection.isTVApp(info)
	}
}
