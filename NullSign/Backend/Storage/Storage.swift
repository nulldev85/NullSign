//
//  Persistence.swift
//  NullSign
//
//  Created by samara on 10.04.2025.
//

import CoreData
import Foundation
import OSLog

// MARK: - Storage
final class Storage: ObservableObject {
	static let shared = Storage()
	let container: NSPersistentContainer
	/// Set when the store couldn't open for a reason that should pass, like a
	/// full disk or a still-locked device. NullSign then runs on an empty
	/// in-memory store for this launch and leaves the real one untouched.
	private(set) var loadError: Error?

	private let _name: String = "Feather"

	init(inMemory: Bool = false) {
		container = NSPersistentContainer(name: _name)

		if inMemory {
			container.persistentStoreDescriptions.first?.url =
				URL(fileURLWithPath: "/dev/null")
		}

		_loadPersistentStoreAggressively()
		container.viewContext.automaticallyMergesChangesFromParent = true
		container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
		// One-time migrations record that they ran; never let them run against
		// the stand-in store, or they'd skip the real library next launch.
		if loadError == nil {
			_migrateSortIndexIfNeeded()
			_migrateOriginalIdentifierIfNeeded()
			migrateCertificateSelection()
		}
	}
	
	var context: NSManagedObjectContext {
		container.viewContext
	}
	
	func saveContext() {
		// Save sync if already on main to avoid a deadlock
		if Thread.isMainThread {
			if context.hasChanges {
				do {
					try context.save()
				} catch {
					Logger.misc.error("CoreData save failed: \(error.localizedDescription)")
				}
			}
		} else {
			DispatchQueue.main.async {
				if self.context.hasChanges {
					do {
						try self.context.save()
					} catch {
						Logger.misc.error("CoreData save failed: \(error.localizedDescription)")
					}
				}
			}
		}
	}
	
	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>) {
		let deleteRequest = NSBatchDeleteRequest(fetchRequest: (request as? NSFetchRequest<NSFetchRequestResult>)!)
		_ = try? context.execute(deleteRequest)
	}
	
	func countContent<T: NSManagedObject>(for type: T.Type) -> String {
		let request = T.fetchRequest()
		return "\((try? context.count(for: request)) ?? 0)"
	}

	private func _loadPersistentStoreAggressively() {
		container.loadPersistentStores { description, error in
			guard let error = error as NSError? else { return }

			if Self._isTransient(error) {
				// A full disk or a locked device isn't a broken library. Keep
				// the store where it is and try again next launch.
				Logger.misc.error("CoreData store unavailable for now, leaving it in place: \(error)")
				self.loadError = error
				description.url = URL(fileURLWithPath: "/dev/null")
				self.container.persistentStoreDescriptions = [description]
			} else {
				Logger.misc.error("CoreData store failed to load, setting it aside: \(error.localizedDescription)")
				self._setAsideStore(at: description.url)
			}

			self.container.loadPersistentStores { _, error in
				if let error {
					fatalError("Core Data unrecoverable: \(error)")
				}
			}
		}
	}

	/// Errors that say nothing about the store itself: SQLite busy, locked,
	/// I/O, full, can't-open and auth codes, plus no-permission and
	/// out-of-space file errors (data protection before first unlock shows up
	/// as these).
	private static func _isTransient(_ error: NSError) -> Bool {
		let sqliteCodes = [5, 6, 10, 13, 14, 23]
		if let code = error.userInfo[NSSQLiteErrorDomain] as? Int, sqliteCodes.contains(code) { return true }
		if error.domain == NSSQLiteErrorDomain, sqliteCodes.contains(error.code) { return true }
		if error.domain == NSCocoaErrorDomain,
		   [NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteOutOfSpaceError].contains(error.code) {
			return true
		}
		if error.domain == NSPOSIXErrorDomain, [Int(ENOSPC), Int(EACCES), Int(EPERM)].contains(error.code) { return true }

		return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(_isTransient) ?? false
	}

	// Libraries from NullSign 1.x have no originalIdentifier; the model gives
	// them an empty one so they migrate. Fill in the bundle identifier, which
	// is what an app imported or signed since then records.
	private func _migrateOriginalIdentifierIfNeeded() {
		let key = "nullsign.originalIdentifierMigrated"
		guard !UserDefaults.standard.bool(forKey: key) else { return }

		let empty = NSPredicate(format: "originalIdentifier == nil OR originalIdentifier == ''")
		let signedRequest: NSFetchRequest<Signed> = Signed.fetchRequest()
		signedRequest.predicate = empty
		for app in (try? context.fetch(signedRequest)) ?? [] {
			app.originalIdentifier = app.identifier
		}

		let importedRequest: NSFetchRequest<Imported> = Imported.fetchRequest()
		importedRequest.predicate = empty
		for app in (try? context.fetch(importedRequest)) ?? [] {
			app.originalIdentifier = app.identifier
		}

		saveContext()
		UserDefaults.standard.set(true, forKey: key)
	}

	// Backfills sortIndex from the old date-desc order so manual reordering starts stable
	private func _migrateSortIndexIfNeeded() {
		let key = "feather.sortIndexMigrated"
		guard !UserDefaults.standard.bool(forKey: key) else { return }

		let signedRequest: NSFetchRequest<Signed> = Signed.fetchRequest()
		signedRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		if let apps = try? context.fetch(signedRequest) {
			for (index, app) in apps.enumerated() { app.sortIndex = Int32(index) }
		}

		let importedRequest: NSFetchRequest<Imported> = Imported.fetchRequest()
		importedRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
		if let apps = try? context.fetch(importedRequest) {
			for (index, app) in apps.enumerated() { app.sortIndex = Int32(index) }
		}

		saveContext()
		UserDefaults.standard.set(true, forKey: key)
	}

	/// A store that won't open is moved into a dated backup folder, never
	/// deleted, and the app starts with an empty one. Library and certificate
	/// files stay where they are, so nothing a person added is lost.
	private func _setAsideStore(at url: URL?) {
		guard let url else { return }

		let base = url.deletingPathExtension()
		let fm = FileManager.default
		let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
		let backup = URL.documentsDirectory
			.appendingPathComponent("Library Backups", isDirectory: true)
			.appendingPathComponent(stamp, isDirectory: true)
		try? fm.createDirectory(at: backup, withIntermediateDirectories: true)

		for ext in ["sqlite", "sqlite-wal", "sqlite-shm"] {
			let file = base.appendingPathExtension(ext)
			guard fm.fileExists(atPath: file.path) else { continue }
			try? fm.moveItem(at: file, to: backup.appendingPathComponent(file.lastPathComponent))
		}
	}
}
