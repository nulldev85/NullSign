//
//  BackupCrypto.swift
//  NullSign
//

import Foundation
import CryptoKit
import CommonCrypto
import NimbleExtensions

enum BackupCrypto {
	private static let magic = Data("NULLBK1\n".utf8)
	private static let plainMagic = Data("NULLBK0\n".utf8)
	private static let saltCount = 16
	private static let iterations = 200_000

	enum Failure: LocalizedError {
		case badFormat
		case wrongPassword
		case passwordRequired
		case cryptoFailed

		var errorDescription: String? {
			switch self {
			case .badFormat: String.localized("This file isn't a valid NullSign backup.")
			case .wrongPassword: String.localized("Incorrect password or corrupted backup.")
			case .passwordRequired: String.localized("This backup needs a password.")
			case .cryptoFailed: String.localized("Backup encryption failed, please try again.")
			}
		}
	}

	/// Backups from earlier builds carry a different four-letter tag before "BK"; the rest of the format is identical.
	private static func _hasHeader(_ data: Data, version: Character) -> Bool {
		let header = Array(data.prefix(magic.count))
		guard header.count == magic.count else { return false }
		return header[0..<4].allSatisfy { (0x41...0x5A).contains($0) }
			&& header[4...].elementsEqual("BK\(version)\n".utf8)
	}

	static func isEncrypted(_ url: URL) -> Bool {
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		return (try? handle.read(upToCount: magic.count)).map { _hasHeader($0, version: "1") } ?? false
	}

	static func seal(_ plaintext: Data, password: String) throws -> Data {
		guard !password.isEmpty else { return plainMagic + plaintext }

		let salt = try _randomBytes(saltCount)
		let sealed = try AES.GCM.seal(plaintext, using: try _deriveKey(password: password, salt: salt))
		var out = magic
		out.append(salt)
		out.append(sealed.combined!)
		return out
	}

	static func unseal(_ data: Data, password: String) throws -> Data {
		if _hasHeader(data, version: "0") {
			return data.dropFirst(plainMagic.count)
		}
		guard data.count > magic.count + saltCount, _hasHeader(data, version: "1") else {
			throw Failure.badFormat
		}
		guard !password.isEmpty else { throw Failure.passwordRequired }
		let salt = data.subdata(in: magic.count..<(magic.count + saltCount))
		let box = data.subdata(in: (magic.count + saltCount)..<data.count)
		let key = try _deriveKey(password: password, salt: salt)
		do {
			return try AES.GCM.open(try AES.GCM.SealedBox(combined: box), using: key)
		} catch {
			throw Failure.wrongPassword
		}
	}

	private static func _randomBytes(_ count: Int) throws -> Data {
		var bytes = Data(count: count)
		let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
		guard status == errSecSuccess else { throw Failure.cryptoFailed }
		return bytes
	}

	private static func _deriveKey(password: String, salt: Data) throws -> SymmetricKey {
		var derived = [UInt8](repeating: 0, count: 32)
		let pw = Array(password.utf8)
		let status = pw.withUnsafeBytes { pwBuf in
			salt.withUnsafeBytes { saltBuf in
				CCKeyDerivationPBKDF(
					CCPBKDFAlgorithm(kCCPBKDF2),
					pwBuf.baseAddress?.assumingMemoryBound(to: Int8.self), pw.count,
					saltBuf.bindMemory(to: UInt8.self).baseAddress, salt.count,
					CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
					UInt32(iterations),
					&derived, derived.count
				)
			}
		}
		guard Int(status) == kCCSuccess else { throw Failure.cryptoFailed }
		return SymmetricKey(data: Data(derived))
	}
}
