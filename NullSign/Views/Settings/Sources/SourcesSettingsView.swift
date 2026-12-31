//
//  SourcesSettingsView.swift
//  NullSign
//

import SwiftUI
import UIKit
import CoreData
import NimbleViews

struct SourcesSettingsView: View {
	@AppStorage(SourceCache.enabledKey) private var _cacheEnabled = true
	@AppStorage(SourceCache.refreshKey) private var _refresh = SourceCache.Refresh.halfHour.rawValue

	@ObservedObject private var _collections = SourceCollections.shared
	@AppStorage("NullSign.sourcesShowAppCount") private var _showsAppCount = true
	@AppStorage(AppUpdateChecker.newestKey) private var _updateToNewest = false
	@AppStorage("NullSign.libraryShowsUpdates") private var _libraryShowsUpdates = true
	@AppStorage(AppUpdateChecker.singleSourceKey) private var _singleSourceDirectly = true
	@AppStorage(AppUpdateChecker.groupKey) private var _groupsByApp = true
	@AppStorage(AppUpdateChecker.updateAllKey) private var _showsUpdateAll = true
	@AppStorage(AppUpdateChecker.launchCheckKey) private var _checksOnLaunch = true
	@AppStorage(UpdateNotifier.enabledKey) private var _notifyForUpdates = false
	@ObservedObject private var _updateNotifier = UpdateNotifier.shared
	@Environment(\.scenePhase) private var _scenePhase

	@State private var _cacheSize: Int64 = 0

	@FetchRequest(entity: AltSource.entity(), sortDescriptors: []) private var _sources: FetchedResults<AltSource>

	var body: some View {
		NBList(.localized("Sources")) {
			Section {
				NavigationLink {
					SourcesView(isInSettings: true)
				} label: {
					LabeledContent(String.localized("Repositories"), value: "\(_sources.count)")
				}
				.settingsAnchor(.localized("Repositories"))
			}

			NBSection(.localized("Display")) {
				SourcesLayoutPicker()
					.settingsAnchor(.localized("Layout"))
				SourcesHomePicker()
					.settingsAnchor(.localized("Default View"))
				NavigationLink {
					HiddenAppsView()
				} label: {
					LabeledContent {
						Text(verbatim: "\(_collections.hiddenApps.count)")
					} label: {
						HStack(spacing: 8) {
							Text(.localized("Hidden Apps"))
							NewTag(setting: "hiddenApps")
						}
					}
				}
				.settingsAnchor(.localized("Hidden Apps"))
				Toggle(.localized("Show App Counts"), isOn: $_showsAppCount)
					.settingsAnchor(.localized("Show App Counts"))
			} footer: {
				Text(.localized("Default View is what the Apps tab opens to."))
			}

			NBSection(.localized("Network")) {
				NavigationLink(.localized("User-Agent")) {
					UserAgentView()
				}
				.settingsAnchor(.localized("User-Agent"))
				NavigationLink {
					GitHubTokensView()
				} label: {
					HStack(spacing: 8) {
						Text(.localized("GitHub Tokens"))
						NewTag(setting: "gitHubTokens")
					}
				}
				.settingsAnchor(.localized("GitHub Tokens"))
			} footer: {
				Text(.localized("Some sources only answer certain apps. Change what NullSign says it is, for every source or just one."))
			}

			NBSection(.localized("Updates")) {
				Picker(.localized("Update From"), selection: $_updateToNewest) {
					Text(.localized("Ask Each Time")).tag(false)
					Text(.localized("Newest Version")).tag(true)
				}
				Toggle(.localized("Skip Choice for One Source"), isOn: $_singleSourceDirectly)
					.settingsAnchor(.localized("Skip Choice for One Source"))
				Toggle(.localized("Group by App"), isOn: $_groupsByApp)
					.settingsAnchor(.localized("Group by App"))
				Toggle(.localized("Show Update All"), isOn: $_showsUpdateAll)
					.settingsAnchor(.localized("Show Update All"))
				Toggle(.localized("Show in Library"), isOn: $_libraryShowsUpdates)
					.settingsAnchor(.localized("Show in Library"))
				Toggle(.localized("Check on Launch"), isOn: $_checksOnLaunch)
					.settingsAnchor(.localized("Check on Launch"))
				Toggle(.localized("Notify for Updates"), isOn: $_notifyForUpdates)
					.settingsAnchor(.localized("Notify for Updates"))
				if _notifyForUpdates && _updateNotifier.authorizationStatus == .denied {
					Button {
						if let url = URL(string: UIApplication.openSettingsURLString) {
							UIApplication.shared.open(url)
						}
					} label: {
						HStack(spacing: 10) {
							Image(systemName: "bell.slash.fill")
								.foregroundStyle(NullSignStyle.warning)
							Text(.localized("Notifications are off in iOS Settings"))
								.font(.roundedUI(.subheadline))
								.foregroundStyle(NullSignStyle.muted)
							Spacer()
							Text(.localized("Open"))
								.font(.roundedUI(.subheadline, weight: .bold))
								.foregroundStyle(NullSignStyle.accent)
						}
					}
					.buttonStyle(.plain)
				} else if _notifyForUpdates {
					Button {
						_updateNotifier.sendTestNotification()
					} label: {
						HStack(spacing: 10) {
							Image(systemName: "bell.badge.fill")
								.foregroundStyle(NullSignStyle.accent)
							Text(.localized("Send Test Notification"))
								.font(.roundedUI(.subheadline, weight: .semibold))
								.foregroundStyle(NullSignStyle.accent)
						}
					}
					.buttonStyle(.plain)
				}
				NavigationLink(destination: IgnoredUpdatesView()) {
					Text(.localized("Ignored Updates"))
				}
			} footer: {
				Text(.localized("Pinned sources and apps found in only one source update right away. Check on Launch loads your sources at startup, and Notify for Updates alerts you when new versions arrive."))
			}

			NBSection(.localized("Cache")) {
				Toggle(.localized("Keep Sources Offline"), isOn: $_cacheEnabled)
					.settingsAnchor(.localized("Keep Sources Offline"))

				if _cacheEnabled {
					Picker(.localized("Refresh"), selection: $_refresh) {
						ForEach(SourceCache.Refresh.allCases, id: \.rawValue) { option in
							Text(option.title).tag(option.rawValue)
						}
					}
				}

				Button(role: .destructive) {
					SourceCache.clear()
					_cacheSize = 0
				} label: {
					HStack {
						Text(.localized("Clear Cache"))
						Spacer()
						Text(_cacheSize.formattedFileSize)
							.foregroundColor(.secondary)
					}
				}
				.disabled(_cacheSize == 0)
			} footer: {
				Text(.localized("Sources open instantly from the last copy and refresh in the background."))
			}
		}
		.task(id: _cacheEnabled) {
			if !_cacheEnabled { SourceCache.clear() }
			_cacheSize = await Task.detached { SourceCache.size() }.value
		}
		.onAppear {
			_updateNotifier.refreshAuthorizationStatus()
		}
		.onChange(of: _scenePhase) { phase in
			if phase == .active {
				_updateNotifier.refreshAuthorizationStatus()
			}
		}
		.onChange(of: _notifyForUpdates) { enabled in
			_updateNotifier.handleToggleChanged(enabled: enabled)
		}
	}
}
