//
//  FolderCard.swift
//  NullSign
//

import SwiftUI
import NimbleViews
import NimbleExtensions

// MARK: - Tabs
/// One tab of a folder card
protocol FolderTab: Hashable {
	var title: String { get }
	var systemImage: String { get }
}

/// What a card is colored with, see `IconColors`.
/// Plain numbers, so comparing two is free and they can name a cached picture
struct FolderPalette: Equatable {
	let tint: UInt32
	fileprivate let _base: UInt32
	/// The far corner, the next color its icons have
	let glow: UInt32

	init(_ card: IconColor.Card) {
		tint = card.tint
		_base = card.base
		glow = card.glow
	}

	/// NullSign's own icon, for empty cards and until the icons of others are there
	static let brand = FolderPalette(.init(tint: 0x2D5A75, base: 0x132028, glow: 0x1F3F52))

	var base: Color { Color(uiColor: Self.color(_base)) }

	static func color(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
		UIColor(
			red: CGFloat(hex >> 16 & 0xFF) / 255,
			green: CGFloat(hex >> 8 & 0xFF) / 255,
			blue: CGFloat(hex & 0xFF) / 255,
			alpha: alpha
		)
	}
}

enum FolderCardMetrics {
	static let tabHeight: CGFloat = 46
	/// Between the card and the edge of the page
	static let margin: CGFloat = 16
	/// Between the card's edge and what's on it
	static let padding: CGFloat = 16
	static let cornerRadius: CGFloat = 26
}

/// Where the open tab is and what color it gives the card
struct FolderCardStyle: Equatable {
	let index: Int
	let count: Int
	let palette: FolderPalette

	init<Tab: FolderTab>(tabs: [Tab], selection: Tab, palette: FolderPalette) {
		index = tabs.firstIndex(of: selection) ?? 0
		count = max(tabs.count, 1)
		self.palette = palette
	}

	/// A card without tabs, lit from its top left corner
	init(palette: FolderPalette) {
		index = 0
		count = 4
		self.palette = palette
	}

	var center: CGFloat { (CGFloat(index) + 0.5) / CGFloat(count) }
}

// MARK: - Card
/// A card with a row of tabs along its top edge. For a `List`, which needs its
/// own rows, use `folderCardHeader` and `folderCardRow`.
struct FolderCard<Tab: FolderTab, Trailing: View, Content: View>: View {
	let tabs: [Tab]
	@Binding var selection: Tab
	var needsAttention: (Tab) -> Bool = { _ in false }
	/// The app icons on a tab, which color the card
	var icons: (Tab) -> [CardIcon] = { _ in [] }
	@ViewBuilder let content: (Tab) -> Content
	@ViewBuilder let trailing: (Tab) -> Trailing

	@ObservedObject private var _colors = IconColors.shared

	var body: some View {
		// The saved tab can be one that isn't there this time
		let current = tabs.contains(selection) ? selection : tabs[0]

		VStack(spacing: 0) {
			FolderCardHeader(tabs: tabs, selection: $selection, needsAttention: needsAttention, animation: .easeOut(duration: 0.2), trailing: trailing)
			// Both tabs are there for a moment while they swap
			ZStack(alignment: .top) {
				VStack(spacing: 0) { content(current) }
					.id(current)
					.transition(.opacity)
			}
			.padding(.horizontal, FolderCardMetrics.padding)
			.padding(.vertical, 6)
		}
		.background { FolderCardTop(style: FolderCardStyle(tabs: tabs, selection: current, palette: _colors.palette(for: icons(current)))) }
		.loadsIconColors(tabs.map(icons))
	}
}

extension FolderCard where Trailing == EmptyView {
	init(
		tabs: [Tab],
		selection: Binding<Tab>,
		needsAttention: @escaping (Tab) -> Bool = { _ in false },
		icons: @escaping (Tab) -> [CardIcon] = { _ in [] },
		@ViewBuilder content: @escaping (Tab) -> Content
	) {
		self.init(tabs: tabs, selection: selection, needsAttention: needsAttention, icons: icons, content: content) { _ in EmptyView() }
	}
}

