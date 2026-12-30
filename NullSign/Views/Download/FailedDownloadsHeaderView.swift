//
//  FailedDownloadsHeaderView.swift
//  NullSign
//

import SwiftUI

/// Failed downloads, above the tabs in header mode, so they can be retried.
struct FailedDownloadsHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager

	var body: some View {
		let failed = downloadManager.failedDownloads

		VStack(spacing: 4) {
			HStack {
				Text(.localized("Failed"))
					.font(.caption.weight(.semibold))
					.foregroundColor(.secondary)

				Spacer()

				Button(.localized("Clear")) {
					downloadManager.dismissRecent(failed)
				}
				.font(.caption.weight(.semibold))
				.tint(NullSignStyle.accent)
				.buttonStyle(.borderless)

				Button(.localized("Show All")) { DownloadsNavigator.shared.open() }
					.font(.caption.weight(.semibold))
					.buttonStyle(.borderless)
					.padding(.leading, 10)
			}
			.padding(.horizontal, 12)

			ForEach(failed) { record in
				DownloadRecordRow(record: record)
			}
		}
		.padding(.vertical, 10)
		.background(NullSignStyle.groupedSurface)
		.clipShape(RoundedRectangle(cornerRadius: 12))
		.padding(.horizontal)
		.padding(.top, 6)
		.animation(.spring(response: 0.3, dampingFraction: 0.8), value: failed.map(\.id))
	}
}
