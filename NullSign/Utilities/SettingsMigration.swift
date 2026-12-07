//
//  SettingsMigration.swift
//  NullSign
//

import Foundation
import BackgroundTasks

/// Earlier builds kept some settings under another "…Sign." key prefix.
/// They move to "NullSign." once, so an update never resets anyone's toggles.
enum SettingsMigration {
	private static let _doneKey = "NullSign.settingsPrefixMigrated"
	private static let _webUserKey = "Feather.webManager.user"

	/// Run before anything reads settings.
	static func runIfNeeded() {
		let defaults = UserDefaults.standard
		guard !defaults.bool(forKey: _doneKey) else { return }

		let stored = Bundle.main.bundleIdentifier.flatMap(defaults.persistentDomain(forName:))
			?? defaults.dictionaryRepresentation()

		for (key, value) in stored {
			guard let newKey = modernKey(for: key) else { continue }
			if defaults.object(forKey: newKey) == nil {
				defaults.set(value, forKey: newKey)
			}
			defaults.removeObject(forKey: key)

			// The old default web upload username was the old short name.
			let oldName = String(key[..<key.index(key.firstIndex(of: ".")!, offsetBy: -4)]).lowercased()
			if defaults.string(forKey: _webUserKey) == oldName {
				defaults.set("nullsign", forKey: _webUserKey)
			}
		}

		// Background jobs queued under the old task names would never run again.
		BGTaskScheduler.shared.cancelAllTaskRequests()
		defaults.set(true, forKey: _doneKey)
	}

	/// "<Name>Sign.foo" → "NullSign.foo". Nil for keys that are already current or never had that prefix.
	static func modernKey(for key: String) -> String? {
		guard let dot = key.firstIndex(of: ".") else { return nil }
		let prefix = key[..<dot]
		guard
			prefix != "NullSign",
			prefix.count > 4,
			prefix.hasSuffix("Sign"),
			prefix.allSatisfy(\.isLetter)
		else { return nil }
		return "NullSign" + key[dot...]
	}
}
