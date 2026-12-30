//
//  AppearanceView.swift
//  NullSign
//
//  Created by samara on 7.05.2025.
//
import SwiftUI
import NimbleViews
import UIKit
// MARK: - View
struct AppearanceView: View {
	@AppStorage("Feather.storeCellAppearance")
	private var _storeCellAppearance: Int = 0
	private let _storeCellAppearanceMethods: [(name: String, desc: String)] = [
		(.localized("Standard"), .localized("Default style for the app, only includes subtitle.")),
		(.localized("Big Description"), .localized("Adds the localized description of the app."))
	]
	
	@AppStorage("com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck")
	private var _ignoreSolariumLinkedOnCheck: Bool = false


	@AppStorage("Feather.sourcesShowUpdatesAsTab")
	private var _sourcesShowUpdatesAsTab: Bool = false
	@AppStorage(SourceTabBarView.pinsKey) private var _pinsTabs = false

	@AppStorage("Feather.showSourcesUpdateBadge")
	private var _showSourcesUpdateBadge: Bool = true

	@AppStorage("Feather.shouldTintIcons")
	private var _shouldTintIcons: Bool = false

	@AppStorage("Feather.shouldChangeIconsBasedOffStyle")
	private var _shouldChangeIconsBasedOffStyle: Bool = false

	// MARK: Body
	var body: some View {
		NBList(.localized("Appearance")) {
			// NullSign is always dark and always NullSign blue, so there's no
			// light/dark or accent color choice here.
			if #available(iOS 18.0, *) {
				NBSection(.localized("Library")) {
					Toggle(.localized("Dynamic Icons"), isOn: $_shouldChangeIconsBasedOffStyle)
						.settingsAnchor(.localized("Dynamic Icons"))
					if #available(iOS 18.2, *) {
						Toggle(.localized("Tinted Icons"), isOn: $_shouldTintIcons)
							.settingsAnchor(.localized("Tinted Icons"))
					}
				}
			}

			NBSection(.localized("Sources")) {

				Picker(.localized("Store Cell Appearance"), selection: $_storeCellAppearance) {
					ForEach(0..<_storeCellAppearanceMethods.count, id: \.self) { index in
						let method = _storeCellAppearanceMethods[index]
						NBTitleWithSubtitleView(
							title: method.name,
							subtitle: method.desc
						)
						.tag(index)
					}
				}
				.labelsHidden()
				.pickerStyle(.inline)
				Toggle(.localized("Show Updates as Tab"), isOn: $_sourcesShowUpdatesAsTab)
					.settingsAnchor(.localized("Show Updates as Tab"))
				if _sourcesShowUpdatesAsTab {
					Toggle(.localized("Keep Updates Tab on Top"), isOn: $_pinsTabs)
						.settingsAnchor(.localized("Keep Updates Tab on Top"))
				}
				Toggle(.localized("Update Count Badge"), isOn: $_showSourcesUpdateBadge)
					.settingsAnchor(.localized("Update Count Badge"))
			} footer: {
				Text(.localized("What the Apps tab opens to is in Settings › Sources. The update count badge shows the number of available app updates on the Signer tab."))
			}
			
			Section {
				NavigationLink(destination: MenuActionsView()) {
					HStack(spacing: 8) {
						Text(.localized("Menu Items"))
						NewTag(.appearance)
					}
				}
				.settingsAnchor(.localized("Menu Items"))
			} footer: {
				Text(.localized("Choose which extra items show when you hold an app or tweak."))
			}

			if #available(iOS 19.0, *) {
				NBSection(.localized("Experiments")) {
					Toggle(.localized("Enable Liquid Glass"), isOn: $_ignoreSolariumLinkedOnCheck)
						.settingsAnchor(.localized("Enable Liquid Glass"))
				} footer: {
					Text(.localized("This enables liquid glass for this app, this requires a restart of the app to take effect."))
				}
			}
		}
		.onChange(of: _ignoreSolariumLinkedOnCheck) { _ in
			UIApplication.shared.suspendAndReopen()
		}
	}
}
