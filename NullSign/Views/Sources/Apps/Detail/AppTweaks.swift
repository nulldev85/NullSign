//
//  AppTweaks.swift
//  NullSign
//

import Foundation

/// A tweak a source says is built into an app.
struct AppTweak: Hashable, Identifiable {
	let name: String
	let version: String?

	var id: String { name.lowercased() }
}

/// Sources have no field for tweaks, but many write them into the name or the
/// subtitle: "YouTube (Cercube 5.3)", or "YouTube 15.15.1 | Cercube 5.1.17".
/// Only those two forms are read. Anything else could be a guess.
enum AppTweaks {
	static func find(name: String, subtitle: String?, version: String?) -> [AppTweak] {
		let app = _plainName(name)
		var found: [AppTweak] = []
		for tweak in _inParentheses(name) + _inSubtitle(subtitle, app: app, version: version)
		where tweak.name.lowercased() != app.lowercased() && !found.contains(where: { $0.id == tweak.id }) {
			found.append(tweak)
		}
		return found
	}

	/// "YouTube++ (Cercube 5.3)" is "YouTube".
	private static func _plainName(_ name: String) -> String {
		(name.components(separatedBy: "(").first ?? name)
			.trimmingCharacters(in: CharacterSet(charactersIn: "+").union(.whitespaces))
	}

	/// Needs a version, "(Beta)" and "(No Ads)" are not tweaks.
	private static func _inParentheses(_ name: String) -> [AppTweak] {
		guard let open = name.firstIndex(of: "("), let close = name[open...].firstIndex(of: ")") else { return [] }
		return name[name.index(after: open)..<close]
			.components(separatedBy: CharacterSet(charactersIn: ",|"))
			.compactMap(_split)
			.filter { $0.version != nil }
	}

	/// The first part has to be the app with its own version, or a line that
	/// only happens to use the same bar would count.
	private static func _inSubtitle(_ subtitle: String?, app: String, version: String?) -> [AppTweak] {
		let parts = (subtitle ?? "").components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
		guard
			parts.count > 1, let version, !version.isEmpty,
			let first = _split(parts[0]), first.version == version,
			first.name.lowercased() == app.lowercased()
		else { return [] }
		return parts.dropFirst().compactMap(_split)
	}

	/// "Rocket 3.6.8" is a name and a version, "NoAds" a name alone.
	private static func _split(_ text: String) -> AppTweak? {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard (2...40).contains(text.count), text.contains(where: \.isLetter) else { return nil }
		var words = text.split(separator: " ").map(String.init)
		guard words.count > 1, let last = words.last else { return AppTweak(name: text, version: nil) }
		let number = last.lowercased().hasPrefix("v") ? String(last.dropFirst()) : last
		guard number.first?.isNumber == true, number.contains(".") else { return AppTweak(name: text, version: nil) }
		words.removeLast()
		return AppTweak(name: words.joined(separator: " "), version: number)
	}
}
