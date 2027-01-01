//
//  AppCategory.swift
//  NullSign
//

import Foundation

/// The Apps page's categories, in the order of its tabs.
enum AppCategory: String, CaseIterable, Identifiable, Sendable {
	case social, video, photo, games, health, learning, tools

	var id: String { rawValue }
}

/// Works out where an app belongs. Most sources don't say, or say it wrong, so
/// well-known apps go first, then what the source says, then the app's own words.
enum AppClassifier {
	struct Match: Equatable, Sendable {
		var category: AppCategory
		/// Well-known apps share a key across their tweaked builds and come first
		var brand: String?
		var rank = Int.max
	}

	static func match(
		name: String,
		bundleID: String? = nil,
		subtitle: String? = nil,
		description: String? = nil,
		sourceCategory: String? = nil
	) -> Match {
		if let known = _known(name: name, bundleID: bundleID) { return known }
		if let category = sourceCategory.flatMap(category(named:)) { return Match(category: category) }
		return Match(category: _guess(name: name, bundleID: bundleID, subtitle: subtitle, description: description) ?? .tools)
	}

	/// Generic labels like "other" or "lifestyle" say nothing, so they're nil
	static func category(named label: String) -> AppCategory? {
		let label = label.lowercased()
		let words = Set(_words(in: label))
		return _labels.first { entry in
			entry.words.contains { $0.count < 4 ? words.contains($0) : label.contains($0) }
		}?.category
	}

	// MARK: Same app

	/// Two listings are the same app when they share any of these. Sources
	/// change names ("Infuse Pro", "Infuse++") and bundle IDs as they like.
	static func identity(name: String, bundleID: String?, match: Match, isTV: Bool) -> Set<String> {
		let keys = _identity(name: name, bundleID: bundleID, match: match)
		return isTV ? Set(keys.map { tvPrefix + $0 }) : keys
	}

	/// An Apple TV build is not the app for this device, it's updated on its own
	static let tvPrefix = "tv "

	private static func _identity(name: String, bundleID: String?, match: Match) -> Set<String> {
		if let brand = match.brand { return ["brand:" + (_sameApp[brand] ?? brand)] }
		var keys: Set<String> = []
		if let bundleID, !bundleID.isEmpty { keys.insert("id:" + bundleID.lowercased()) }
		let base = baseName(name)
		if !base.isEmpty { keys.insert("name:" + base) }
		return keys
	}

	/// Tweaked apps carry either the app's version or the tweak's, and those
	/// say nothing about each other: Instagram 460 isn't newer than a tweak's
	/// 2.2. It's nil when the numbers are too far apart to be the same kind.
	static func compareVersions(_ lhs: String?, _ rhs: String?) -> ComparisonResult? {
		guard let lhs = lhs.flatMap(_versionNumbers), let rhs = rhs.flatMap(_versionNumbers) else { return nil }
		guard max(lhs[0], rhs[0]) <= min(lhs[0], rhs[0]) * 2 + 1 else { return nil }
		for index in 0..<max(lhs.count, rhs.count) {
			let (left, right) = (index < lhs.count ? lhs[index] : 0, index < rhs.count ? rhs[index] : 0)
			if left != right { return left > right ? .orderedDescending : .orderedAscending }
		}
		return .orderedSame
	}

