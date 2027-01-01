import Foundation
import SwiftUI
import AltSourceKit

enum AppPlatform: String, CaseIterable {
	case iOS
	case tvOS
}

// A signed/imported app's uuid names an immutable, per-app directory (a
// re-sign or re-import always gets a fresh uuid), so its Info.plist never
// changes underneath an existing uuid — safe to cache indefinitely.
private final class AppPlatformCache {
	static let shared = AppPlatformCache()
	private init() {}

	private let cache = NSCache<NSString, NSString>()

	func platform(for uuid: String) -> AppPlatform? {
		(cache.object(forKey: uuid as NSString) as String?).flatMap(AppPlatform.init(rawValue:))
	}

	func insert(_ platform: AppPlatform, for uuid: String) {
		cache.setObject(platform.rawValue as NSString, forKey: uuid as NSString)
	}
}

extension AppInfoPresentable {
	var platform: AppPlatform {
		if let uuid, let cached = AppPlatformCache.shared.platform(for: uuid) {
			return cached
		}

		guard let appURL = Storage.shared.getAppDirectory(for: self),
		      let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist")) else {
			return .iOS
		}

		let supported = info["CFBundleSupportedPlatforms"] as? [String] ?? []
		let families = info["UIDeviceFamily"] as? [Int] ?? []
		let resolved: AppPlatform
		if supported.contains(where: { $0.localizedCaseInsensitiveContains("AppleTV") }) {
			resolved = .tvOS
		} else if supported.contains(where: { $0.localizedCaseInsensitiveContains("iPhone") }) {
			resolved = .iOS
		} else {
			resolved = supported.isEmpty && families.contains(3) ? .tvOS : .iOS
		}

		if let uuid {
			AppPlatformCache.shared.insert(resolved, for: uuid)
		}

		return resolved
	}
}

// MARK: - Sources

extension ASRepository.App {
	var isTVBuild: Bool { AppClassifier.isTVBuild(name: name, url: currentDownloadUrl) }

	/// Tells an Apple TV build apart when it's listed under the same name
	var displayName: String {
		isTVBuild && !currentName.localizedCaseInsensitiveContains("tvOS") ? "\(currentName) tvOS" : currentName
	}

	/// Whether a copy in the library can be this app. The iPhone and Apple TV
	/// builds of an app can share a bundle ID, and one is never the other.
	func isForSamePlatform(asTVCopy isTV: Bool, origin: AppOrigin?) -> Bool {
		if isTVBuild { return isTV }
		guard isTV else { return true }
		// Not every source says an app is for Apple TV. Then the copy's own
		// origin doesn't either.
		return origin.map { !$0.isTVBuild } ?? false
	}
}

extension AppOrigin {
	var isTVBuild: Bool { AppClassifier.isTVBuild(name: name, url: downloadURL) }
}

struct PlatformBadge: View {
	let platform: AppPlatform

	var body: some View {
		NullSignChip(
			text: platform.rawValue,
			systemImage: platform == .tvOS ? "appletv.fill" : "iphone",
			tint: platform == .tvOS ? NullSignStyle.crimson : Color.white,
			filled: platform == .tvOS
		)
		.accessibilityLabel(platform == .tvOS ? "Apple TV app" : "iPhone app")
	}
}
