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

import NIOConcurrencyHelpers
import NIOCore
import NIOEmbedded
import NIOPosix
import NIOSSL
import XCTest

@testable import AsyncHTTPClient

#if canImport(Network)
import Network
import NIOTransportServices
import Security
#endif

/// A connection attempt that the same server would refuse again fails the request at once. It is not retried
/// or waited on until the connect timeout.
final class PermanentConnectionFailureTests: XCTestCase {
    func testRefusedHandshakesAreClassifiedAsPermanent() {
        XCTAssertTrue(HTTPConnectionPool.isPermanentConnectionFailure(NIOSSLError.handshakeFailed(.sslError([]))))
        XCTAssertTrue(HTTPConnectionPool.isPermanentConnectionFailure(NIOSSLExtraError.failedToValidateHostname))
        XCTAssertTrue(
            HTTPConnectionPool.isPermanentConnectionFailure(
                HTTPClientError.serverOfferedUnsupportedApplicationProtocol("bogus/1")
            )
        )
        #if canImport(Network)
        XCTAssertTrue(
            HTTPConnectionPool.isPermanentConnectionFailure(HTTPClient.NWTLSError(errSSLBadCert, reason: "test"))
        )
        XCTAssertTrue(
            HTTPConnectionPool.isPermanentConnectionFailure(
                HTTPClient.NWTLSError(errSSLPeerProtocolVersion, reason: "test")
            )
        )
        #endif
    }

    func testNetworkFailuresStayTransient() {
        XCTAssertFalse(HTTPConnectionPool.isPermanentConnectionFailure(NIOSSLError.handshakeFailed(.syscallError)))
        XCTAssertFalse(HTTPConnectionPool.isPermanentConnectionFailure(NIOSSLError.uncleanShutdown))
        XCTAssertFalse(
            HTTPConnectionPool.isPermanentConnectionFailure(
                NIOSSLError.handshakeFailed(.sslError([.eofDuringHandshake]))
            )
        )
        XCTAssertFalse(HTTPConnectionPool.isPermanentConnectionFailure(HTTPClientError.remoteConnectionClosed))
        XCTAssertFalse(HTTPConnectionPool.isPermanentConnectionFailure(HTTPClientError.connectTimeout))
        XCTAssertFalse(HTTPConnectionPool.isPermanentConnectionFailure(ChannelError.connectTimeout(.seconds(1))))
        #if canImport(Network)
        XCTAssertFalse(
            HTTPConnectionPool.isPermanentConnectionFailure(HTTPClient.NWTLSError(errSSLClosedAbort, reason: "test"))
        )
        #endif
    }