	/// "v21.51.1 (956)" is 21, 51 and 1. Nothing if it doesn't start with a number
	private static func _versionNumbers(_ version: String) -> [Int]? {
		var text = version.trimmingCharacters(in: .whitespaces)[...]
		if text.first == "v" || text.first == "V" { text = text.dropFirst() }
		let numbers = text.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }.split(separator: ".").compactMap { Int($0) }
		return numbers.isEmpty ? nil : numbers
	}

	/// Some sources give an app's Apple TV build the same name and bundle ID
	/// as the one for iPhone, then only its file says which one it is.
	static func isTVBuild(name: String?, url: URL?) -> Bool {
		if name?.lowercased().contains("tvos") == true { return true }
		guard let file = url?.lastPathComponent.lowercased(), file.contains("tvos") else { return false }
		return _words(in: file).contains { $0 == "tvos" || $0 == "appletvos" }
	}

	/// The name without what sources tack onto it
	static func baseName(_ name: String) -> String {
		var base = name
		if base.range(of: "os", options: .caseInsensitive) != nil {
			base = base.replacingOccurrences(of: #"\b(tvos|ipados|ios)\b"#, with: "", options: [.regularExpression, .caseInsensitive])
		}
		for separator in ["(", "[", " - ", " – ", " — ", " | "] {
			if let range = base.range(of: separator), range.lowerBound > base.startIndex { base = String(base[..<range.lowerBound]) }
		}
		var words = _words(in: base, keepsNumbers: true)
		while words.count > 1, let last = words.last, _editions.contains(last) { words.removeLast() }
		return _squash(words.joined())
	}

	private static let _editions: Set<String> = [
		"plus", "pro", "premium", "vip", "mod", "modded", "hack", "hacked", "cracked", "unlocked", "tweaked", "tweak", "beta", "ipa", "app", "for"
	]

	/// Known apps with a second entry in the list
	private static let _sameApp = [
		"eeveespotify": "spotify", "vlcformobile": "vlc", "peacocktv": "peacock", "tubitv": "tubi", "disneyplus": "disney", "hbomax": "max",
		"locketwidget": "locket", "vkontakte": "vk", "weixin": "wechat", "bigolive": "bigo", "lensaai": "lensa", "dazzcam": "dazz",
		"deltaemulator": "delta", "manicemu": "manic", "risesleep": "rise", "ankimobile": "anki", "gauthmath": "gauth",
		"documentsbyreaddle": "documents"
	]

	// MARK: Known apps

	private static func _known(name: String, bundleID: String?) -> Match? {
		let squashed = _squash(name)
		let bundle = bundleID?.lowercased() ?? ""

		if let rank = _exact[squashed] { return _match(rank) }

		// The longest hit wins, so YouTube Music isn't YouTube
		var best: (length: Int, rank: Int)?
		for needle in _needles {
			let text = needle.isBundle ? bundle : squashed
			guard needle.text.count > best?.length ?? 0, text.utf8.count >= needle.text.utf8.count, text.contains(needle.text) else { continue }
			best = (needle.text.count, needle.rank)
		}
		return (best?.rank ?? _exact[baseName(name)]).map(_match)
	}

	private static func _match(_ rank: Int) -> Match {
		Match(category: _brands[rank].category, brand: _brands[rank].key, rank: rank)
	}

	private static func _squash(_ text: String) -> String {
		String(String.UnicodeScalarView(
			text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased().unicodeScalars
				.filter { CharacterSet.alphanumerics.contains($0) }
		))
	}

	// MARK: Guessing

	private static func _guess(name: String, bundleID: String?, subtitle: String?, description: String?) -> AppCategory? {
		var scores: [AppCategory: Int] = [:]

		func add(_ text: String?, weight: Int, isProse: Bool = false) {
			guard let text else { return }
			// A word counts once, a description that repeats itself isn't more right
			for word in Set(_words(in: text)) {
				guard let category = _keywords[word], !isProse || !_vague.contains(word) else { continue }
				scores[category, default: 0] += weight
			}
		}

		add(name, weight: 5)
		add(bundleID, weight: 3)
		add(subtitle, weight: 3)
		add(description.map { String($0.prefix(200)) }, weight: 2, isProse: true)

		// Ties go to the earlier tab, so the same app never moves around
		return AppCategory.allCases
			.compactMap { category in scores[category].map { (category, $0) } }
			.max { $0.1 < $1.1 || ($0.1 == $1.1 && _index($0.0) > _index($1.0)) }?
			.0
	}

	private static func _index(_ category: AppCategory) -> Int {
		AppCategory.allCases.firstIndex(of: category) ?? 0
	}

	/// "MusicPlayer2" is music and player
	private static func _words(in text: String, keepsNumbers: Bool = false) -> [String] {
		var words: [String] = []
		var word = ""
		var wasLowercase = false
		for character in text {
			let startsWord = character.isUppercase && wasLowercase
			let isPart = character.isLetter || (keepsNumbers && character.isNumber)
			if !isPart || startsWord {
				if !word.isEmpty { words.append(word) }
				word = ""
			}
			if isPart { word += character.lowercased() }
			wasLowercase = character.isLowercase
		}
		if !word.isEmpty { words.append(word) }
		return words
	}
}

