//
//  AppTweaks.swift
//  NullSign
//

import Foundation

/// A tweak a source says is built into an app.
struct AppTweak: Hashable, Identifiable {
	let name: String
	let version: String?
	var known: KnownTweak? { KnownTweak.find(name) }

	var id: String { name.lowercased() }
}

/// Popular tweaks, as sources only give a name.
struct KnownTweak {
	let name: String
	let about: String
	let symbol: String

	static func find(_ name: String) -> KnownTweak? {
		_all[name.lowercased().filter { $0.isLetter || $0.isNumber }]
	}

	private static let _all: [String: KnownTweak] = {
		let ryukGram = KnownTweak(name: "RyukGram", about: "Instagram with downloads, feed filters and more privacy options.", symbol: "slider.horizontal.3")
		let ytkace = KnownTweak(name: "YTKACE", about: "YouTube with downloads, SponsorBlock and background playback.", symbol: "puzzlepiece.extension")
		let neoFreeBird = KnownTweak(name: "NeoFreeBird", about: "Brings the Twitter look back to X, blocks ads and saves videos.", symbol: "nosign")
		let eevee = KnownTweak(name: "EeveeSpotify", about: "Spotify with free listening and custom lyrics.", symbol: "music.note")
		let cercube = KnownTweak(name: "Cercube", about: "YouTube with video downloads and audio only saving.", symbol: "arrow.down.circle")
		let rocket = KnownTweak(name: "Rocket", about: "Instagram with post saving, reposting and more.", symbol: "arrow.down.circle")
		return [
			"ryukgram": ryukGram, "ytkace": ytkace, "neofreebird": neoFreeBird, "nfb": neoFreeBird,
			"eeveespotify": eevee, "eeveespotifyreborn": eevee, "cercube": cercube, "rocket": rocket
		]
	}()
}

/// Sources have no field for tweaks, but many write them into the name or the
/// subtitle: "YouTube (Cercube 5.3)", or "YouTube 15.15.1 | Cercube 5.1.17".
/// Only those two forms are read, and the names of popular ones. Anything else
/// could be a guess.
enum AppTweaks {
	static func find(name: String, subtitle: String?, version: String?) -> [AppTweak] {
		let app = _plainName(name)
		var found: [AppTweak] = []
		for tweak in _inParentheses(name) + _inSubtitle(subtitle, app: app, version: version)
		where tweak.name.lowercased() != app.lowercased() && !found.contains(where: { $0.id == tweak.id }) {
			found.append(tweak)
		}
		// Some name the whole app after the tweak
		if found.isEmpty, KnownTweak.find(app) != nil { found.append(AppTweak(name: app, version: nil)) }
		return found
	}

	/// "Instagram (RyukGram 2.2.0)" is "Instagram", its tweaks are listed on their own.
	static func title(_ name: String) -> String {
		_inParentheses(name).isEmpty ? name : _plainName(name)
	}

	/// "YouTube++ (Cercube 5.3)" is "YouTube".
	private static func _plainName(_ name: String) -> String {
		(name.components(separatedBy: "(").first ?? name)
			.trimmingCharacters(in: CharacterSet(charactersIn: "+").union(.whitespaces))
	}

	/// Needs a version or a known name, "(Beta)" and "(No Ads)" are not tweaks.
	private static func _inParentheses(_ name: String) -> [AppTweak] {
		guard let open = name.firstIndex(of: "("), let close = name[open...].firstIndex(of: ")") else { return [] }
		return name[name.index(after: open)..<close]
			.components(separatedBy: CharacterSet(charactersIn: ",|"))
			.compactMap(_split)
			.filter { $0.version != nil || $0.known != nil }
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
