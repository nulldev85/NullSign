//
//  IconColor.swift
//  NullSign
//

import Foundation

/// How much of each color an icon has. Several of them make the colors of the
/// card they're on.
struct IconColor: Equatable, Sendable {
	struct Card: Equatable {
		let tint, base, glow: UInt32
	}

	/// The side of the square an icon is shrunk to before it's read
	static let side = 32
	private static let _bins = 24

	/// Per slice of the color wheel, adding up to how colorful the icon is
	private let _amounts: [Double]
	private let _saturations: [Double]

	/// Takes `side` × `side` pixels of premultiplied red, green, blue and alpha
	init?(pixels: [UInt8]) {
		var amounts = [Double](repeating: 0, count: Self._bins)
		var saturations = amounts
		var opaque = 0.0

		for start in stride(from: 0, to: pixels.count - 3, by: 4) {
			let alpha = Double(pixels[start + 3]) / 255
			guard alpha > 0.5 else { continue }
			opaque += 1

			let red = min(Double(pixels[start]) / 255 / alpha, 1)
			let green = min(Double(pixels[start + 1]) / 255 / alpha, 1)
			let blue = min(Double(pixels[start + 2]) / 255 / alpha, 1)
			let high = max(red, green, blue), low = min(red, green, blue)
			let spread = high - low
			// Black, white and gray have no color to give
			guard high > 0.15, spread / high > 0.2 else { continue }

			let sixth: Double
			if high == red {
				sixth = (green - blue) / spread
			} else if high == green {
				sixth = 2 + (blue - red) / spread
			} else {
				sixth = 4 + (red - green) / spread
			}
			let hue = (sixth / 6 + 1).truncatingRemainder(dividingBy: 1)
			let bin = min(Int(hue * Double(Self._bins)), Self._bins - 1)
			amounts[bin] += spread
			saturations[bin] += spread * spread / high
		}

		guard opaque > 0 else { return nil }
		_amounts = amounts.map { $0 / opaque }
		_saturations = saturations.map { $0 / opaque }
	}

	/// The color most of the icons share, with the next one in the far corner
	static func card(of icons: [IconColor]) -> Card? {
		guard !icons.isEmpty else { return nil }

		var amounts = [Double](repeating: 0, count: _bins)
		var saturations = amounts
		for (index, icon) in icons.enumerated() {
			let total = icon._amounts.reduce(0, +)
			guard total > 0.02 else { continue }
			// A small logo on white counts for less than a full icon, but it
			// counts. Icons at the top count a little more.
			let weight = min(total * 3, 1) / total * pow(0.92, Double(index))
			for bin in 0..<_bins {
				amounts[bin] += icon._amounts[bin] * weight
				saturations[bin] += icon._saturations[bin] * weight
			}
		}

		// Nothing but black and white
		guard amounts.reduce(0, +) > 0.12 else { return Card(tint: 0x50505C, base: 0x1A1A1F, glow: 0x30303A) }

		/// A color often sits across two slices
		let smooth = (0..<_bins).map { (bin: Int) -> Double in
			let sides = amounts[(bin + 1) % _bins] + amounts[(bin + _bins - 1) % _bins]
			return amounts[bin] + sides * 0.6
		}
		let first = smooth.indices.max { smooth[$0] < smooth[$1] }!
		let others = smooth.indices.filter { bin in
			let distance = abs(bin - first)
			return min(distance, _bins - distance) > 3
		}
		let next = others.max { smooth[$0] < smooth[$1] }!
		let second = smooth[next] > smooth[first] * 0.2 ? next : first

		func color(_ bin: Int, brightness: Double, strength: Double) -> UInt32 {
			var offset = 0.0, total = 0.0, saturation = 0.0
			for step in -1...1 {
				let index = (bin + step + _bins) % _bins
				offset += amounts[index] * Double(step)
				saturation += saturations[index]
				total += amounts[index]
			}
			if total > 0 {
				offset /= total
				saturation /= total
			}
			let hue: Double = (Double(bin) + 0.5 + offset) / Double(_bins)
			// Icons are bright, a card behind white text can't be
			let soft: Double = min(max(saturation * 0.72, 0.36), 0.62)
			return _rgb(hue: hue, saturation: soft * strength, brightness: brightness)
		}

		return Card(
			tint: color(first, brightness: 0.46, strength: 1),
			base: color(first, brightness: 0.155, strength: 0.82),
			glow: color(second, brightness: 0.32, strength: 1)
		)
	}

	private static func _rgb(hue: Double, saturation: Double, brightness: Double) -> UInt32 {
		func channel(_ shift: Double) -> UInt32 {
			let position = (shift + hue * 6).truncatingRemainder(dividingBy: 6)
			let amount = max(0, min(position, 4 - position, 1))
			return UInt32((brightness * (1 - saturation * amount) * 255).rounded())
		}
		return channel(5) << 16 | channel(3) << 8 | channel(1)
	}
}
