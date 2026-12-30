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
	var palette: FolderPalette { get }
}

struct FolderPalette {
	let tint: Color
	let base: Color
	/// The far corner, a hint of another tab's color
	let glow: Color

	private init(_ tint: UInt32, _ base: UInt32, _ glow: UInt32) {
		self.tint = Self._color(tint)
		self.base = Self._color(base)
		self.glow = Self._color(glow)
	}

	private static func _color(_ hex: UInt32) -> Color {
		Color(
			red: Double(hex >> 16 & 0xFF) / 255,
			green: Double(hex >> 8 & 0xFF) / 255,
			blue: Double(hex & 0xFF) / 255
		)
	}

	static let plum = FolderPalette(0x6E3560, 0x26141F, 0x4A1A1C)
	static let ruby = FolderPalette(0x733237, 0x2A1416, 0x3B183C)
	static let purple = FolderPalette(0x5E3870, 0x241628, 0x1F2B59)
	static let blue = FolderPalette(0x374A87, 0x171D3A, 0x36204F)
	static let violet = FolderPalette(0x4C4080, 0x1D1934, 0x43203F)
	static let rose = FolderPalette(0x73323F, 0x2A1416, 0x3A1B40)
	static let navy = FolderPalette(0x354883, 0x161C35, 0x352046)
	static let forest = FolderPalette(0x2B6350, 0x12261F, 0x1B3252)
	static let amber = FolderPalette(0x754C2B, 0x2A1C13, 0x4A1C22)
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
struct FolderCardStyle {
	let index: Int
	let count: Int
	let palette: FolderPalette

	init<Tab: FolderTab>(tabs: [Tab], selection: Tab) {
		index = tabs.firstIndex(of: selection) ?? 0
		count = max(tabs.count, 1)
		palette = selection.palette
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
	@ViewBuilder let content: (Tab) -> Content
	@ViewBuilder let trailing: (Tab) -> Trailing

	var body: some View {
		// The saved tab can be one that isn't there this time
		let current = tabs.contains(selection) ? selection : tabs[0]

		VStack(spacing: 0) {
			FolderCardHeader(tabs: tabs, selection: $selection, needsAttention: needsAttention, trailing: trailing)
			// Both tabs are there for a moment while they swap
			ZStack(alignment: .top) {
				VStack(spacing: 0) { content(current) }
					.id(current)
					.transition(.opacity)
			}
			.padding(.horizontal, FolderCardMetrics.padding)
			.padding(.vertical, 6)
		}
		.background {
			let style = FolderCardStyle(tabs: tabs, selection: current)
			let shape = FolderTabShape(index: Double(style.index), count: style.count)
			FolderCardFill(style: style)
				.clipShape(shape)
				.overlay { shape.stroke(FolderCardFill.outline, lineWidth: 1) }
				.accessibilityHidden(true)
		}
	}
}

extension FolderCard where Trailing == EmptyView {
	init(
		tabs: [Tab],
		selection: Binding<Tab>,
		needsAttention: @escaping (Tab) -> Bool = { _ in false },
		@ViewBuilder content: @escaping (Tab) -> Content
	) {
		self.init(tabs: tabs, selection: selection, needsAttention: needsAttention, content: content) { _ in EmptyView() }
	}
}

// MARK: - Header
/// The tabs, then the open one's name, which is also a menu of all of them
struct FolderCardHeader<Tab: FolderTab, Trailing: View>: View {
	let tabs: [Tab]
	@Binding var selection: Tab
	var count: (Tab) -> Int? = { _ in nil }
	var needsAttention: (Tab) -> Bool = { _ in false }
	@ViewBuilder let trailing: (Tab) -> Trailing

	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	private var _current: Tab { tabs.contains(selection) ? selection : tabs[0] }

	private var _animatedSelection: Binding<Tab> {
		Binding(get: { _current }, set: { tab in
			guard tab != _current else { return }
			NBHaptic.tap()
			withAnimation(_reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.86)) {
				selection = tab
			}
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
				Button {
					_animatedSelection.wrappedValue = tab
				} label: {
					Image(systemName: tab.systemImage)
						.symbolVariant(isSelected ? .fill : .none)
						.font(.system(size: 20, weight: .semibold))
						.foregroundStyle(isSelected ? Color.white : NullSignStyle.faint)
						.overlay(alignment: .topTrailing) {
							if needsAttention(tab) {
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
				.accessibilityValue(needsAttention(tab) ? String.localized("Needs Attention") : "")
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
/// A card's color, or the part of it that a list row covers
struct FolderCardFill: View {
	static let outline = Color.white.opacity(0.14)

	let style: FolderCardStyle
	/// How much of the card is above and below this part
	var above: CGFloat = 0
	var below: CGFloat = 0

	var body: some View {
		GeometryReader { proxy in
			let width = proxy.size.width
			let height = max(proxy.size.height, 1)
			ZStack {
				style.palette.base
				RadialGradient(
					colors: [style.palette.glow, style.palette.glow.opacity(0)],
					center: UnitPoint(x: 1 - style.center, y: (height + below) / height),
					startRadius: 0,
					endRadius: width * 0.6
				)
				RadialGradient(
					colors: [style.palette.tint, style.palette.tint.opacity(0)],
					center: UnitPoint(x: style.center, y: (24 - above) / height),
					startRadius: 0,
					endRadius: width * 0.75
				)
			}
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

/// The sides of a card along one list row, and its bottom under the last one
private struct FolderCardSides: Shape {
	let isLast: Bool

	func path(in rect: CGRect) -> Path {
		var path = Path()
		path.move(to: CGPoint(x: rect.minX, y: rect.minY))
		if isLast {
			let radius = min(FolderCardMetrics.cornerRadius, rect.height)
			path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
			path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
			path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
		} else {
			path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
			path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
			path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
		}
		return path
	}
}

// MARK: - Lists
/// Where every row of a list sits on its card. The heights only place the
/// colors, so close is good enough.
struct FolderCardRows {
	struct Place {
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
		let shape = FolderTabShape(index: Double(style.index), count: style.count, isOpen: true)
		return padding(.bottom, 6)
			.listRowInsets(EdgeInsets(top: 0, leading: FolderCardMetrics.margin, bottom: 0, trailing: FolderCardMetrics.margin))
			.listRowSeparator(.hidden)
			.listRowBackground(
				FolderCardFill(style: style, below: rows.height)
					.clipShape(shape)
					.overlay {
						shape.stroke(FolderCardFill.outline, lineWidth: 1)
							.mask { Rectangle().padding(.horizontal, -1).padding(.top, -1) }
					}
					.padding(.horizontal, FolderCardMetrics.margin)
					.accessibilityHidden(true)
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
		let sides = FolderCardSides(isLast: place.isLast)
		return frame(maxWidth: .infinity, alignment: .leading)
			.padding(.vertical, padding)
			.overlay(alignment: .bottom) {
				if let dividerInset, !place.isLast { FolderCardDivider().padding(.leading, dividerInset) }
			}
			.padding(.bottom, place.isLast ? 6 : 0)
			.listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
			.listRowSeparator(.hidden)
			.listRowBackground(
				FolderCardFill(style: style, above: place.above, below: place.below)
					.clipShape(place.isLast ? AnyShape(sides) : AnyShape(Rectangle()))
					.overlay { sides.stroke(FolderCardFill.outline, lineWidth: 1) }
					.padding(.horizontal, FolderCardMetrics.margin)
					.accessibilityHidden(true)
			)
	}
}