// MARK: - Header
/// The tabs, then the open one's name, which is also a menu of all of them.
/// The card always slides its own tab, `animation` is for what's under it.
struct FolderCardHeader<Tab: FolderTab, Trailing: View>: View {
	let tabs: [Tab]
	@Binding var selection: Tab
	var count: (Tab) -> Int? = { _ in nil }
	var needsAttention: (Tab) -> Bool = { _ in false }
	/// Lists go without: they would animate every row they add and remove
	var animation: Animation?
	@ViewBuilder let trailing: (Tab) -> Trailing

	private var _current: Tab { tabs.contains(selection) ? selection : tabs[0] }

	private var _animatedSelection: Binding<Tab> {
		Binding(get: { _current }, set: { tab in
			guard tab != _current else { return }
			NBHaptic.tap()
			withAnimation(animation) { selection = tab }
		})
	}

	var body: some View {
		VStack(spacing: 0) {
			_tabs
			HStack(spacing: 12) {
				_menu
				Spacer(minLength: 0)
				trailing(_current)
			}
			.padding(.horizontal, FolderCardMetrics.padding)
			.padding(.top, 14)
		}
	}

	private var _tabs: some View {
		HStack(spacing: 0) {
			ForEach(tabs, id: \.self) { tab in
				let isSelected = tab == _current
				let isFlagged = needsAttention(tab)
				Button {
					_animatedSelection.wrappedValue = tab
				} label: {
					Image(systemName: tab.systemImage)
						.symbolVariant(isSelected ? .fill : .none)
						.font(.system(size: 20, weight: .semibold))
						.foregroundStyle(isSelected ? Color.white : NullSignStyle.faint)
						.overlay(alignment: .topTrailing) {
							if isFlagged {
								Circle()
									.fill(NullSignStyle.warning)
									.frame(width: 8, height: 8)
									.offset(x: 7, y: -3)
							}
						}
						.frame(maxWidth: .infinity)
						.frame(height: FolderCardMetrics.tabHeight)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(tab.title)
				.accessibilityValue(isFlagged ? String.localized("Needs Attention") : "")
				.accessibilityAddTraits(isSelected ? .isSelected : [])
			}
		}
	}

	private var _menu: some View {
		Menu {
			Picker(.localized("Category"), selection: _animatedSelection) {
				ForEach(tabs, id: \.self) { tab in
					Label(count(tab).map { "\(tab.title) (\($0.formatted()))" } ?? tab.title, systemImage: tab.systemImage).tag(tab)
				}
			}
			.pickerStyle(.inline)
		} label: {
			HStack(spacing: 7) {
				Text(_current.title)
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
	}
}

/// The quiet text across from a card's title
struct FolderCardDetail: View {
	let text: String

	var body: some View {
		Text(verbatim: text)
			.font(.roundedUI(.body, weight: .medium))
			.monospacedDigit()
			.foregroundStyle(.white.opacity(0.62))
			.lineLimit(1)
			.fixedSize()
	}
}

struct FolderCardDivider: View {
	var body: some View {
		Color.white.opacity(0.1).frame(height: 0.5)
	}
}

/// The see-through pill for actions on a card
struct FolderCardButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		PillBody(configuration: configuration)
	}

	struct PillBody: View {
		let configuration: ButtonStyleConfiguration
		@Environment(\.isEnabled) private var isEnabled

		var body: some View {
			configuration.label
				.font(.roundedUI(size: 15, weight: .bold))
				.foregroundStyle(.white)
				.lineLimit(1)
				.fixedSize()
				.frame(minWidth: 50)
				.padding(.horizontal, 14)
				.frame(minHeight: 34)
				.background(Color.white.opacity(configuration.isPressed ? 0.24 : 0.14), in: Capsule())
				.opacity(isEnabled ? 1 : 0.4)
				.frame(minHeight: 44)
				.contentShape(Rectangle())
		}
	}
}

// MARK: - Fill
/// The two soft lights on a card. A gradient this size is slow to draw over and
/// over, and in a list every row needs a piece of it, so each is drawn once and
/// shown as a picture from then on.
@MainActor
private enum FolderCardLight {
	case tint, glow

	private static let _cache = NSCache<NSString, UIImage>()
	/// Smooth enough to stretch to any width
	private static let _width: CGFloat = 240

	private var _radius: CGFloat { self == .tint ? 0.75 : 0.6 }
	/// How far below its top edge a light starts. Everything is relative to the card's width.
	private var _center: CGFloat { self == .tint ? 0.065 : 0.6 }

