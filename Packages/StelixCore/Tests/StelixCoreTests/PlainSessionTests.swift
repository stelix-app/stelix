// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Network
import Testing
@testable import StelixCore

/// What a request really carries, read by a server on the loopback interface: URLSession adds headers of its own.
@Suite(.timeLimit(.minutes(1)))
struct PlainSessionTests {
    @Test func onlyAQuietSessionStaysOffHotspotsAndLowDataMode() {
        let quiet = URLSessionConfiguration.plain(quiet: true)
        #expect(!quiet.allowsExpensiveNetworkAccess)
        #expect(!quiet.allowsConstrainedNetworkAccess)
        let clicked = URLSessionConfiguration.plain()
        #expect(clicked.allowsExpensiveNetworkAccess)
        #expect(clicked.allowsConstrainedNetworkAccess)
    }

    @Test func theMacsLanguagesStayOut() async throws {
        let head = try await Self.requestHead(URLSessionConfiguration.plain())
        #expect(Self.value("Accept-Language", in: head) == "en")
    }

    @Test func theUserAgentSaysOnlyTheName() async throws {
        let head = try await Self.requestHead(URLSessionConfiguration.plain())
        #expect(Self.value("User-Agent", in: head) == "Stelix")
    }

    @Test func theHeadersAskedForAreAddedToThePlainOnes() async throws {
        let head = try await Self.requestHead(URLSessionConfiguration.plain(headers: ["Accept": "application/json"]))
        #expect(Self.value("Accept", in: head) == "application/json")
        #expect(Self.value("Accept-Language", in: head) == "en")
    }

    private static func value(_ name: String, in head: String) -> String? {
        head.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix(name.lowercased() + ":") }
            .map { $0.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces) }
    }

    /// Sends one GET with `configuration` and returns its request line and headers.
    private static func requestHead(_ configuration: URLSessionConfiguration) async throws -> String {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "PlainSessionTests")
        let heads = AsyncStream<String>.makeStream()
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
                heads.continuation.yield(String(decoding: data ?? Data(), as: UTF8.self))
                connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                                completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { [weak listener] state in
            if case .ready = state, let port = listener?.port?.rawValue { ready.continuation.yield(port) }
        }
        listener.start(queue: queue)
        defer { listener.cancel() }
        var ports = ready.stream.makeAsyncIterator()
        let port = try #require(await ports.next())
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        _ = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
        var received = heads.stream.makeAsyncIterator()
        return try #require(await received.next())
    }
}