// MARK: - Lists
private extension AppClassifier {
	struct Brand {
		let key: String
		let category: AppCategory
		var names: [String] = []
		var exact: [String] = []
		var bundles: [String] = []
	}

	struct Needle {
		let text: String
		let rank: Int
		let isBundle: Bool
	}

	static let _exact: [String: Int] = {
		var ranks: [String: Int] = [:]
		for (rank, brand) in _brands.enumerated() {
			for name in brand.exact { ranks[name] = rank }
		}
		return ranks
	}()

	static let _needles: [Needle] = _brands.enumerated().flatMap { rank, brand in
		brand.names.map { Needle(text: $0, rank: rank, isBundle: false) }
			+ brand.bundles.map { Needle(text: $0, rank: rank, isBundle: true) }
	}

	private static func _named(_ category: AppCategory, _ names: String...) -> [Brand] {
		names.map { Brand(key: $0, category: category, names: [$0]) }
	}

	/// Short names that are also plain words only count as the whole name
	private static func _exactly(_ category: AppCategory, _ names: String...) -> [Brand] {
		names.map { Brand(key: $0, category: category, exact: [$0]) }
	}

	// Most popular first in every category, it's the order they show up in
	static let _brands: [Brand] = [
		[
			Brand(key: "instagram", category: .social, names: ["instagram", "instarocket"], bundles: ["burbn.instagram", "com.instagram"]),
			Brand(key: "tiktok", category: .social, names: ["tiktok"], bundles: ["zhiliaoapp.musically", "ss.iphone.ugc"]),
			Brand(key: "x", category: .social, names: ["twitter"], exact: ["x", "bhx", "xtwitter"], bundles: ["atebits.tweetie2"]),
			Brand(key: "whatsapp", category: .social, names: ["whatsapp"], bundles: ["net.whatsapp"]),
			Brand(key: "snapchat", category: .social, names: ["snapchat"], bundles: ["toyopagroup.picaboo"]),
			Brand(key: "facebook", category: .social, names: ["facebook"], bundles: ["com.facebook.facebook"]),
			Brand(key: "reddit", category: .social, names: ["reddit"], bundles: ["com.reddit", "christianselig.apollo"]),
			Brand(key: "discord", category: .social, names: ["discord"], bundles: ["hammerandchisel.discord"]),
			Brand(key: "messenger", category: .social, exact: ["messenger", "facebookmessenger"], bundles: ["com.facebook.messenger"]),
			Brand(key: "telegram", category: .social, names: ["telegram", "nicegram", "swiftgram"], bundles: ["ph.telegra"]),
			Brand(key: "threads", category: .social, exact: ["threads"], bundles: ["burbn.barcelona"]),
			Brand(key: "bereal", category: .social, names: ["bereal"], bundles: ["alexisbarreyat.bereal"])
		],
		_named(.social, "tinder", "bumble", "tumblr", "pinterest", "bluesky", "grindr", "badoo", "linkedin", "wechat", "weixin", "viber", "clubhouse", "mastodon", "truthsocial", "likee", "bigolive", "locketwidget", "vkontakte", "snapkit"),
		_exactly(.social, "hinge", "vk", "kik", "line", "signal", "zalo", "locket", "apollo", "bigo"),
		[
			Brand(key: "youtube", category: .video, names: ["youtube", "ytlite", "ytplus", "uyou", "ytkace"], bundles: ["com.google.ios.youtube"]),
			Brand(key: "spotify", category: .video, names: ["spotify"], bundles: ["com.spotify.client"]),
			Brand(key: "twitch", category: .video, names: ["twitch"], bundles: ["tv.twitch"]),
			Brand(key: "youtubemusic", category: .video, names: ["youtubemusic", "ytmusic"], bundles: ["com.google.ios.youtubemusic"])
		],
		_named(.video, "netflix", "crunchyroll", "soundcloud", "disneyplus", "hbomax", "primevideo", "deezer", "shazam", "infuse", "stremio", "moviebox", "loklok", "jellyfin", "bilibili", "audiomack", "iheart", "dailymotion", "paramountplus", "peacocktv", "tubitv", "plutotv", "applemusic", "hdoplay", "hdobox", "vlcformobile", "amazonmusic", "eeveespotify", "smule"),
		_exactly(.video, "disney", "hulu", "max", "plex", "vlc", "kodi", "emby", "tidal", "musi", "kick", "pandora", "rumble", "viki", "iqiyi", "tubi", "peacock", "vimeo", "brew", "channels", "soor"),
		_named(.photo, "picsart", "facetune", "capcut", "snapedit", "lightroom", "photoshop", "canva", "remini", "faceapp", "inshot", "videoleap", "kinemaster", "alightmotion", "lumafusion", "meitu", "beautyplus", "photoroom", "pixelcut", "photoleap", "snapseed", "vsco", "polarr", "lensaai", "prequel", "procreate", "beautycam", "youcam", "facelab", "reface"),
		_exactly(.photo, "unfold", "epik", "hypic", "snow", "halide", "splice", "lensa", "vn", "tempo", "dazz", "dazzcam", "nomo", "polish", "foodie"),
		[
			Brand(key: "pokemongo", category: .games, names: ["pokemongo"], exact: ["ipogo", "spooferpro"], bundles: ["nianticlabs.pokemongo"])
		],
		_named(.games, "roblox", "minecraft", "clashofclans", "clashroyale", "brawlstars", "subwaysurf", "candycrush", "pubg", "freefire", "callofduty", "genshin", "amongus", "geometrydash", "terraria", "stardewvalley", "8ballpool", "hillclimb", "templerun", "fruitninja", "angrybirds", "plantsvszombies", "monopolygo", "royalmatch", "grandtheftauto", "gtasanandreas", "hayday", "colorpop", "pixelcolor", "retroarch", "ppsspp", "dolphinios", "deltaemulator", "homescapes", "gardenscapes", "minimetro", "asphalt", "fortnite", "mobilelegends", "coinmaster", "dragoncity"),
		_exactly(.games, "delta", "provenance", "gamma", "folium", "manic", "manicemu", "sudoku", "chess", "wordle", "solitaire"),
		_named(.health, "strava", "myfitnesspal", "headspace", "yazio", "fitia", "lifesum", "fitbod", "sleepcycle", "risesleep", "peloton", "muscleandmotion", "autosleep", "betterme", "sweatcoin", "nikerunclub", "niketrainingclub", "welltory", "bodyfast", "musclebooster", "adidasrunning"),
		_exactly(.health, "rise", "calm", "flo", "hevy", "strong", "noom", "fitbit", "whoop", "zero", "fastic", "athlytic", "balance", "clue"),
		_named(.learning, "duolingo", "boldvoice", "photomath", "quizlet", "babbel", "memrise", "busuu", "khanacademy", "coursera", "udemy", "skillshare", "sololearn", "brainly", "rosettastone", "mondly", "lumosity", "blinkist", "mathway", "symbolab", "wolframalpha", "ankimobile", "elsaspeak", "grammarly", "kindle", "goodreads", "gauthmath"),
		_exactly(.learning, "elevate", "brilliant", "mimo", "anki", "peak", "impulse", "headway", "cake", "chegg", "drops", "speak", "audible", "gauth"),
		_named(.tools, "notability", "iscreen", "chatgpt", "goodnotes", "widgetsmith", "speedtest", "camscanner", "1password", "adguard", "nordvpn", "expressvpn", "surfshark", "truecaller", "trollstore", "filza", "widgy", "nullsign", "microsoft", "finereader", "torbrowser"),
		_exactly(.tools, "documents", "documentsbyreaddle", "esign", "ksign", "gbox", "feather", "scarlet", "sidestore", "altstore", "bear", "notion", "opener", "safari", "chrome", "browser", "gemini", "claude", "grok", "opera")
	].flatMap { $0 }

