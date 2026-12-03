// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation

/// The key that says whose statistics these are. Only release builds have one: without it there is
/// nothing to send, no consent to ask and no setting.
public struct StatsKey: Sendable {
    public let value: String

    /// Nil unless it is the key of an app in the European region, where the data has to stay.
    public init?(_ text: String?) {
        guard let text, text.wholeMatch(of: /A-EU-[0-9A-Za-z]{4,32}/) != nil else { return nil }
        value = text
    }
}

/// How a message reaches Aptabase. No network here: the app sends it.
public enum StatsRequest {
    public static let endpoint = URL(string: "https://eu.aptabase.com/api/v0/events")!

    /// To be sent with `URLSessionConfiguration.plain`, which keeps the Mac's languages out.
    public static func make(url: URL, key: StatsKey, body: Data) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(key.value, forHTTPHeaderField: "App-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// HTTPS, or this Mac itself for the local test (`--stats-feed`).
    public static func allows(_ url: URL, loopback: Bool) -> Bool {
        url.scheme?.lowercased() == "https" || loopback && GitHubRelease.isLoopback(url)
    }

    /// Whether the message was taken: the server answers 200 to the ones it drops too, with an `error`.
    public static func accepted(status: Int, body: Data) -> Bool {
        guard status == 200, let answer = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { return false }
        return answer["error"] == nil
    }
}
