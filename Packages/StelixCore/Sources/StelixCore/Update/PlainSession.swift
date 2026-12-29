// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

extension URLSessionConfiguration {
    /// A session that says nothing about the Mac: no cache or cookies kept, the app's name alone as
    /// User-Agent (the default one has the Darwin version) and a fixed Accept-Language (URLSession fills
    /// in the user's languages when it is missing). `headers` are added, and win over these.
    /// `quiet`, for what nobody clicked: not over a phone's hotspot or in Low Data Mode.
    public static func plain(headers: [String: String] = [:], quiet: Bool = false) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": "Stelix", "Accept-Language": "en"]
            .merging(headers) { _, asked in asked }
        configuration.allowsExpensiveNetworkAccess = !quiet
        configuration.allowsConstrainedNetworkAccess = !quiet
        return configuration
    }
}
