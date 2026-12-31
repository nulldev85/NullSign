//
//  FloatingAppIcon.swift
//  NullSign
//

import SwiftUI

/// An app's icon lying down as a thick tile, slowly rising and sinking over
/// its outline on the ground.
struct FloatingAppIcon: View {
	let icon: UIImage?
	let palette: AppPalette

	@Environment(\.accessibilityReduceMotion) private var _reducesMotion
	@Environment(\.scenePhase) private var _scenePhase
	@State private var _start = Date()

	private static let _side: CGFloat = 142
	private static let _thickness = 10
	private static let _canvas = CGSize(width: 200, height: 146)
	/// How far it rises, and how long up and back down takes
	private static let _rise: CGFloat = 13
	private static let _period: TimeInterval = 5.2

	private var _shape: RoundedRectangle {
		RoundedRectangle(cornerRadius: Image.appIconCornerRadius(Self._side), style: .continuous)
	}

	var body: some View {
		// Made here, so a frame only moves it and never draws it again
		let slab = _slab
		ZStack {
			_ground.offset(y: 26)
			TimelineView(.animation(paused: _reducesMotion || _scenePhase != .active)) { context in
				slab.offset(y: -_lift(at: context.date))
			}
		}
		.frame(width: Self._canvas.width, height: Self._canvas.height)
		.accessibilityHidden(true)
		.onAppear { _start = Date() }
	}

	/// Starts on the way up from its lowest point
	private func _lift(at date: Date) -> CGFloat {
		guard !_reducesMotion else { return Self._rise / 2 }
		let turn = date.timeIntervalSince(_start) / Self._period * 2 * .pi
		return Self._rise * CGFloat((1 - cos(turn)) / 2)
	}

	private var _ground: some View {
		ZStack {
			_shape.fill(.black.opacity(0.45))
			_shape.strokeBorder(palette.line.opacity(0.8), lineWidth: 1.5)
		}
		.frame(width: Self._side, height: Self._side)
		.modifier(LyingDown())
	}

	private var _slab: some View {
		ZStack {
			ForEach((1...Self._thickness).reversed(), id: \.self) { layer in
				_face
					.overlay(_shape.fill(.black.opacity(layer.isMultiple(of: 2) ? 0.42 : 0.3)))
					.modifier(LyingDown())
					.offset(y: CGFloat(layer))
			}
			_face
				.overlay(_shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
				.modifier(LyingDown())
		}
		.frame(width: Self._canvas.width, height: Self._canvas.height)
		.drawingGroup()
	}

	private var _face: some View {
		ZStack {
			if let icon {
				Image(uiImage: icon).resizable().scaledToFill()
			}
		}
		.frame(width: Self._side, height: Self._side)
		.background(Color(white: 0.16))
		.clipShape(_shape)
	}
}

private struct LyingDown: ViewModifier {
	func body(content: Content) -> some View {
		content
			.rotationEffect(.degrees(-21))
			.scaleEffect(x: 1, y: 0.62)
	}
}