	/// The picture's height
	var ratio: CGFloat { self == .tint ? 0.815 : 0.6 }

	func key(_ style: FolderCardStyle) -> String {
		"\(self)-\(self == .tint ? style.palette.tint : style.palette.glow)-\(style.index)-\(style.count)"
	}

	func image(_ style: FolderCardStyle) -> UIImage {
		let key = self.key(style) as NSString
		if let image = Self._cache.object(forKey: key) { return image }

		let hex = self == .tint ? style.palette.tint : style.palette.glow
		let width = Self._width
		let center = CGPoint(x: width * (self == .tint ? style.center : 1 - style.center), y: width * _center)
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.opaque = false
		let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: width * ratio), format: format).image { context in
			let colors = [FolderPalette.color(hex).cgColor, FolderPalette.color(hex, alpha: 0).cgColor] as CFArray
			guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) else { return }
			context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: width * _radius, options: [])
		}
		Self._cache.setObject(image, forKey: key)
		return image
	}
}

/// As wide as it can be, and as tall as that makes it
private struct FolderCardLightLayout: Layout {
	let ratio: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let width = proposal.replacingUnspecifiedDimensions().width
		return CGSize(width: width, height: width * ratio)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.forEach { $0.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
	}
}

/// A card's color, or the part of it that a list row covers
struct FolderCardFill: View {
	static let outline = Color.white.opacity(0.14)

	let style: FolderCardStyle
	/// How much of the card is above and below this part
	var above: CGFloat = 0
	var below: CGFloat = 0

	/// No light gets further than this on the widest screen
	private static let _reach: CGFloat = 900

	var body: some View {
		style.palette.base
			.overlay(alignment: .bottom) {
				if below < Self._reach { _light(.glow).offset(y: below) }
			}
			.overlay(alignment: .top) {
				if above < Self._reach { _light(.tint).offset(y: -above) }
			}
			.clipped()
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}

	private func _light(_ light: FolderCardLight) -> some View {
		FolderCardLightLayout(ratio: light.ratio) {
			Image(uiImage: light.image(style)).resizable()
		}
		.id(light.key(style))
		.transition(.opacity)
	}
}

/// The part of a card with the tab, or all of it when nothing continues it
private struct FolderCardTop: View {
	let style: FolderCardStyle
	var isOpen = false
	var below: CGFloat = 0

	/// Only the outline follows this, so sliding the tab redraws nothing else
	@State private var _position: Double
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	init(style: FolderCardStyle, isOpen: Bool = false, below: CGFloat = 0) {
		self.style = style
		self.isOpen = isOpen
		self.below = below
		__position = State(initialValue: Double(style.index))
	}

	var body: some View {
		let shape = FolderTabShape(index: _position, count: style.count, isOpen: isOpen)
		FolderCardFill(style: style, below: below)
			// In a list the rows change color without it, so this does too
			.animation(isOpen ? nil : .easeOut(duration: 0.25), value: style.palette)
			.clipShape(shape)
			.overlay {
				shape.stroke(FolderCardFill.outline, lineWidth: 1)
					.mask { Rectangle().padding(.horizontal, -1).padding(.top, -1).padding(.bottom, isOpen ? 0 : -1) }
			}
			.allowsHitTesting(false)
			.accessibilityHidden(true)
			.onChange(of: style.index) { index in
				withAnimation(_reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) { _position = Double(index) }
			}
	}
}

/// The part of a card behind one list row
private struct FolderCardMiddle: View {
	let style: FolderCardStyle
	let place: FolderCardRows.Place

	var body: some View {
		let fill = FolderCardFill(style: style, above: place.above, below: place.below)
		if place.isLast {
			fill
				.clipShape(FolderCardBottomShape())
				.overlay { FolderCardBottomShape().stroke(FolderCardFill.outline, lineWidth: 1) }
		} else {
			// Most rows are this one, so it's only flat rectangles
			fill
				.overlay(alignment: .leading) { FolderCardFill.outline.frame(width: 1).offset(x: -0.5) }
				.overlay(alignment: .trailing) { FolderCardFill.outline.frame(width: 1).offset(x: 0.5) }
		}
	}
}

