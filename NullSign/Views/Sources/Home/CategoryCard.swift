//
//  CategoryCard.swift
//  NullSign
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions

extension AppCategory {
	struct Palette {
		let tint: Color
		let base: Color
		/// The far corner, a hint of the next category's color
		let glow: Color
	}

	var title: String {
		switch self {
		case .social: .localized("Social")
		case .video: .localized("Video & Music")
		case .photo: .localized("Photo & Editing")
		case .games: .localized("Games")
		case .health: .localized("Health & Fitness")
		case .learning: .localized("Learning")
		case .tools: .localized("Tools")
		}
	}

	var systemImage: String {
		switch self {
		case .social: "person.2"
		case .video: "play.rectangle"
		case .photo: "camera"
		case .games: "gamecontroller"
		case .health: "heart"
		case .learning: "graduationcap"
		case .tools: "wrench.and.screwdriver"
		}
	}

	var palette: Palette {
		switch self {
		case .social: Palette(tint: _color(0x6E3560), base: _color(0x26141F), glow: _color(0x4A1A1C))
		case .video: Palette(tint: _color(0x733237), base: _color(0x2A1416), glow: _color(0x3B183C))
		case .photo: Palette(tint: _color(0x5E3870), base: _color(0x241628), glow: _color(0x1F2B59))
		case .games: Palette(tint: _color(0x374A87), base: _color(0x171D3A), glow: _color(0x36204F))
		case .health: Palette(tint: _color(0x4C4080), base: _color(0x1D1934), glow: _color(0x43203F))
		case .learning: Palette(tint: _color(0x73323F), base: _color(0x2A1416), glow: _color(0x3A1B40))
		case .tools: Palette(tint: _color(0x354883), base: _color(0x161C35), glow: _color(0x352046))
		}
	}

	private func _color(_ hex: UInt32) -> Color {
		Color(
			red: Double(hex >> 16 & 0xFF) / 255,
			green: Double(hex >> 8 & 0xFF) / 255,
			blue: Double(hex & 0xFF) / 255
		)
	}
}

// MARK: - Card
struct CategoryCard: View {
	static let tabHeight: CGFloat = 46

	let shelves: [AppShelf]
	@Binding var selection: AppCategory
	let onOpenCategory: (AppCategory) -> Void
	let onOpenApp: (AppShelf.Entry) -> Void

	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	/// The saved category can be one no source has anything for
	private var _index: Int { shelves.firstIndex { $0.category == selection } ?? 0 }

