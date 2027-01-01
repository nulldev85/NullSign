//
//  RecordIcons.swift
//  NullSign
//

import UIKit

/// Icons kept next to a history, so rows still have one after the app is gone from the library
struct RecordIcons {
	let directory: URL
	let queue: DispatchQueue

	func url(for id: String) -> URL { directory.appendingPathComponent("\(id).png") }

	/// Rows ask every time they draw, so what's found stays in memory, and so
	/// does what isn't there. Only for the main thread.
	private static let _images = NSCache<NSString, UIImage>()
	private static var _missing: Set<String> = []

	func image(for id: String) -> UIImage? {
		let path = url(for: id).path
		if let image = Self._images.object(forKey: path as NSString) { return image }
		guard !Self._missing.contains(path) else { return nil }
		guard let image = UIImage(contentsOfFile: path) else {
			Self._missing.insert(path)
			return nil
		}
		Self._images.setObject(image, forKey: path as NSString)
		return image
	}

	func save(from bundle: URL, for id: String, then update: @escaping () -> Void) {
		let destination = url(for: id)
		queue.async {
			guard let icon = appIcon(in: bundle) else { return }
			let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { _ in
				icon.draw(in: CGRect(x: 0, y: 0, width: 120, height: 120))
			}
			try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			try? image.pngData()?.write(to: destination, options: .atomic)
			DispatchQueue.main.async {
				Self._images.removeObject(forKey: destination.path as NSString)
				Self._missing.remove(destination.path)
				update()
			}
		}
	}

	func remove(_ ids: [String]) {
		let files = ids.map(url(for:))
		queue.async { files.forEach { try? FileManager.default.removeItem(at: $0) } }
	}

	func removeAll() {
		queue.async { try? FileManager.default.removeItem(at: directory) }
	}
}
