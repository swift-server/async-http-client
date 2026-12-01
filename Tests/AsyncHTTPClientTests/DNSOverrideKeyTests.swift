//===----------------------------------------------------------------------===//
//
// This source file is part of the AsyncHTTPClient open source project
//
// Copyright (c) 2026 Apple Inc. and the AsyncHTTPClient project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of AsyncHTTPClient project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Foundation
import Logging
import NIOCore
import NIOEmbedded
import XCTest

@testable import AsyncHTTPClient

final class DNSOverrideKeyTests: XCTestCase {
    private func key(_ url: String, _ dnsOverride: [String: String]) throws -> ConnectionPool.Key {
        ConnectionPool.Key(try HTTPClient.Request(url: url), dnsOverride: dnsOverride)
    }

    // MARK: The key and the host are compared the same way

    func testOverrideKeyMatchesWhateverTheCase() throws {
        let overridden = ConnectionTarget(remoteHost: "127.0.0.1", port: 443)
        XCTAssertEqual(try self.key("https://FIRST.test/", ["first.test": "127.0.0.1"]).connectionTarget, overridden)
        XCTAssertEqual(try self.key("https://first.test/", ["First.Test": "127.0.0.1"]).connectionTarget, overridden)
    }

    func testOverrideKeyMatchesWhateverTheTrailingDot() throws {
        let overridden = ConnectionTarget(remoteHost: "127.0.0.1", port: 443)
        let key = try self.key("https://first.test./", ["first.test": "127.0.0.1"])
        XCTAssertEqual(key.connectionTarget, overridden)
        XCTAssertEqual(key.serverNameIndicatorOverride, "first.test")
        XCTAssertEqual(try self.key("https://first.test/", ["first.test.": "127.0.0.1"]).connectionTarget, overridden)
    }

    func testOverrideKeyOfAnIPv6HostMatchesWithAndWithoutBrackets() throws {
        let overridden = ConnectionTarget(remoteHost: "127.0.0.1", port: 8443)
        for keyHost in ["::1", "[::1]"] {
            let key = try self.key("https://[::1]:8443/", [keyHost: "127.0.0.1"])
            XCTAssertEqual(key.connectionTarget, overridden, "key \(keyHost)")
            XCTAssertNil(key.serverNameIndicatorOverride, "an IP literal is not a server name, key \(keyHost)")
        }
    }

    func testExactKeyWinsOverANormalizedOne() throws {
        let key = try self.key("https://First.test/", ["first.test": "127.0.0.2", "First.test": "127.0.0.1"])
        XCTAssertEqual(key.connectionTarget, ConnectionTarget(remoteHost: "127.0.0.1", port: 443))
    }

    func testOtherHostsAreNotOverridden() throws {
        let key = try self.key("https://second.test/", ["first.test": "127.0.0.1"])
        XCTAssertEqual(key.connectionTarget, ConnectionTarget(remoteHost: "second.test", port: 443))
        XCTAssertNil(key.serverNameIndicatorOverride)
    }

    // MARK: An empty destination is refused

    func testEmptyOverrideDestinationFailsTheRequest() throws {
        let eventLoop = EmbeddedEventLoop()
        defer { XCTAssertNoThrow(try eventLoop.syncShutdownGracefully()) }
        let request = try HTTPClient.Request(url: "https://first.test/")
        let task = HTTPClient.Task<Void>(eventLoop: eventLoop, logger: Logger(label: "test"))
        // The bag throws before it owns the task.
        defer { task.promise.fail(HTTPClientError.cancelled) }

        XCTAssertThrowsError(
            try RequestBag(
                request: request,
                eventLoopPreference: .delegate(on: eventLoop),
                task: task,
                redirectHandler: nil,
                connectionDeadline: .now() + .seconds(30),
                requestOptions: .forTests(dnsOverride: ["First.test": ""]),
                delegate: UploadCountingDelegate(eventLoop: eventLoop)
            )
        ) {
            XCTAssertEqual($0 as? HTTPClientError, .emptyHost)
        }
    }

    func testEmptyOverrideDestinationFailsTheAsyncRequest() throws {
        guard #available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *) else { return }
        let request = HTTPClientRequest(url: "https://first.test/")
        XCTAssertThrowsError(try HTTPClientRequest.Prepared(request, dnsOverride: ["first.test": ""])) {
            XCTAssertEqual($0 as? HTTPClientError, .emptyHost)
        }
    }

    // MARK: The SNI name has no trailing dot

    func testServerNameHasNoTrailingDot() throws {
        XCTAssertEqual(try self.key("https://localhost./", [:]).serverNameIndicator, "localhost")
        XCTAssertEqual(try self.key("https://localhost/", [:]).serverNameIndicator, "localhost")
    }
}