	/// First match wins: "Photo & Video" is photos, "Music Games" is games
	static let _labels: [(category: AppCategory, words: [String])] = [
		(.social, ["social", "messag", "chat", "dating", "communication", "instagram", "twitter", "tiktok", "facebook"]),
		(.photo, ["photo", "camera", "editing", "editor", "graphic", "design"]),
		(.games, ["game", "gaming", "emulator", "arcade", "puzzle"]),
		(.health, ["health", "fitness", "medical", "workout", "wellness"]),
		(.learning, ["education", "learn", "reference", "book", "language", "study"]),
		(.video, ["video", "music", "entertain", "movie", "tv", "stream", "anime", "audio", "podcast", "sport", "media", "youtube", "spotify"]),
		(.tools, ["utilit", "tool", "product", "business", "develop", "finance", "jailbreak", "system", "browser", "vpn", "signer"])
	]

	/// Any description can have these, they only count in a name
	static let _vague: Set<String> = [
		"image", "images", "background", "filter", "filters", "run", "running", "steps", "cycle", "weight", "water", "habit", "balance",
		"stories", "friends", "friend", "sound", "streams", "stream", "player", "idle", "tower", "war", "hero", "pool", "adventure",
		"reading", "reader", "book", "study", "course", "kids", "school", "sign", "notes", "note", "theme", "themes", "storage", "remote", "clean"
	]

