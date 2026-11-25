import SwiftUI

/// A charcoal overview using the same palette as Settings and live app counts.
struct NullSignOverviewBanner: View {
	let title: String
	let value: String
	let detail: String
	let systemImage: String
	var iconColor: Color? = nil
	@ScaledMetric(relativeTo: .largeTitle) private var metricSize: CGFloat = 50

	var body: some View {
		let accent = iconColor ?? NullSignStyle.categoryColor(for: systemImage)

		VStack(alignment: .leading, spacing: 14) {
			Text(title.uppercased())
				.font(.roundedUI(.caption, weight: .heavy))
				.tracking(0.8)
				.foregroundStyle(NullSignStyle.muted)

			HStack(alignment: .center, spacing: 16) {
				ZStack {
					Circle()
						.fill(
							RadialGradient(
								colors: [accent.opacity(0.24), accent.opacity(0)],
								center: .center,
								startRadius: 4,
								endRadius: 42
							)
						)
						.frame(width: 78, height: 78)
					RoundedRectangle(cornerRadius: 18, style: .continuous)
						.fill(accent.opacity(0.14))
						.frame(width: 58, height: 58)
						.overlay {
							RoundedRectangle(cornerRadius: 18, style: .continuous)
								.strokeBorder(accent.opacity(0.28), lineWidth: 1)
						}
					Image(systemName: systemImage)
						.font(.roundedUI(size: 30, weight: .bold))
						.foregroundStyle(accent)
				}
				.frame(width: 62, height: 62)
				.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 2) {
					Text(value)
						.font(.roundedUI(size: metricSize, weight: .heavy))
						.monospacedDigit()
						.contentTransition(.numericText())
						.lineLimit(1)
						.minimumScaleFactor(0.65)
					Text(detail)
						.font(.roundedUI(.subheadline, weight: .bold))
						.foregroundStyle(NullSignStyle.muted)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
		}
		.foregroundStyle(.white)
		.padding(.horizontal, 26)
		.padding(.top, 12)
		.padding(.bottom, 56)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(NullSignStyle.canvas)
		.overlay(alignment: .bottom) {
			// Show only the card's top edge and its complete rounded corners.
			// No filled wave extends beyond the outline into the overview.
			RoundedRectangle(cornerRadius: NullSignStyle.cardRadius, style: .continuous)
				.strokeBorder(
					LinearGradient(
						colors: [Color.white.opacity(0.14), Color.white.opacity(0.02)],
						startPoint: .top,
						endPoint: .bottom
					),
					lineWidth: 1
				)
				.frame(height: 52)
				.offset(y: 30)
				.clipped()
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
		.accessibilityElement(children: .combine)
	}
}