// MARK: - Shapes
/// A card with one tab sticking out of its top edge, like a folder's
struct FolderTabShape: Shape {
	var index: Double
	let count: Int
	/// Leaves out the bottom edge, for when list rows continue the card
	var isOpen = false
	var tabHeight: CGFloat = FolderCardMetrics.tabHeight
	var cornerRadius: CGFloat = FolderCardMetrics.cornerRadius
	var tabRadius: CGFloat = 17
	var neckRadius: CGFloat = 10

	var animatableData: Double {
		get { index }
		set { index = newValue }
	}

	func path(in frame: CGRect) -> Path {
		var rect = frame
		if isOpen { rect.size.height += cornerRadius * 2 }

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

/// The sides and bottom of a card, without a line along the top
private struct FolderCardBottomShape: Shape {
	func path(in rect: CGRect) -> Path {
		let radius = min(FolderCardMetrics.cornerRadius, rect.height)
		var path = Path()
		path.move(to: CGPoint(x: rect.minX, y: rect.minY))
		path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
		path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
		path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
		return path
	}
}

// MARK: - Colors
extension View {
	/// The look of a folder card, for one without tabs
	func folderCardSurface(_ palette: FolderPalette) -> some View {
		let shape = RoundedRectangle(cornerRadius: FolderCardMetrics.cornerRadius, style: .continuous)
		return background {
			FolderCardFill(style: FolderCardStyle(palette: palette))
				.animation(.easeOut(duration: 0.25), value: palette)
				.clipShape(shape)
				.overlay { shape.stroke(FolderCardFill.outline, lineWidth: 1) }
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
	}

	/// Reads the icons of every tab of a card ahead of time, one group per tab
	func loadsIconColors(_ groups: [[CardIcon]]) -> some View {
		task(id: groups.map { $0.prefix(IconColors.limit).map(\.key) }) { await IconColors.shared.load(groups) }
	}
}

// MARK: - Lists
/// Where every row of a list sits on its card. The heights only place the
/// colors, so close is good enough.
struct FolderCardRows {
	struct Place: Equatable {
		let above: CGFloat
		let below: CGFloat
		let isLast: Bool
	}

	static let headerHeight: CGFloat = 100

	private let _tops: [CGFloat]
	private let _total: CGFloat

	init(heights: [CGFloat]) {
		var top = Self.headerHeight
		var tops: [CGFloat] = []
		tops.reserveCapacity(heights.count + 1)
		for height in heights {
			tops.append(top)
			top += height
		}
		tops.append(top)
		_tops = tops
		_total = top
	}

	/// What the header has below it
	var height: CGFloat { _total - Self.headerHeight }

	subscript(index: Int) -> Place {
		let last = _tops.count - 2
		// Rows on their way out can still ask
		guard index >= 0, index <= last else { return Place(above: _total, below: 0, isLast: false) }
		return Place(above: _tops[index], below: _total - _tops[index + 1], isLast: index == last)
	}
}

extension View {
	/// The first row of a card in a `List`, around a `FolderCardHeader`
	func folderCardHeader(_ style: FolderCardStyle, rows: FolderCardRows) -> some View {
		padding(.bottom, 6)
			.listRowInsets(EdgeInsets(top: 0, leading: FolderCardMetrics.margin, bottom: 0, trailing: FolderCardMetrics.margin))
			.listRowSeparator(.hidden)
			.listRowBackground(
				FolderCardTop(style: style, isOpen: true, below: rows.height)
					.padding(.horizontal, FolderCardMetrics.margin)
			)
	}

	/// Any other row. The card is behind the row and not a part of it, so it
	/// stays whole next to the list's own selection circles and drag handles.
	func folderCardRow(
		_ style: FolderCardStyle,
		at place: FolderCardRows.Place,
		padding: CGFloat = 8,
		dividerInset: CGFloat? = nil
	) -> some View {
		let inset = FolderCardMetrics.margin + FolderCardMetrics.padding
		return frame(maxWidth: .infinity, alignment: .leading)
			.padding(.vertical, padding)
			.overlay(alignment: .bottom) {
				if let dividerInset, !place.isLast { FolderCardDivider().padding(.leading, dividerInset) }
			}
			.padding(.bottom, place.isLast ? 6 : 0)
			.listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
			.listRowSeparator(.hidden)
			.listRowBackground(
				FolderCardMiddle(style: style, place: place)
					.padding(.horizontal, FolderCardMetrics.margin)
			)
	}
}
