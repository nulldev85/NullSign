//
//  InstalledAppState.swift
//  NullSign
//
//  Created by Ryuk
//

import Foundation

struct InstalledAppState: Equatable, CustomStringConvertible {
	let version: String?
	let build: String?
	let teamID: String?
	let bundlePath: String?

	var description: String {
		"version=\(version ?? "?") build=\(build ?? "?") team=\(teamID ?? "?") bundle=\(bundlePath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent } ?? "?")"
	}

	static func current(for bundleID: String) -> InstalledAppState? {
		guard
			let className = String(data: Data(base64Encoded: "TFNBcHBsaWNhdGlvblByb3h5")!, encoding: .utf8), // LSApplicationProxy
			let selectorName = String(data: Data(base64Encoded: "YXBwbGljYXRpb25Qcm94eUZvcklkZW50aWZpZXI6")!, encoding: .utf8), // applicationProxyForIdentifier:
			let proxyClass = NSClassFromString(className) as? NSObject.Type,
			proxyClass.responds(to: NSSelectorFromString(selectorName)),
			let proxy = proxyClass.perform(NSSelectorFromString(selectorName), with: bundleID)?.takeUnretainedValue() as? NSObject
		else { return nil }

		// Fresh installs show up as placeholders before installd commits them.
		if let appState = proxy.read("appState") as? NSObject {
			if appState.read("isInstalled") as? Bool == false { return nil }
			if appState.read("isPlaceholder") as? Bool == true { return nil }
		}

		let state = InstalledAppState(
			version: proxy.read("shortVersionString") as? String,
			build: proxy.read("bundleVersion") as? String,
			teamID: proxy.read("teamID") as? String,
			bundlePath: (proxy.read("bundleURL") as? URL)?.path
		)
		return state.version == nil && state.bundlePath == nil ? nil : state
	}

	/// Checks `LSApplicationWorkspace.defaultWorkspace().applicationIsInstalled:`
	/// using a typed Objective-C IMP call (safe for `BOOL` return values).
	static func isInstalledInWorkspace(for bundleID: String) -> Bool? {
		guard
			let className = String(data: Data(base64Encoded: "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==")!, encoding: .utf8), // LSApplicationWorkspace
			let defaultSelName = String(data: Data(base64Encoded: "ZGVmYXVsdFdvcmtzcGFjZQ==")!, encoding: .utf8), // defaultWorkspace
			let installedSelName = String(data: Data(base64Encoded: "YXBwbGljYXRpb25Jc0luc3RhbGxlZDo=")!, encoding: .utf8), // applicationIsInstalled:
			let workspaceClass = NSClassFromString(className) as? NSObject.Type
		else { return nil }

		let defaultSel = NSSelectorFromString(defaultSelName)
		guard
			workspaceClass.responds(to: defaultSel),
			let workspace = workspaceClass.perform(defaultSel)?.takeUnretainedValue() as? NSObject
		else { return nil }

		let installedSel = NSSelectorFromString(installedSelName)
		guard
			workspace.responds(to: installedSel),
			let imp = workspace.method(for: installedSel)
		else { return nil }

		typealias InstalledFn = @convention(c) (AnyObject, Selector, NSString) -> ObjCBool
		let fn = unsafeBitCast(imp, to: InstalledFn.self)
		return fn(workspace, installedSel, bundleID as NSString).boolValue
	}

	/// Returns `true` only when iOS lets this process query external apps
	/// (never tested against NullSign's own bundle ID, which is always readable).
	static func canQueryExternalApps() -> Bool {
		let systemApp = "com.apple.Preferences"
		let bogusApp = "com.nullsign.probe.nonexistent.bundle"

		if current(for: systemApp) != nil && current(for: bogusApp) == nil {
			return true
		}
		if isInstalledInWorkspace(for: systemApp) == true && isInstalledInWorkspace(for: bogusApp) == false {
			return true
		}
		return false
	}

	static func isInstalled(for bundleID: String) -> Bool {
		if current(for: bundleID) != nil {
			return true
		}
		return isInstalledInWorkspace(for: bundleID) == true
	}
}

private extension NSObject {
	func read(_ key: String) -> Any? {
		responds(to: NSSelectorFromString(key)) ? value(forKey: key) : nil
	}
}