	private var _animatedSelection: Binding<AppCategory> {
		Binding(get: { shelves[_index].category }, set: { category in
			guard category != shelves[_index].category else { return }
			NBHaptic.tap()
			withAnimation(_reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.86)) {
				selection = category
			}
		})
	}

	var body: some View {
		let shelf = shelves[_index]

		VStack(spacing: 0) {
			_tabs
			_header(shelf)
				.padding(.horizontal, 16)
				.padding(.top, 14)
			// Both lists are there for a moment while they swap
			ZStack(alignment: .top) {
				VStack(spacing: 0) {
					ForEach(shelf.top) { entry in
						AppShelfRow(entry: entry, showsDivider: entry.id != shelf.top.last?.id) { onOpenApp(entry) }
					}
				}
				.id(shelf.category)
				.transition(.opacity)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 6)
		}
		.background { _background(shelf.category.palette) }
	}

	private var _tabs: some View {
		HStack(spacing: 0) {
			ForEach(shelves) { shelf in
				let isSelected = shelf.category == shelves[_index].category
				Button {
					_animatedSelection.wrappedValue = shelf.category
				} label: {
					Image(systemName: shelf.category.systemImage)
						.symbolVariant(isSelected ? .fill : .none)
						.font(.system(size: 20, weight: .semibold))
						.foregroundStyle(isSelected ? Color.white : NullSignStyle.faint)
						.frame(maxWidth: .infinity)
						.frame(height: Self.tabHeight)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(shelf.category.title)
				.accessibilityAddTraits(isSelected ? .isSelected : [])
			}
		}
	}

	private func _header(_ shelf: AppShelf) -> some View {
		HStack(spacing: 12) {
			Menu {
				Picker(.localized("Category"), selection: _animatedSelection) {
					ForEach(shelves) { shelf in
						Label(shelf.category.title, systemImage: shelf.category.systemImage).tag(shelf.category)
					}
				}
				.pickerStyle(.inline)
			} label: {
				HStack(spacing: 7) {
					Text(shelf.category.title)
						.font(.roundedUI(.title2, weight: .heavy))
						.foregroundStyle(.white)
						.lineLimit(1)
						.minimumScaleFactor(0.7)
					Image(systemName: "chevron.down")
						.font(.roundedUI(.subheadline, weight: .heavy))
						.foregroundStyle(.white.opacity(0.5))
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			Spacer(minLength: 0)

			Button {
				onOpenCategory(shelf.category)
			} label: {
				HStack(spacing: 5) {
					Text(verbatim: .localized("%@ Apps", arguments: shelf.count.formatted()))
						.font(.roundedUI(.body, weight: .medium))
						.monospacedDigit()
					Image(systemName: "chevron.right")
						.font(.roundedUI(.footnote, weight: .heavy))
				}
				.foregroundStyle(.white.opacity(0.62))
				.padding(.vertical, 6)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.fixedSize()
		}
	}

	private func _background(_ palette: AppCategory.Palette) -> some View {
		let shape = FolderTabShape(index: Double(_index), count: shelves.count, tabHeight: Self.tabHeight)
		let center = (CGFloat(_index) + 0.5) / CGFloat(shelves.count)

		return GeometryReader { proxy in
			ZStack {
				shape.fill(palette.base)
				shape.fill(RadialGradient(
					colors: [palette.glow, palette.glow.opacity(0)],
					center: UnitPoint(x: 1 - center, y: 1),
					startRadius: 0,
					endRadius: proxy.size.width * 0.6
				))
				shape.fill(RadialGradient(
					colors: [palette.tint, palette.tint.opacity(0)],
					center: UnitPoint(x: center, y: 0.07),
					startRadius: 0,
					endRadius: proxy.size.width * 0.75
				))
				shape.stroke(Color.white.opacity(0.14), lineWidth: 1)
			}
		}
		.accessibilityHidden(true)
	}
}

// MARK: - Shape
/// A card with one tab sticking out of its top edge, like a folder's
struct FolderTabShape: Shape {
	var index: Double
	let count: Int
	let tabHeight: CGFloat
	var cornerRadius: CGFloat = 26
	var tabRadius: CGFloat = 17
	var neckRadius: CGFloat = 10

	var animatableData: Double {
		get { index }
		set { index = newValue }
	}

	func path(in rect: CGRect) -> Path {
		let width = rect.width / CGFloat(max(count, 1))
		// A springy animation overshoots, the tab still can't leave the card
		let left = min(max(rect.minX + width * index, rect.minX), rect.maxX - width)
		let right = left + width
		let shelf = rect.minY + tabHeight
		let leftGap = left - rect.minX
		let rightGap = rect.maxX - right

		var path = Path()
		path.move(to: CGPoint(x: (left + right) / 2, y: rect.minY))
		path.addArc(tangent1End: CGPoint(x: right, y: rect.minY), tangent2End: CGPoint(x: right, y: shelf), radius: tabRadius)

		// At either end the tab's side runs straight down into the card's
		if rightGap > 0.5 {
			let neck = min(neckRadius, rightGap / 2)
			path.addArc(tangent1End: CGPoint(x: right, y: shelf), tangent2End: CGPoint(x: rect.maxX, y: shelf), radius: neck)
			path.addArc(tangent1End: CGPoint(x: rect.maxX, y: shelf), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: min(cornerRadius, rightGap - neck))
		}
		path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: cornerRadius)
		path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: shelf), radius: cornerRadius)
		if leftGap > 0.5 {
			let neck = min(neckRadius, leftGap / 2)
			path.addArc(tangent1End: CGPoint(x: rect.minX, y: shelf), tangent2End: CGPoint(x: left, y: shelf), radius: min(cornerRadius, leftGap - neck))
			path.addArc(tangent1End: CGPoint(x: left, y: shelf), tangent2End: CGPoint(x: left, y: rect.minY), radius: neck)
		}
		path.addArc(tangent1End: CGPoint(x: left, y: rect.minY), tangent2End: CGPoint(x: right, y: rect.minY), radius: tabRadius)
		path.closeSubpath()
		return path
	}
}

// MARK: - Row
struct AppShelfRow: View {
	let entry: AppShelf.Entry
	let showsDivider: Bool
	let onOpen: () -> Void

	private let _iconSize: CGFloat = 48

	var body: some View {
		HStack(spacing: 12) {
			Button(action: onOpen) {
				HStack(spacing: 12) {
					SourceRemoteIcon(
						url: entry.app.iconURL,
						relativeTo: entry.sourceURL,
						size: _iconSize,
						fallbackAssetName: SourceBundledIcon.assetName(forBundleIdentifier: entry.app.id)
					)
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.app.currentName)
							.font(.roundedUI(.body, weight: .semibold))
							.foregroundStyle(.white)
						Text(entry.subtitle)
							.font(.roundedUI(.subheadline))
							.foregroundStyle(.white.opacity(0.6))
					}
					.lineLimit(1)
					Spacer(minLength: 0)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(NullSignPressableStyle())

			DownloadButtonView(app: entry.app, source: entry.source, isOnCard: true)
				.layoutPriority(1)
		}
		.padding(.vertical, 8)
		.overlay(alignment: .bottom) {
			if showsDivider {
				Color.white.opacity(0.1)
					.frame(height: 0.5)
					.padding(.leading, _iconSize + 12)
			}
		}
		.contextMenu {
			SourceAppMenu(
				app: entry.app,
				repository: entry.source,
				sourceID: SourcesViewModel.shared.sourceID(for: entry.source)
			)
		}
	}
}
