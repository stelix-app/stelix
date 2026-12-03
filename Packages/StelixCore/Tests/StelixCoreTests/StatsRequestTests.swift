// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import Foundation
import Network
import Testing
@testable import StelixCore

@Suite(.timeLimit(.minutes(1)))
struct StatsRequestTests {
    static let key = StatsKey("A-EU-0000000000")!

    @Test func itGoesToTheEuropeanServersOverHTTPS() {
        #expect(StatsRequest.endpoint.absoluteString == "https://eu.aptabase.com/api/v0/events")
        #expect(StatsRequest.allows(StatsRequest.endpoint, loopback: false))
    }

    @Test func onlyTheLocalTestMayUsePlainHTTP() {
        let local = URL(string: "http://127.0.0.1:8766/api/v0/events")!
        #expect(StatsRequest.allows(local, loopback: true))
        #expect(!StatsRequest.allows(local, loopback: false))
        for loopback in [true, false] {
            #expect(!StatsRequest.allows(URL(string: "http://example.com/")!, loopback: loopback))
            #expect(!StatsRequest.allows(URL(string: "file:///tmp/x")!, loopback: loopback))
        }
    }

    /// The server answers 200 to what it drops too (unknown key, locked account), with the reason in `error`.
    @Test(arguments: [
        (200, "{}", true), (200, "{\"error\":\"Owner account is locked. Events are not being recorded.\"}", false),
        (200, "", false), (200, "<html></html>", false), (200, "[]", false), (200, "null", false),
        (400, "{}", false), (429, "{}", false), (500, "{}", false), (302, "{}", false), (0, "{}", false),
    ])
    func onlyAPlainAnswerCounts(_ status: Int, _ body: String, _ accepted: Bool) {
        #expect(StatsRequest.accepted(status: status, body: Data(body.utf8)) == accepted)
    }

    @Test func aEuropeanKeyIsAKey() {
        #expect(StatsKey("A-EU-0000000000")?.value == "A-EU-0000000000")
        #expect(StatsKey("A-EU-abcDEF1234")?.value == "A-EU-abcDEF1234")
    }

    @Test(arguments: [nil, "", "A-EU-", "A-US-0000000000", "A-EU-0000000000\n", " A-EU-0000000000", "A-EU-000 000",
                      "A-EU-0000\r\nX: y", "$(KEY)"])
    func anythingElseIsNot(_ text: String?) {
        #expect(StatsKey(text) == nil)
    }

    /// What really travels, read by a server on the loopback interface: URLSession adds headers of its own.
    @Test func nothingElseTravelsWithTheMessage() async throws {
        let body = Data(#"[{"eventName":"active"}]"#.utf8)
        let (head, received) = try await Self.exchange { port in
            StatsRequest.make(url: URL(string: "http://127.0.0.1:\(port)/api/v0/events")!, key: Self.key, body: body)
        }
        var lines = head.components(separatedBy: "\r\n")
        #expect(lines.removeFirst() == "POST /api/v0/events HTTP/1.1")
        let headers = Dictionary(lines.filter { !$0.isEmpty }.map { line in
            let colon = line.firstIndex(of: ":") ?? line.endIndex
            return (line[..<colon].lowercased(), line[colon...].dropFirst().trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { first, _ in first })
        #expect(headers["app-key"] == "A-EU-0000000000")
        #expect(headers["content-type"] == "application/json")
        #expect(headers["user-agent"] == "Stelix")
        #expect(headers["accept-language"] == "en")
        let known: Set = ["app-key", "content-type", "user-agent", "accept-language", "host", "accept",
                          "accept-encoding", "content-length", "connection", "priority"]
        #expect(Set(headers.keys).subtracting(known).isEmpty)
        #expect(received == body)
    }

    /// Sends one request with the plain session to a loopback server: its head and its body.
    private static func exchange(_ request: (UInt16) -> URLRequest) async throws -> (String, Data) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "StatsRequestTests")
        let messages = AsyncStream<Data>.makeStream()
        @Sendable func read(_ connection: NWConnection, _ soFar: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
                let all = soFar + (data ?? Data())
                guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { return read(connection, all) }
                let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).lowercased()
                let length = head.components(separatedBy: "content-length: ").dropFirst().first
                    .flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
                guard all.count - end.upperBound >= length else { return read(connection, all) }
                messages.continuation.yield(all)
                connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8),
                                completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            read(connection, Data())
        }
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { [weak listener] state in
            if case .ready = state, let port = listener?.port?.rawValue { ready.continuation.yield(port) }
        }
        listener.start(queue: queue)
        defer { listener.cancel() }
        var ports = ready.stream.makeAsyncIterator()
        let port = try #require(await ports.next())
        let session = URLSession(configuration: .plain())
        defer { session.finishTasksAndInvalidate() }
        _ = try await session.data(for: request(port))
        var iterator = messages.stream.makeAsyncIterator()
        let message = try #require(await iterator.next())
        let end = try #require(message.range(of: Data("\r\n\r\n".utf8)))
        return (String(decoding: message[..<end.lowerBound], as: UTF8.self), Data(message[end.upperBound...]))
    }
}
