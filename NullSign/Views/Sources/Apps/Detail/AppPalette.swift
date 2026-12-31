//
//  AppPalette.swift
//  NullSign
//

import SwiftUI
import UIKit

/// The colors of an app's page, taken from its icon.
struct AppPalette: Equatable {
	private let hue: Double
	/// 0 for black, white and gray icons, whose page stays gray
	private let saturation: Double

	static let neutral = AppPalette(hue: 0, saturation: 0)

	static let page = Color(white: 0.035)
	static let cornerRadius: CGFloat = 22

	private var _isGray: Bool { saturation == 0 }

	private func _color(_ saturation: Double, _ brightness: Double, gray: Double) -> Color {
		_isGray ? Color(white: gray) : Color(hue: hue, saturation: saturation, brightness: brightness)
	}

	/// Behind the icon at the top of the page
	var glow: Color { _color(min(max(saturation, 0.55), 0.8), 0.54, gray: 0.21) }
	/// Washes over the cards
	var wash: Color { _color(min(max(saturation, 0.5), 0.75), 0.5, gray: 0.3) }
	var tile: Color { _color(min(max(saturation, 0.55), 0.8), 0.48, gray: 0.24) }
	var button: Color { _color(min(max(saturation, 0.6), 0.85), 0.58, gray: 0.26) }
	/// Small symbols, and the outline under the icon
	var line: Color { _color(0.42, 0.9, gray: 0.68) }

	// MARK: Reading an icon

	/// The strongest color of the icon, not the average: that would turn a red
	/// mark on white pink, and a rainbow gray.
	static func read(from image: UIImage) -> AppPalette {
		let side = 40
		var pixels = [UInt8](repeating: 0, count: side * side * 4)
		let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
			guard
				let icon = image.cgImage,
				let context = CGContext(
					data: bytes.baseAddress, width: side, height: side,
					bitsPerComponent: 8, bytesPerRow: side * 4,
					space: CGColorSpaceCreateDeviceRGB(),
					bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
				)
			else { return false }
			context.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
			return true
		}
		return drawn ? read(from: pixels) : .neutral
	}

	/// Red, green, blue and alpha, a byte each
	static func read(from pixels: [UInt8]) -> AppPalette {
		let bins = 36
		var weights = [Double](repeating: 0, count: bins)
		var saturations = weights, x = weights, y = weights
		var opaque = 0, colored = 0

		for index in stride(from: 0, to: pixels.count - 3, by: 4) where pixels[index + 3] > 127 {
			opaque += 1
			let red = Double(pixels[index]) / 255, green = Double(pixels[index + 1]) / 255, blue = Double(pixels[index + 2]) / 255
			let high = max(red, green, blue), low = min(red, green, blue), range = high - low
			guard high > 0.2, range / high > 0.25 else { continue }
			colored += 1

			let sector: Double
			if high == red {
				sector = (green - blue) / range + (green < blue ? 6 : 0)
			} else if high == green {
				sector = (blue - red) / range + 2
			} else {
				sector = (red - green) / range + 4
			}
			let hue = sector / 6, weight = range
			let bin = min(Int(hue * Double(bins)), bins - 1)
			weights[bin] += weight
			saturations[bin] += weight * range / high
			x[bin] += weight * cos(hue * 2 * .pi)
			y[bin] += weight * sin(hue * 2 * .pi)
		}

		// A few stray pixels of color do not make an icon colorful
		guard opaque > 0, Double(colored) / Double(opaque) > 0.04 else { return .neutral }

		func around(_ bin: Int, _ values: [Double]) -> Double {
			(-1...1).reduce(0) { $0 + values[(bin + $1 + bins) % bins] }
		}
		let best = (0..<bins).max { around($0, weights) < around($1, weights) } ?? 0
		let weight = around(best, weights)
		guard weight > 0 else { return .neutral }
		let angle = atan2(around(best, y), around(best, x)) / (2 * .pi)
		return AppPalette(hue: angle < 0 ? angle + 1 : angle, saturation: around(best, saturations) / weight)
	}
}

// MARK: - Cards

private struct AppPageCard: ViewModifier {
	let palette: AppPalette
	let strength: Double

	func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: AppPalette.cornerRadius, style: .continuous)
		content
			.background {
				ZStack {
					shape.fill(Color(white: 0.085))
					shape.fill(LinearGradient(
						colors: [Color.white.opacity(0.07 * strength), palette.wash.opacity(0.5 * strength)],
						startPoint: .topLeading,
						endPoint: .bottomTrailing
					))
				}
			}
			.overlay {
				shape.strokeBorder(
					LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
					lineWidth: 1
				)
			}
	}
}

/// Rounded squares turning as they shrink, in the corner of the version card.
struct TwistedLines: View {
	let color: Color

	var body: some View {
		Canvas { context, size in
			let count = 16
			for line in 0..<count {
				let step = CGFloat(line) / CGFloat(count - 1)
				let side = size.width * (0.8 - 0.3 * step)
				let square = Path(
					roundedRect: CGRect(x: -side / 2, y: -side / 2, width: side, height: side),
					cornerRadius: side * 0.24,
					style: .continuous
				)
				let turned = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
					.rotated(by: (16 + 52 * step) * .pi / 180)
				context.stroke(square.applying(turned), with: .color(color.opacity(0.5 - 0.2 * step)), lineWidth: 0.7)
			}
		}
	}
}

extension View {
	func appPageCard(_ palette: AppPalette, strength: Double = 0.4) -> some View {
		modifier(AppPageCard(palette: palette, strength: strength))
	}
}
