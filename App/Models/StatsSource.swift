// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Darwin
import Foundation
import StelixCore

/// Sends the statistics to Aptabase: one POST of a few hundred bytes, only when `StatsCenter` asks,
/// with nothing but its message (`StatsReport`) and the plain headers of `URLSessionConfiguration.plain`.
struct URLSessionStatsSender: StatsSender {
    static let maxBytes = 1 << 16

    let url: URL
    let key: StatsKey
    /// http://127.0.0.1 for the local test (`--stats-feed`); otherwise HTTPS only.
    var allowLoopback = false

    func send(_ body: Data) async throws {
        guard StatsRequest.allows(url, loopback: allowLoopback) else { throw URLError(.unsupportedURL) }
        let configuration = URLSessionConfiguration.plain()
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        // Revoked since: nothing leaves.
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: StatsRequest.make(url: url, key: key, body: body),
                                                      delegate: NoRedirects())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard data.count <= Self.maxBytes, StatsRequest.accepted(status: status, body: data)
        else { throw URLError(.badServerResponse) }
    }
}

/// The message goes to the address it is for, or nowhere.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// For `--snapshot` and `--demo-engine`: the consent and its toggle can be seen, and nothing leaves.
struct SilentStatsSender: StatsSender {
    func send(_ body: Data) async throws {}
}

extension StatsFacts {
    /// This Stelix and this Mac.
    static func current() -> StatsFacts {
        StatsFacts(appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                   macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                   chip: chipName(),
                   memoryBytes: ProcessInfo.processInfo.physicalMemory)
    }

    /// "Apple M3 Max"; empty if the Mac does not say.
    private static func chipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
