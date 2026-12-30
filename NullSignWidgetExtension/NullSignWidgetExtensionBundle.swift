//
//  NullSignWidgetExtensionBundle.swift
//  NullSignWidgetExtension
//

import WidgetKit
import SwiftUI

@main
struct NullSignWidgetExtensionBundle: WidgetBundle {
    var body: some Widget {
        OverviewWidget()
        CertificateWidget()
        UpdatesWidget()
        DownloadsWidget()
        DownloadLiveActivity()
    }
}
