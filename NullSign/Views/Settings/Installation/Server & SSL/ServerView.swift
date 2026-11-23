//
//  ServerView.swift
//  NullSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// NullSign installs through its own server on this device, with a
/// certificate it made here. The only setup is trusting that certificate once.
struct ServerView: View {
	@Environment(\.scenePhase) private var _scenePhase
	@AppStorage(AppInstaller.detectsRejectionKey) private var _detectsRejection: Bool = true
	@ObservedObject private var _setup = LocalCertificateSetup.shared

	// MARK: Body
	var body: some View {
		Group {
			Section {
				LabeledContent(.localized("Certificate")) {
					Text(_setup.isTrusted ? String.localized("Trusted") : String.localized("Not Trusted"))
						.foregroundStyle(_setup.isTrusted ? NullSignStyle.success : NullSignStyle.warning)
				}
				Button(String.localized("Set Up Certificate"), systemImage: "lock.shield") {
					_setup.isPresented = true
				}
			} footer: {
				Text(.localized("Apps install through NullSign's own server on this iPhone, with a certificate made right here. Nothing outside your phone is involved. iOS only needs to trust it once."))
			}
			.listRowBackground(NullSignStyle.groupedSurface)

			Section {
				Toggle(.localized("Detect Failed Installs"), systemImage: "exclamationmark.shield", isOn: $_detectsRejection)
			} footer: {
				Text(.localized("Shows an error when iOS rejects an app, like an update signed with a different certificate. Turn it off if installs that worked show as failed."))
			}
			.listRowBackground(NullSignStyle.groupedSurface)
		}
		.onAppear { _setup.refresh() }
		.onChange(of: _scenePhase) { phase in
			if phase == .active { _setup.refresh() }
		}
	}
}
