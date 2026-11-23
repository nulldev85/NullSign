//
//  CertificateSetupView.swift
//  NullSign
//

import SwiftUI
import NimbleViews

/// Walks through trusting NullSign's on-device certificate, once.
struct CertificateSetupView: View {
	@ObservedObject private var _setup = LocalCertificateSetup.shared
	@Environment(\.dismiss) private var dismiss
	@Environment(\.scenePhase) private var _scenePhase
	@State private var _error: String?

	var body: some View {
		NBNavigationView(.localized("One-Time Setup")) {
			List {
				Section {
					Text(.localized("NullSign installs apps through its own little server right on your iPhone, so nothing outside your phone is involved. iOS just needs to trust it once."))
						.foregroundStyle(NullSignStyle.muted)
				}
				.listRowBackground(NullSignStyle.groupedSurface)

				Section {
					_step(1, .localized("Install the profile"), .localized("Tap the button, then tap Allow when Safari asks to download a configuration profile."))
					Button {
						do { try _setup.installProfile() } catch { _error = error.localizedDescription }
					} label: {
						Label(.localized("Install Profile"), systemImage: "arrow.down.doc")
					}
					_step(2, .localized("Install it in Settings"), .localized("Open the Settings app, tap Profile Downloaded near the top, then Install."))
					_step(3, .localized("Turn on trust"), .localized("Settings › General › About › Certificate Trust Settings, then turn on NullSign Local Authority."))
				}
				.listRowBackground(NullSignStyle.groupedSurface)

				Section {
					LabeledContent(.localized("Status")) {
						Label(
							_setup.isTrusted ? String.localized("Trusted") : String.localized("Not trusted yet"),
							systemImage: _setup.isTrusted ? "checkmark.seal.fill" : "clock"
						)
						.foregroundStyle(_setup.isTrusted ? NullSignStyle.success : NullSignStyle.warning)
					}
				} footer: {
					Text(.localized("This checks again every time you come back to NullSign."))
				}
				.listRowBackground(NullSignStyle.groupedSurface)
			}
			.scrollContentBackground(.hidden)
			.nullSignPage()
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(_setup.isTrusted ? String.localized("Done") : String.localized("Later")) { dismiss() }
						.fontWeight(_setup.isTrusted ? .bold : .regular)
				}
			}
			.alert(String.localized("Certificate"), isPresented: Binding(get: { _error != nil }, set: { if !$0 { _error = nil } })) {
				Button(String.localized("OK"), role: .cancel) {}
			} message: {
				Text(_error ?? "")
			}
			.onAppear { _setup.refresh() }
			.onChange(of: _scenePhase) { phase in
				if phase == .active { _setup.refresh() }
			}
		}
	}

	private func _step(_ number: Int, _ title: String, _ detail: String) -> some View {
		HStack(alignment: .top, spacing: 12) {
			Text(verbatim: "\(number)")
				.font(.headline)
				.foregroundStyle(.white)
				.frame(width: 26, height: 26)
				.background(NullSignStyle.accent, in: Circle())
			VStack(alignment: .leading, spacing: 3) {
				Text(title).font(.headline)
				Text(detail).font(.subheadline).foregroundStyle(NullSignStyle.muted)
			}
		}
		.padding(.vertical, 2)
	}
}
