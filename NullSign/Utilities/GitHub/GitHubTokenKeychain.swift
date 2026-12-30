//
//  GitHubTokenKeychain.swift
//  NullSign
//

import Foundation
import Security

/// Keeps GitHub tokens in the keychain, never in settings or backups.
enum GitHubTokenKeychain {
	private static let _service = "com.nullsign.github"
	private static let _account = "tokens"

	private static var _query: [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: _service,
			kSecAttrAccount as String: _account
		]
	}

	static func read() -> String? {
		var query = _query
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne

		var result: AnyObject?
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func write(_ value: String) {
		let data = Data(value.utf8)
		let attributes: [String: Any] = [
			kSecValueData as String: data,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		]
		if SecItemUpdate(_query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
			SecItemAdd(_query.merging(attributes) { $1 } as CFDictionary, nil)
		}
	}

	static func delete() {
		SecItemDelete(_query as CFDictionary)
	}
}
