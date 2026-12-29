// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// What is known of the update waiting in the work folder, so that a restart finds it without asking
/// GitHub: `staged` (the checked app, without ".app" in its name), `update.dmg` (the way out if the app
/// can't be replaced) and this record, `update.json`. The record is written last: without it the copy
/// doesn't count.
struct UpdateRecord: Codable, Equatable {
    let version: String
    /// The release's text, for the notes.
    let body: String?
    let notesURL: URL
    let published: Date?
    let dmg: AvailableUpdate.DiskImage
    /// When the copy was ready.
    var staged: Date

    static let recordName = "update.json"
    static let stagedName = "staged"
    static let dmgName = "update.dmg"

    init(_ update: AvailableUpdate, staged: Date) {
        version = update.version.description
        body = update.body
        notesURL = update.notesURL
        published = update.published
        dmg = update.dmg
        self.staged = staged
    }

    /// Nil when the version makes no sense.
    var update: AvailableUpdate? {
        AppVersion(version).map {
            AvailableUpdate(version: $0, notesURL: notesURL, published: published, dmg: dmg, body: body)
        }
    }

    static func read(in work: URL) -> UpdateRecord? {
        guard let data = try? Data(contentsOf: work.appending(path: recordName)) else { return nil }
        return try? JSONDecoder().decode(UpdateRecord.self, from: data)
    }

    func write(in work: URL) throws {
        try JSONEncoder().encode(self).write(to: work.appending(path: Self.recordName), options: .atomic)
    }
}
