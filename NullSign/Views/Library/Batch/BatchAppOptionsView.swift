//
//  BatchAppOptionsView.swift
//  NullSign
//

import SwiftUI
import NimbleViews
import NimbleExtensions

/// Certificate and properties are set once for the whole batch
struct BatchAppOptionsView: View {
	let app: AppInfoPresentable
	let identifierSuggestion: String?
	@Binding var options: Options
	@Binding var appIcon: UIImage?
	let certificate: CertificatePair?
	let onReset: () -> Void

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 12) {
				SigningCard(
					app: app,
					options: $options,
					appIcon: $appIcon,
					certificate: certificate,
					identifierSuggestion: identifierSuggestion
				)

				Text(.localized("The certificate and properties are set once for the whole batch."))
					.font(.roundedUI(.footnote))
					.foregroundStyle(NullSignStyle.faint)
					.padding(.horizontal, FolderCardMetrics.padding)
			}
			.frame(maxWidth: 700)
			.frame(maxWidth: .infinity)
			.padding(.horizontal, FolderCardMetrics.margin)
			.padding(.vertical, 12)
		}
		.nullSignPage()
		.navigationTitle(app.name ?? .localized("Unknown"))
		.toolbar {
			NBToolbarButton(
				.localized("Reset"),
				style: .text,
				placement: .topBarTrailing,
				action: onReset
			)
		}
	}
}