	static let _keywords: [String: AppCategory] = {
		let words: [AppCategory: String] = [
			.social: "chat chats chatting messenger messaging messages dating social followers follower friends friend unfollowed unfollow stories community mastodon matrix sms tweet tweets",
			.video: "music musics audio song songs lyrics radio podcast podcasts playlist playlists player streaming streamer streams stream movie movies cinema film films tv iptv anime manga webtoon comic comics video videos episodes sound equalizer karaoke concert scrobbling lossless mp3 drama dramas",
			.photo: "photo photos photography camera cam image images picture pictures editor editing edit collage filter filters selfie retouch wallpaper wallpapers background portrait video art drawing sketch gif avatar enhancer enhance makeup beauty lens cartoon",
			.games: "game games gaming gamer emulator emulators arcade puzzle puzzles rpg racing racer simulator battle battles war wars zombie zombies craft runner sudoku chess solitaire poker casino quest dungeon tycoon multiplayer shooter sniper ninja dragon dragons hero heroes kingdom clash coloring gba nds 3ds n64 psp nintendo playstation jigsaw crossword mahjong billiards pool soccer football basketball adventure survival tower defense idle merge knight knights",
			.health: "health healthy fitness workout workouts exercise exercises gym yoga pilates calorie calories diet nutrition fasting sleep sleeping meditation meditate mindfulness running run steps pedometer period pregnancy cycle weight muscle heart medical doctor pill water hydration training habit stretching bodybuilding",
			.learning: "learn learning language languages english spanish french german japanese korean chinese study studying school education educational course courses lesson lessons math maths dictionary vocabulary quiz flashcards flashcard exam homework teacher student students book books ebook ebooks reading reader science physics piano guitar coding brain trivia bible quran kids",
			.tools: "tool tools utility utilities vpn proxy browser file files manager scanner scan pdf notes note keyboard calculator calendar weather converter widget widgets launcher signer signing sign ipa jailbreak trollstore password passwords authenticator cleaner clean storage battery wifi network remote terminal ssh torrent downloader clipboard translator translate invoice budget finance bank wallet maps map navigation printer print recorder backup adblock blocker firewall dns repo repos tweak tweaks theme themes theming icons font fonts shortcuts reminder reminders todo planner email mail ai gpt bundleid deb"
		]
		var keywords: [String: AppCategory] = [:]
		// "video" is in two lists: photo apps edit it, but it alone means watching
		for category in AppCategory.allCases.reversed() {
			for word in words[category, default: ""].split(separator: " ") { keywords[String(word)] = category }
		}
		return keywords
	}()
}
