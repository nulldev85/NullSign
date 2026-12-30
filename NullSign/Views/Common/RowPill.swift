//
//  RowPill.swift
//  NullSign
//

import SwiftUI

struct RowPill: View {
	enum Style {
		case plain, prominent, quiet
		/// Sits on a colored card
		case onCard
	}

	let title: String
	var systemImage: String?
	var style = Style.plain

	private var _foreground: Color {
		switch style {
		case .plain: NullSignStyle.accent
		case .prominent, .onCard: .white
		case .quiet: .secondary
		}
	}

	private var _background: Color {
		switch style {
		case .plain, .quiet: Color(.quaternarySystemFill)
		case .prominent: NullSignStyle.accent
		case .onCard: .white.opacity(0.14)
		}
	}

	var body: some View {
		HStack(spacing: 4) {
			if let systemImage { Image(systemName: systemImage) }
			Text(title)
		}
		.font(.headline.bold())
		.lineLimit(1)
		.fixedSize()
		.frame(minWidth: style == .onCard ? 50 : nil)
		.foregroundStyle(_foreground)
		.padding(.horizontal, 14)
		.padding(.vertical, 6)
		.background(_background, in: Capsule())
		.contentShape(Capsule())
	}
}
