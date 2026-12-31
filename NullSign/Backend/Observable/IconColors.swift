//
//  IconColors.swift
//  NullSign
//

import UIKit
import Combine
import Nuke

/// An icon on a card, for the card to take its color from
struct CardIcon {
	let key: String
	let load: @MainActor () async -> UIImage?
}

/// Remembers the colors of icons, so each is only looked at once
@MainActor
final class IconColors: ObservableObject {
	static let shared = IconColors()
	/// Further down a list they hardly change the card
	nonisolated static let limit = 6

	@Published private var _colors: [String: IconColor] = [:]
	private var _loading: [String: Task<IconColor?, Never>] = [:]

	private init() {}

	func palette(for icons: [CardIcon]) -> FolderPalette {
		let colors = icons.prefix(Self.limit).compactMap { _colors[$0.key] }
		return IconColor.card(of: colors).map(FolderPalette.init) ?? .brand
	}

	/// One group per tab. Each gets its colors in one go when all of its icons
	/// are there, so a card doesn't go through a few on the way.
	func load(_ groups: [[CardIcon]]) async {
		await withTaskGroup(of: Void.self) { tasks in
			for group in groups {
				let icons = Array(group.prefix(Self.limit))
				tasks.addTask { await self._load(icons) }
			}
		}
	}

	private func _load(_ icons: [CardIcon]) async {
		let missing = icons.filter { _colors[$0.key] == nil }
		guard !missing.isEmpty else { return }

		var tasks: [String: Task<IconColor?, Never>] = [:]
		for icon in missing {
			if let running = _loading[icon.key] {
				tasks[icon.key] = running
			} else {
				let task = Task<IconColor?, Never> {
					guard let image = await icon.load() else { return nil }
					return await Self._read(image)
				}
				tasks[icon.key] = task
				_loading[icon.key] = task
			}
		}

		var found: [String: IconColor] = [:]
		for (key, task) in tasks {
			if let color = await task.value { found[key] = color }
			_loading[key] = nil
		}
		// Another tab can have had the same icons
		found = found.filter { _colors[$0.key] == nil }
		if !found.isEmpty { _colors.merge(found) { $1 } }
	}

	private nonisolated static func _read(_ image: UIImage) async -> IconColor? {
		await Task.detached(priority: .userInitiated) {
			guard let icon = image.cgImage else { return nil }
			let side = IconColor.side
			var pixels = [UInt8](repeating: 0, count: side * side * 4)
			let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
				guard
					let space = CGColorSpace(name: CGColorSpace.sRGB),
					let context = CGContext(
						data: buffer.baseAddress,
						width: side,
						height: side,
						bitsPerComponent: 8,
						bytesPerRow: side * 4,
						space: space,
						bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
					)
				else { return false }
				context.interpolationQuality = .medium
				context.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
				return true
			}
			return isDrawn ? IconColor(pixels: pixels) : nil
		}.value
	}
}

// MARK: - Icons
extension CardIcon {
	init(_ image: UIImage, key: String) {
		self.init(key: key) { image }
	}

	/// From a source, or a file
	init?(url: URL?) {
		guard let url else { return nil }
		self.init(key: url.absoluteString) {
			url.isFileURL ? UIImage(contentsOfFile: url.path) : try? await ImagePipeline.shared.image(for: url)
		}
	}

	/// The way `SourceRemoteIcon` finds it
	init?(url: URL?, relativeTo source: URL?, fallbackAssetName: String?) {
		let fallback = { fallbackAssetName.flatMap { UIImage(named: $0) } }
		guard let url = SourceAssetURL.resolve(url, relativeTo: source) else {
			guard let fallbackAssetName else { return nil }
			self.init(key: fallbackAssetName) { fallback() }
			return
		}
		self.init(key: url.absoluteString) {
			if let image = SourceAssetURL.inlineImage(from: url) { return image }
			let image = try? await ImagePipeline.shared.image(for: LazyImageIcon.request(for: url, referer: source))
			return image ?? fallback()
		}
	}

	@MainActor
	init(record: DownloadRecord) {
		// It's saved a moment after the record
		if let image = DownloadHistory.shared.icon(for: record) {
			self.init(image, key: record.id)
		} else if let icon = CardIcon(url: record.iconURL) {
			self = icon
		} else {
			self.init(key: "\(record.id)-none") { nil }
		}
	}
}
