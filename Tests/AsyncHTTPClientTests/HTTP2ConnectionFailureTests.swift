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

import Logging
import NIOConcurrencyHelpers
import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOHTTP2
import NIOPosix
import NIOSSL
import XCTest

@testable import AsyncHTTPClient

/// An HTTP/2 connection that cannot go on is closed, so its requests fail at once instead of waiting for their
/// read timeout, and the pool does not keep it.
final class HTTP2ConnectionFailureTests: XCTestCase {
    // MARK: A connection error closes the connection

    func testConnectionErrorClosesTheChannel() throws {
        let channel = EmbeddedChannel()
        XCTAssertNoThrow(try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 443)).wait())
        var started: Result<HTTP2Connection, Error>?
        HTTP2Connection.start(
            channel: channel,
            connectionID: 0,
            delegate: TestHTTP2ConnectionDelegate(),
            decompression: .disabled,
            maximumConnectionUses: nil,
            logger: Logger(label: "test")
        ).whenComplete { result in
            started = result.map { $0.0 }
        }
        defer { _ = try? channel.finish() }

        // The server's (empty) SETTINGS frame, then bytes that are not HTTP/2: a frame header with a length
        // far above the maximum frame size, which is an error of the connection as a whole.
        var bytes = ByteBuffer(bytes: [0, 0, 0, 4, 0, 0, 0, 0, 0])
        bytes.writeString("HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n")
        _ = try? channel.writeInbound(bytes)

        XCTAssertNoThrow(try XCTUnwrap(started).get())
        XCTAssertFalse(channel.isActive, "the connection stays open after a connection error")
    }

    func testOversizedResponseHeaderBlockFailsTheRequestAtOnce() throws {
        let bin = HTTPBin(.http2(compress: false)) { _ in LargeResponseHeaderHandler() }
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try group.syncShutdownGracefully()) }
        var configuration = HTTPClient.Configuration()
        configuration.tlsConfiguration = .clientDefault
        configuration.tlsConfiguration?.certificateVerification = .none
        configuration.timeout.read = .seconds(10)
        let client = HTTPClient(eventLoopGroupProvider: .shared(group), configuration: configuration)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let start = NIODeadline.now()
        // The answer, a 20 kB header block, is above the 16 kB `SETTINGS_MAX_HEADER_LIST_SIZE` the client
        // announces.
        XCTAssertThrowsError(try client.get(url: "https://localhost:\(bin.port)/").wait()) {
            XCTAssertNotEqual($0 as? HTTPClientError, .readTimeout)
        }
        XCTAssertLessThan(NIODeadline.now() - start, .seconds(5), "the request waited for its read timeout")
    }

    // MARK: The server's first SETTINGS has a deadline

    func testStartFailsWhenTheFirstSettingsDoNotArriveInTime() throws {
        let channel = EmbeddedChannel()
        XCTAssertNoThrow(try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 443)).wait())
        let deadline = NIODeadline.uptimeNanoseconds(channel.embeddedEventLoop.now.uptimeNanoseconds) + .seconds(1)
        var started: Result<HTTP2Connection, Error>?
        HTTP2Connection.start(
            channel: channel,
            connectionID: 0,
            delegate: TestHTTP2ConnectionDelegate(),
            decompression: .disabled,
            maximumConnectionUses: nil,
            logger: Logger(label: "test"),
            settingsDeadline: deadline
        ).whenComplete { result in
            started = result.map { $0.0 }
        }

        channel.embeddedEventLoop.advanceTime(by: .milliseconds(999))
        XCTAssertTrue(channel.isActive)
        channel.embeddedEventLoop.advanceTime(by: .milliseconds(1))

        XCTAssertFalse(channel.isActive)
        XCTAssertThrowsError(try XCTUnwrap(started).get()) {
            XCTAssertEqual($0 as? HTTPClientError, .connectTimeout)
        }
    }

    func testSilentHTTP2ServerConnectionIsClosedAtTheConnectDeadline() throws {
        let serverGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try serverGroup.syncShutdownGracefully()) }
        let server = try SilentHTTP2Server(group: serverGroup)
        defer { XCTAssertNoThrow(try server.channel.close().wait()) }

        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try group.syncShutdownGracefully()) }
        var configuration = HTTPClient.Configuration()
        configuration.tlsConfiguration = .clientDefault
        configuration.tlsConfiguration?.certificateVerification = .none
        configuration.timeout.connect = .seconds(1)
        configuration.connectionPool.retryConnectionEstablishment = false
        let client = HTTPClient(eventLoopGroupProvider: .shared(group), configuration: configuration)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        XCTAssertThrowsError(try client.get(url: "https://localhost:\(server.port)/").wait())

        // The half-started connection is closed by the client and is not kept for the next request.
        let deadline = NIODeadline.now() + .seconds(3)
        while server.openConnections > 0, NIODeadline.now() < deadline {
            usleep(10_000)
        }
        XCTAssertEqual(server.openConnections, 0, "the client kept the half-started connection open")
        // Without the deadline the pool waits for that connection on shutdown, so the server ends it here.
        server.closeConnections()
    }
}

/// Answers every request with a 20 kB header.
private final class LargeResponseHeaderHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .end = self.unwrapInboundIn(data) else { return }
        let headers: HTTPHeaders = ["x-large": String(repeating: "a", count: 20_000), "content-length": "0"]
        context.write(self.wrapOutboundOut(.head(.init(version: .http2, status: .ok, headers: headers))), promise: nil)
        context.writeAndFlush(self.wrapOutboundOut(.end(nil)), promise: nil)
    }
}

/// Completes the TLS handshake with `h2` and then sends nothing.
private final class SilentHTTP2Server {
    let channel: Channel
    private let open = NIOLockedValueBox(0)
    private let children = NIOLockedValueBox<[Channel]>([])

    var port: Int { self.channel.localAddress!.port! }
    var openConnections: Int { self.open.withLockedValue { $0 } }

    func closeConnections() {
        for child in self.children.withLockedValue({ $0 }) {
            child.close(promise: nil)
        }
    }

    init(group: EventLoopGroup) throws {
        var tls = TestTLS.serverConfiguration
        tls.applicationProtocols = ["h2"]
        let context = try NIOSSLContext(configuration: tls)
        let open = self.open
        let children = self.children
        self.channel = try ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                open.withLockedValue { $0 += 1 }
                children.withLockedValue { $0.append(channel) }
                channel.closeFuture.whenComplete { _ in open.withLockedValue { $0 -= 1 } }
                return channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: context))
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .wait()
    }
}
