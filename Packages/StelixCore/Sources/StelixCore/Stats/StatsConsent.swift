// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The answer about the statistics, kept on this Mac only: to which texts, yes or no, and when.
struct StatsConsent: Equatable {
    let version: Int
    let allowed: Bool
    let date: Date

    init(version: Int, allowed: Bool, date: Date) {
        self.version = version
        self.allowed = allowed
        self.date = date
    }

    /// Nil for anything that is not a whole answer: it counts as none.
    init?(saved: [String: Any]?) {
        guard let version = saved?["version"] as? Int, let allowed = saved?["allowed"] as? Bool,
              let date = saved?["date"] as? Date
        else { return nil }
        self.init(version: version, allowed: allowed, date: date)
    }

    var saved: [String: Any] { ["version": version, "allowed": allowed, "date": date] }
}
