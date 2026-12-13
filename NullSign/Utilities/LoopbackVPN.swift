//
//  LoopbackVPN.swift
//  NullSign
//

import UIKit
import IDeviceSwift

/// Pairing-file installs talk to the phone over a loopback VPN. When it's off,
/// NullSign can open LocalDevVPN and wait for it instead of failing the install.
enum LoopbackVPN {
	static let autoConnectKey = "NullSign.autoConnectLoopbackVPN"
	static let appStoreURL = "https://apps.apple.com/us/app/localdevvpn/id6755608044"

	static var notConnectedMessage: String {
		.localized("LocalDevVPN didn't connect. Turn it on and try again.")
	}

	static var isAutoConnectEnabled: Bool {
		UserDefaults.standard.object(forKey: autoConnectKey) as? Bool ?? true
	}

	static var shouldAutoConnect: Bool {
		isAutoConnectEnabled && FileManager.default.fileExists(atPath: HeartbeatManager.pairingFile())
	}

	@MainActor
	static var isAppInstalled: Bool {
		URL(string: "localdevvpn://").map(UIApplication.shared.canOpenURL) ?? false
	}

	@MainActor
	static func connect() {
		UIApplication.open("localdevvpn://enable?scheme=feather")
	}

	/// The phone is reachable: either a VPN interface sits on the heartbeat's
	/// subnet, or a direct connection to the phone goes through. Either one is
	/// enough, so a working setup with another loopback VPN is never held up.
	static func isConnected() async -> Bool {
		await Task.detached(priority: .userInitiated) {
			_isTunnelUp || HeartbeatManager.shared.checkSocketConnection(timeoutInSeconds: 1).isConnected
		}.value
	}

	/// Returns false only when NullSign opened LocalDevVPN and it never came up.
	/// Without LocalDevVPN installed it steps aside and lets the install run as before.
	static func ensureConnected(timeout: TimeInterval = 60) async -> Bool {
		if await isConnected() { return true }
		guard await isAppInstalled else { return true }

		FileLogger.log("loopback VPN is down, opening LocalDevVPN", category: "install")
		await connect()

		let deadline = Date().addingTimeInterval(timeout)
		while Date() < deadline, !Task.isCancelled {
			try? await Task.sleep(nanoseconds: 500_000_000)
			guard await isConnected() else { continue }
			let heartbeat = HeartbeatManager.shared
			if !heartbeat.isRsd {
				// The connection is rebuilt on the heartbeat thread; give it a beat before installing.
				heartbeat.start(true)
				try? await Task.sleep(nanoseconds: 1_000_000_000)
			}
			FileLogger.log("LocalDevVPN connected", category: "install")
			return true
		}
		FileLogger.log("LocalDevVPN didn't connect within \(Int(timeout))s", category: "install")
		return false
	}

	private static var _isTunnelUp: Bool {
		let subnet = HeartbeatManager.shared.ipAddress.split(separator: ".").dropLast().joined(separator: ".") + "."
		var head: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&head) == 0 else { return false }
		defer { freeifaddrs(head) }

		var cursor = head
		while let entry = cursor?.pointee {
			defer { cursor = entry.ifa_next }
			guard
				let addr = entry.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
				entry.ifa_flags & UInt32(IFF_UP) != 0,
				String(cString: entry.ifa_name).hasPrefix("utun")
			else { continue }

			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
			if String(cString: host).hasPrefix(subnet) { return true }
		}
		return false
	}
}