    func testRefusedCertificateFailsAtOnceOnNIO() throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try group.syncShutdownGracefully()) }
        try self.assertRefusedCertificateFailsAtOnce(on: group) { error in
            XCTAssertNotNil(error as? NIOSSLError, "unexpected error \(error)")
        }
    }

    func testRefusedCertificateFailsAtOnceOnNetworkFramework() throws {
        guard isTestingNIOTS() else { return }
        #if canImport(Network)
        let group = NIOTSEventLoopGroup(loopCount: 1)
        defer { XCTAssertNoThrow(try group.syncShutdownGracefully()) }
        try self.assertRefusedCertificateFailsAtOnce(on: group) { error in
            XCTAssertNotNil(error as? HTTPClient.NWTLSError, "unexpected error \(error)")
        }
        #endif
    }

    /// NIOSSL reports a connection closed during the handshake as a TLS error, but a new attempt may succeed.
    func testConnectionClosedDuringHandshakeIsRetriedOnNIO() throws {
        final class CloseOnFirstBytes: ChannelInboundHandler, Sendable {
            typealias InboundIn = ByteBuffer

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                context.close(promise: nil)
            }
        }

        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try group.syncShutdownGracefully()) }

        let accepted = NIOLockedValueBox(0)
        let server = try ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                accepted.withLockedValue { $0 += 1 }
                return channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(CloseOnFirstBytes())
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .wait()
        defer { XCTAssertNoThrow(try server.close().wait()) }

        var configuration = HTTPClient.Configuration()
        configuration.timeout.connect = .seconds(2)
        let client = HTTPClient(eventLoopGroupProvider: .shared(group), configuration: configuration)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let port = try XCTUnwrap(server.localAddress?.port)
        XCTAssertThrowsError(try client.get(url: "https://127.0.0.1:\(port)/").wait())
        XCTAssertGreaterThan(accepted.withLockedValue { $0 }, 1, "the handshake was not retried")
    }

    /// The test server's certificate is self-signed, so the default verification refuses it.
    private func assertRefusedCertificateFailsAtOnce(
        on group: EventLoopGroup,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ checkError: (Error) -> Void
    ) throws {
        let httpBin = HTTPBin(.http1_1(ssl: true))
        defer { XCTAssertNoThrow(try httpBin.shutdown(), file: file, line: line) }

        // Retrying and waiting for connectivity stay on, as they are by default.
        var configuration = HTTPClient.Configuration()
        configuration.timeout.connect = .seconds(5)
        let client = HTTPClient(eventLoopGroupProvider: .shared(group), configuration: configuration)
        defer { XCTAssertNoThrow(try client.syncShutdown(), file: file, line: line) }

        let start = NIODeadline.now()
        XCTAssertThrowsError(
            try client.get(url: "https://localhost:\(httpBin.port)/get").wait(),
            file: file,
            line: line
        ) {
            checkError($0)
        }
        let elapsed = NIODeadline.now() - start
        XCTAssertLessThan(elapsed, .seconds(2), "the request waited for the connect timeout", file: file, line: line)
        XCTAssertEqual(httpBin.createdConnections, 1, "the handshake was repeated", file: file, line: line)
    }
}

/// The ALPN answer is checked against what the client offered. NIOSSL refuses an answer that was not offered,
/// Network.framework does not.
final class ALPNAnswerTests: XCTestCase {
    private func makeFactory(
        httpVersion: HTTPClient.Configuration.HTTPVersion
    ) throws
        -> HTTPConnectionPool
        .ConnectionFactory
    {
        var configuration = HTTPClient.Configuration()
        configuration.httpVersion = httpVersion
        return HTTPConnectionPool.ConnectionFactory(
            key: .init(try HTTPClient.Request(url: "https://localhost")),
            tlsConfiguration: nil,
            clientConfiguration: configuration,
            sslContextCache: .init()
        )
    }

    func testHTTP2AnswerToAnHTTP1OnlyOfferIsRefusedAndTheChannelClosed() throws {
        let channel = EmbeddedChannel()
        XCTAssertNoThrow(try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 443)).wait())

        XCTAssertThrowsError(
            try self.makeFactory(httpVersion: .http1Only).matchALPNToHTTPVersion("h2", channel: channel)
        ) {
            XCTAssertEqual($0 as? HTTPClientError, .serverOfferedUnsupportedApplicationProtocol("h2"))
        }
        XCTAssertFalse(channel.isActive)
    }

    func testUnknownAnswerIsRefusedAndTheChannelClosed() throws {
        let channel = EmbeddedChannel()
        XCTAssertNoThrow(try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 443)).wait())

        XCTAssertThrowsError(
            try self.makeFactory(httpVersion: .automatic).matchALPNToHTTPVersion("bogus/1", channel: channel)
        ) {
            XCTAssertEqual($0 as? HTTPClientError, .serverOfferedUnsupportedApplicationProtocol("bogus/1"))
        }
        XCTAssertFalse(channel.isActive)
    }

    func testOfferedAnswersAreAccepted() throws {
        let channel = EmbeddedChannel()
        defer { XCTAssertNoThrow(try channel.finish()) }
        XCTAssertNoThrow(try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 443)).wait())

        guard case .http2 = try self.makeFactory(httpVersion: .automatic).matchALPNToHTTPVersion("h2", channel: channel)
        else {
            return XCTFail("h2 was offered")
        }
        guard
            case .http1_1 = try self.makeFactory(httpVersion: .http1Only).matchALPNToHTTPVersion(nil, channel: channel)
        else {
            return XCTFail("no answer means HTTP/1.1")
        }
        XCTAssertTrue(channel.isActive)
    }
}
