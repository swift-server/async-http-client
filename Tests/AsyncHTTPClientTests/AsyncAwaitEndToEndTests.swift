//===----------------------------------------------------------------------===//
//
// This source file is part of the AsyncHTTPClient open source project
//
// Copyright (c) 2021 Apple Inc. and the AsyncHTTPClient project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of AsyncHTTPClient project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import Logging
import NIOCore
import NIOFoundationCompat
import NIOHTTP1
import NIOPosix
import NIOSSL
import XCTest

@testable import AsyncHTTPClient

#if canImport(Network)
import Network
import NIOTransportServices
#endif

private func makeDefaultHTTPClient(
    eventLoopGroupProvider: HTTPClient.EventLoopGroupProvider = .singleton
) -> HTTPClient {
    var config = HTTPClient.Configuration()
    config.tlsConfiguration = .clientDefault
    config.tlsConfiguration?.certificateVerification = .none
    config.httpVersion = .automatic
    return HTTPClient(
        eventLoopGroupProvider: eventLoopGroupProvider,
        configuration: config,
        backgroundActivityLogger: Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
    )
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
final class AsyncAwaitEndToEndTests: XCTestCase {
    var clientGroup: EventLoopGroup!
    var serverGroup: EventLoopGroup!

    override func setUp() {
        XCTAssertNil(self.clientGroup)
        XCTAssertNil(self.serverGroup)

        self.clientGroup = getDefaultEventLoopGroup(numberOfThreads: 1)
        self.serverGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    }

    override func tearDown() {
        XCTAssertNotNil(self.clientGroup)
        XCTAssertNoThrow(try self.clientGroup.syncShutdownGracefully())
        self.clientGroup = nil

        XCTAssertNotNil(self.serverGroup)
        XCTAssertNoThrow(try self.serverGroup.syncShutdownGracefully())
        self.serverGroup = nil
    }

    func testSimpleGet() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else {
                return
            }

            XCTAssertEqual(response.url?.absoluteString, request.url)
            XCTAssertEqual(response.history.map(\.request.url), [request.url])
            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.version, .http2)
        }
    }

    func testSimplePost() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else {
                return
            }

            XCTAssertEqual(response.url?.absoluteString, request.url)
            XCTAssertEqual(response.history.map(\.request.url), [request.url])
            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.version, .http2)
        }
    }

    func testPostWithByteBuffer() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .bytes(ByteBuffer(string: "1234"))

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], ["4"])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testPostWithSequenceOfUInt8() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .bytes(AnySendableSequence("1234".utf8), length: .unknown)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testPostWithCollectionOfUInt8() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .bytes(AnySendableCollection("1234".utf8), length: .unknown)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testPostWithRandomAccessCollectionOfUInt8() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .bytes(ByteBuffer(string: "1234").readableBytesView)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], ["4"])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    struct AsyncSequenceByteBufferGenerator: AsyncSequence, Sendable, AsyncIteratorProtocol {
        typealias Element = ByteBuffer

        let chunkSize: Int
        let totalChunks: Int
        let buffer: ByteBuffer
        var chunksGenerated: Int = 0

        init(chunkSize: Int, totalChunks: Int) {
            self.chunkSize = chunkSize
            self.totalChunks = totalChunks
            self.buffer = ByteBuffer(repeating: 1, count: self.chunkSize)
        }

        mutating func next() async throws -> ByteBuffer? {
            guard self.chunksGenerated < self.totalChunks else { return nil }

            self.chunksGenerated += 1
            return self.buffer
        }

        func makeAsyncIterator() -> AsyncSequenceByteBufferGenerator {
            self
        }
    }

    func testEchoStreamThatHas3GBInTotal() async throws {
        let eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { XCTAssertNoThrow(try eventLoopGroup.syncShutdownGracefully()) }
        let bin = HTTPBin(.http1_1()) { _ in HTTPEchoHandler() }
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let client: HTTPClient = makeDefaultHTTPClient(eventLoopGroupProvider: .shared(eventLoopGroup))
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

        var request = HTTPClientRequest(url: "http://localhost:\(bin.port)/")
        request.method = .POST

        let sequence = AsyncSequenceByteBufferGenerator(
            chunkSize: 4_194_304,  // 4MB chunk
            totalChunks: 768  // Total = 3GB
        )
        request.body = .stream(sequence, length: .unknown)

        let response: HTTPClientResponse = try await client.execute(
            request,
            deadline: .now() + .seconds(30),
            logger: logger
        )
        XCTAssertEqual(response.headers["content-length"], [])

        var receivedBytes: Int64 = 0
        for try await part in response.body {
            receivedBytes += Int64(part.readableBytes)
        }
        XCTAssertEqual(receivedBytes, 3_221_225_472)  // 3GB
    }

    func testPostWithAsyncSequenceOfByteBuffers() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .stream(
                [
                    ByteBuffer(string: "1"),
                    ByteBuffer(string: "2"),
                    ByteBuffer(string: "34"),
                ].async,
                length: .unknown
            )

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testPostWithAsyncSequenceOfUInt8() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .stream("1234".utf8.async, length: .unknown)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testPostWithFragmentedAsyncSequenceOfByteBuffers() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            let streamWriter = AsyncSequenceWriter<ByteBuffer>()
            request.body = .stream(streamWriter, length: .unknown)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])

            let fragments = [
                ByteBuffer(string: "1"),
                ByteBuffer(string: "2"),
                ByteBuffer(string: "34"),
            ]
            var bodyIterator = response.body.makeAsyncIterator()
            for expectedFragment in fragments {
                streamWriter.write(expectedFragment)
                guard
                    let actualFragment = await XCTAssertNoThrowWithResult(
                        try await bodyIterator.next()
                    )
                else { return }
                XCTAssertEqual(expectedFragment, actualFragment)
            }

            streamWriter.end()
            guard
                let lastResult = await XCTAssertNoThrowWithResult(
                    try await bodyIterator.next()
                )
            else { return }
            XCTAssertEqual(lastResult, nil)
        }
    }

    func testPostWithFragmentedAsyncSequenceOfLargeByteBuffers() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            let streamWriter = AsyncSequenceWriter<ByteBuffer>()
            request.body = .stream(streamWriter, length: .unknown)

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response.headers["content-length"], [])

            let fragments = [
                ByteBuffer(string: String(repeating: "a", count: 4000)),
                ByteBuffer(string: String(repeating: "b", count: 4000)),
                ByteBuffer(string: String(repeating: "c", count: 4000)),
                ByteBuffer(string: String(repeating: "d", count: 4000)),
            ]
            var bodyIterator = response.body.makeAsyncIterator()
            for expectedFragment in fragments {
                streamWriter.write(expectedFragment)
                guard
                    let actualFragment = await XCTAssertNoThrowWithResult(
                        try await bodyIterator.next()
                    )
                else { return }
                XCTAssertEqual(expectedFragment, actualFragment)
            }

            streamWriter.end()
            guard
                let lastResult = await XCTAssertNoThrowWithResult(
                    try await bodyIterator.next()
                )
            else { return }
            XCTAssertEqual(lastResult, nil)
        }
    }

    func testCanceling() {
        XCTAsyncTest(timeout: 5) {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "http://localhost:\(bin.port)/offline")
            request.method = .POST
            let streamWriter = AsyncSequenceWriter<ByteBuffer>()
            request.body = .stream(streamWriter, length: .unknown)

            let task = Task<HTTPClientResponse, Error> { [request] in
                try await client.execute(request, deadline: .now() + .seconds(2), logger: logger)
            }
            task.cancel()
            await XCTAssertThrowsError(try await task.value) { error in
                XCTAssertTrue(error is CancellationError, "unexpected error \(error)")
            }
        }
    }

    func testCancelingResponseBody() {
        XCTAsyncTest(timeout: 5) {
            let bin = HTTPBin(.http2(compress: false)) { _ in
                HTTPEchoHandler()
            }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/handler")
            request.method = .POST
            let streamWriter = AsyncSequenceWriter<ByteBuffer>()
            request.body = .stream(streamWriter, length: .unknown)
            let response = try await client.execute(request, deadline: .now() + .seconds(2), logger: logger)
            streamWriter.write(.init(bytes: [1]))
            let task = Task<ByteBuffer, Error> {
                try await response.body.collect(upTo: 1024 * 1024)
            }
            task.cancel()

            await XCTAssertThrowsError(try await task.value) { error in
                XCTAssertTrue(error is CancellationError, "unexpected error \(error)")
            }

            streamWriter.end()
        }
    }

    func testDeadline() {
        XCTAsyncTest(timeout: 5) {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "https://localhost:\(bin.port)/wait")

            let task = Task<HTTPClientResponse, Error> { [request] in
                try await client.execute(request, deadline: .now() + .milliseconds(100), logger: logger)
            }
            await XCTAssertThrowsError(try await task.value) { error in
                guard let error = error as? HTTPClientError else {
                    return XCTFail("unexpected error \(error)")
                }
                // a race between deadline and connect timer can result in either error.
                // If closing happens really fast we might shutdown the pipeline before we fail the request.
                // If the pipeline is closed we may receive a  `.remoteConnectionClosed`.
                XCTAssertTrue(
                    [.deadlineExceeded, .connectTimeout, .remoteConnectionClosed].contains(error),
                    "unexpected error \(error)"
                )
            }
        }
    }

    func testImmediateDeadline() {
        XCTAsyncTest(timeout: 5) {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "http://localhost:\(bin.port)/wait")

            let task = Task<HTTPClientResponse, Error> { [request] in
                try await client.execute(request, deadline: .now(), logger: logger)
            }
            await XCTAssertThrowsError(try await task.value) { error in
                guard let error = error as? HTTPClientError else {
                    return XCTFail("unexpected error \(error)")
                }
                // a race between deadline and connect timer can result in either error.
                // If closing happens really fast we might shutdown the pipeline before we fail the request.
                // If the pipeline is closed we may receive a  `.remoteConnectionClosed`.
                XCTAssertTrue(
                    [.deadlineExceeded, .connectTimeout, .remoteConnectionClosed].contains(error),
                    "unexpected error \(error)"
                )
            }
        }
    }

    func testConnectTimeout() {
        let serverGroup = self.serverGroup!
        let clientGroup = self.clientGroup!
        XCTAsyncTest(timeout: 60) {
            #if os(Linux)
            // 198.51.100.254 is reserved for documentation only and therefore should not accept any TCP connection
            let url = "http://198.51.100.254/get"
            #else
            // on macOS we can use the TCP backlog behaviour when the queue is full to simulate a non reachable server.
            // this makes this test a bit more stable if `198.51.100.254` actually responds to connection attempt.
            // The backlog behaviour on Linux can not be used to simulate a non-reachable server.
            // Linux sends a `SYN/ACK` back even if the `backlog` queue is full as it has two queues.
            // The second queue is not limit by `ChannelOptions.backlog` but by `/proc/sys/net/ipv4/tcp_max_syn_backlog`.

            let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
            defer {
                XCTAssertNoThrow(try group.syncShutdownGracefully())
            }

            let serverChannel = try await ServerBootstrap(group: serverGroup)
                .serverChannelOption(ChannelOptions.backlog, value: 1)
                .serverChannelOption(ChannelOptions.autoRead, value: false)
                .bind(host: "127.0.0.1", port: 0)
                .get()
            defer {
                XCTAssertNoThrow(try serverChannel.close().wait())
            }
            let port = serverChannel.localAddress!.port!
            let firstClientChannel = try await ClientBootstrap(group: serverGroup)
                .connect(host: "127.0.0.1", port: port)
                .get()
            defer {
                XCTAssertNoThrow(try firstClientChannel.close().wait())
            }
            let url = "http://localhost:\(port)/get"
            #endif

            let httpClient = HTTPClient(
                eventLoopGroupProvider: .shared(clientGroup),
                configuration: .init(timeout: .init(connect: .milliseconds(100), read: .milliseconds(150)))
            )

            defer {
                XCTAssertNoThrow(try httpClient.syncShutdown())
            }

            let request = HTTPClientRequest(url: url)
            let start = NIODeadline.now()
            await XCTAssertThrowsError(try await httpClient.execute(request, deadline: .now() + .seconds(30))) {
                XCTAssertEqualTypeAndValue($0, HTTPClientError.connectTimeout)
                let end = NIODeadline.now()
                let duration = end - start

                // We give ourselves 10x slack in order to be confident that even on slow machines this assertion passes.
                // It's 30x smaller than our other timeout though.
                XCTAssertLessThan(duration, .seconds(1))
            }
        }
    }

    func testSelfSignedCertificateIsRejectedWithCorrectErrorIfRequestDeadlineIsExceeded() {
        XCTAsyncTest(timeout: 5) {
            /// key + cert was created with the follwing command:
            /// openssl req -x509 -newkey rsa:4096 -keyout self_signed_key.pem -out self_signed_cert.pem -sha256 -days 99999 -nodes -subj '/CN=localhost'
            let certPath = Bundle.module.path(forResource: "self_signed_cert", ofType: "pem")!
            let keyPath = Bundle.module.path(forResource: "self_signed_key", ofType: "pem")!
            let key = try NIOSSLPrivateKey(file: keyPath, format: .pem)
            let configuration = TLSConfiguration.makeServerConfiguration(
                certificateChain: try NIOSSLCertificate.fromPEMFile(certPath).map { .certificate($0) },
                privateKey: .privateKey(key)
            )
            let sslContext = try NIOSSLContext(configuration: configuration)
            let serverGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
            defer { XCTAssertNoThrow(try serverGroup.syncShutdownGracefully()) }
            let server = ServerBootstrap(group: serverGroup)
                .childChannelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: sslContext))
                    }
                }
            let serverChannel = try await server.bind(host: "localhost", port: 0).get()
            defer { XCTAssertNoThrow(try serverChannel.close().wait()) }
            let port = serverChannel.localAddress!.port!

            let config = HTTPClient.Configuration()
                .enableFastFailureModeForTesting()

            let localClient = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
            defer { XCTAssertNoThrow(try localClient.syncShutdown()) }
            let request = HTTPClientRequest(url: "https://localhost:\(port)")
            await XCTAssertThrowsError(try await localClient.execute(request, deadline: .now() + .seconds(2))) {
                error in
                #if canImport(Network)
                guard let nwTLSError = error as? HTTPClient.NWTLSError else {
                    XCTFail("could not cast \(error) of type \(type(of: error)) to \(HTTPClient.NWTLSError.self)")
                    return
                }
                XCTAssertEqual(nwTLSError.status, errSSLBadCert, "unexpected tls error: \(nwTLSError)")
                #else
                guard let sslError = error as? NIOSSLError,
                    case .handshakeFailed(.sslError) = sslError
                else {
                    XCTFail("unexpected error \(error)")
                    return
                }
                #endif
            }
        }
    }

    func testDnsOverride() {
        XCTAsyncTest(timeout: 5) {
            // key + cert was created with the following code (depends on swift-certificates)
            // ```
            // import X509
            // import CryptoKit
            // import Foundation
            //
            // let privateKey = P384.Signing.PrivateKey()
            // let name = try DistinguishedName {
            //     OrganizationName("Self Signed")
            //     CommonName("localhost")
            // }
            // let certificate = try Certificate(
            //     version: .v3,
            //     serialNumber: .init(),
            //     publicKey: .init(privateKey.publicKey),
            //     notValidBefore: Date(),
            //     notValidAfter: Date().advanced(by: 365 * 24 * 3600),
            //     issuer: name,
            //     subject: name,
            //     signatureAlgorithm: .ecdsaWithSHA384,
            //     extensions: try .init {
            //         SubjectAlternativeNames([.dnsName("example.com")])
            //         try ExtendedKeyUsage([.serverAuth])
            //     },
            //     issuerPrivateKey: .init(privateKey)
            // )
            // ```
            let certPath = Bundle.module.path(forResource: "example.com.cert", ofType: "pem")!
            let keyPath = Bundle.module.path(forResource: "example.com.private-key", ofType: "pem")!
            let key = try NIOSSLPrivateKey(file: keyPath, format: .pem)
            let localhostCert = try NIOSSLCertificate.fromPEMFile(certPath)
            let configuration = TLSConfiguration.makeServerConfiguration(
                certificateChain: localhostCert.map { .certificate($0) },
                privateKey: .privateKey(key)
            )
            let bin = HTTPBin(.http2(tlsConfiguration: configuration))
            defer { XCTAssertNoThrow(try bin.shutdown()) }

            var config = HTTPClient.Configuration()
                .enableFastFailureModeForTesting()
            var tlsConfig = TLSConfiguration.makeClientConfiguration()

            tlsConfig.trustRoots = .certificates(localhostCert)
            config.tlsConfiguration = tlsConfig
            // this is the actual configuration under test
            config.dnsOverride = ["example.com": "localhost"]

            let localClient = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
            defer { XCTAssertNoThrow(try localClient.syncShutdown()) }
            let request = HTTPClientRequest(url: "https://example.com:\(bin.port)/echohostheader")
            let response = await XCTAssertNoThrowWithResult(
                try await localClient.execute(request, deadline: .now() + .seconds(2))
            )
            XCTAssertEqual(response?.status, .ok)
            XCTAssertEqual(response?.version, .http2)
            var body = try await response?.body.collect(upTo: 1024)
            let readableBytes = body?.readableBytes ?? 0
            let responseInfo = try body?.readJSONDecodable(RequestInfo.self, length: readableBytes)
            XCTAssertEqual(responseInfo?.data, "example.com\(bin.port == 443 ? "" : ":\(bin.port)")")
        }
    }

    func testInvalidURL() {
        XCTAsyncTest(timeout: 5) {
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "")  // invalid URL

            await XCTAssertThrowsError(
                try await client.execute(request, deadline: .now() + .seconds(2), logger: logger)
            ) {
                XCTAssertEqual($0 as? HTTPClientError, .invalidURL)
            }
        }
    }

    func testInsanelyHighConcurrentHTTP1ConnectionLimitDoesNotCrash() async throws {
        let bin = HTTPBin(.http1_1(compress: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var httpClientConfig = HTTPClient.Configuration()
        httpClientConfig.connectionPool = .init(
            idleTimeout: .hours(1),
            concurrentHTTP1ConnectionsPerHostSoftLimit: Int.max
        )
        httpClientConfig.timeout = .init(connect: .seconds(10), read: .seconds(100), write: .seconds(100))

        let httpClient = HTTPClient(eventLoopGroupProvider: .shared(self.clientGroup), configuration: httpClientConfig)
        defer { XCTAssertNoThrow(try httpClient.syncShutdown()) }

        let request = HTTPClientRequest(url: "http://localhost:\(bin.port)")
        _ = try await httpClient.execute(request, deadline: .now() + .seconds(2))
    }

    func testRedirectChangesHostHeader() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://127.0.0.1:\(bin.port)/redirect/target")
            let redirectURL = "https://localhost:\(bin.port)/echohostheader"
            request.headers.replaceOrAdd(
                name: "X-Target-Redirect-URL",
                value: redirectURL
            )

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else {
                return
            }
            guard let body = await XCTAssertNoThrowWithResult(try await response.body.collect(upTo: 1024)) else {
                return
            }
            var maybeRequestInfo: RequestInfo?
            XCTAssertNoThrow(maybeRequestInfo = try JSONDecoder().decode(RequestInfo.self, from: body))
            guard let requestInfo = maybeRequestInfo else { return }

            XCTAssertEqual(response.url?.absoluteString, redirectURL)
            XCTAssertEqual(response.history.map(\.request.url), [request.url, redirectURL])
            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.version, .http2)
            XCTAssertEqual(requestInfo.data, "localhost:\(bin.port)")
        }
    }

    func testShutdown() {
        XCTAsyncTest {
            let client = makeDefaultHTTPClient()
            try await client.shutdown()
            await XCTAssertThrowsError(try await client.shutdown()) { error in
                XCTAssertEqualTypeAndValue(error, HTTPClientError.alreadyShutdown)
            }
        }
    }

    /// Regression test for https://github.com/swift-server/async-http-client/issues/612
    func testCancelingBodyDoesNotCrash() {
        XCTAsyncTest {
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let bin = HTTPBin(.http2(compress: true))
            defer { XCTAssertNoThrow(try bin.shutdown()) }

            let request = HTTPClientRequest(url: "https://127.0.0.1:\(bin.port)/mega-chunked")
            let response = try await client.execute(request, deadline: .now() + .seconds(10))

            await XCTAssertThrowsError(try await response.body.collect(upTo: 100)) { error in
                XCTAssert(error is NIOTooManyBytesError)
            }
        }
    }

    func testAsyncSequenceReuse() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false)) { _ in HTTPEchoHandler() }
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/")
            request.method = .POST
            request.body = .stream(
                [
                    ByteBuffer(string: "1"),
                    ByteBuffer(string: "2"),
                    ByteBuffer(string: "34"),
                ].async,
                length: .unknown
            )

            guard
                let response1 = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response1.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response1.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))

            guard
                let response2 = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            XCTAssertEqual(response2.headers["content-length"], [])
            guard
                let body = await XCTAssertNoThrowWithResult(
                    try await response2.body.collect(upTo: 1024)
                )
            else { return }
            XCTAssertEqual(body, ByteBuffer(string: "1234"))
        }
    }

    func testRejectsInvalidCharactersInHeaderFieldNames_http1() {
        self._rejectsInvalidCharactersInHeaderFieldNames(mode: .http1_1(ssl: true))
    }

    func testRejectsInvalidCharactersInHeaderFieldNames_http2() {
        self._rejectsInvalidCharactersInHeaderFieldNames(mode: .http2(compress: false))
    }

    private func _rejectsInvalidCharactersInHeaderFieldNames(mode: HTTPBin<HTTPBinHandler>.Mode) {
        XCTAsyncTest {
            let bin = HTTPBin(mode)
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

            // The spec in [RFC 9110](https://httpwg.org/specs/rfc9110.html#fields.values) defines the valid
            // characters as the following:
            //
            // ```
            // field-name     = token
            //
            // token          = 1*tchar
            //
            // tchar          = "!" / "#" / "$" / "%" / "&" / "'" / "*"
            //                / "+" / "-" / "." / "^" / "_" / "`" / "|" / "~"
            //                / DIGIT / ALPHA
            //                ; any VCHAR, except delimiters
            let weirdAllowedFieldName = "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
            request.headers.add(name: weirdAllowedFieldName, value: "present")

            // This should work fine.
            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else {
                return
            }

            XCTAssertEqual(response.status, .ok)

            // Now, let's confirm all other bytes are rejected. We want to stay within the ASCII space as the HTTPHeaders type will forbid anything else.
            for byte in UInt8(0)...UInt8(127) {
                // Skip bytes that we already believe are allowed.
                if weirdAllowedFieldName.utf8.contains(byte) {
                    continue
                }
                let forbiddenFieldName = weirdAllowedFieldName + String(decoding: [byte], as: UTF8.self)

                var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
                request.headers.add(name: forbiddenFieldName, value: "present")

                await XCTAssertThrowsError(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                ) { error in
                    XCTAssertEqual(error as? HTTPClientError, .invalidHeaderFieldNames([forbiddenFieldName]))
                }
            }

            // `token = 1*tchar`, so the empty name is rejected too. The loop above always appends
            // a byte to an allowed name, so it never tries the empty one.
            request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
            request.headers.add(name: "", value: "present")

            await XCTAssertThrowsError(
                try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
            ) { error in
                XCTAssertEqual(error as? HTTPClientError, .invalidHeaderFieldNames([""]))
            }
        }
    }

    func testRejectsInvalidCharactersInHeaderFieldValues_http1() {
        self._rejectsInvalidCharactersInHeaderFieldValues(mode: .http1_1(ssl: true))
    }

    func testRejectsInvalidCharactersInHeaderFieldValues_http2() {
        self._rejectsInvalidCharactersInHeaderFieldValues(mode: .http2(compress: false))
    }

    private func _rejectsInvalidCharactersInHeaderFieldValues(mode: HTTPBin<HTTPBinHandler>.Mode) {
        XCTAsyncTest {
            let bin = HTTPBin(mode)
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

            // We reject all ASCII control characters except HTAB and tolerate everything else.
            let weirdAllowedFieldValue =
                "!\" \t#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"

            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
            request.headers.add(name: "Weird-Value", value: weirdAllowedFieldValue)

            // This should work fine.
            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else {
                return
            }

            XCTAssertEqual(response.status, .ok)

            // Now, let's confirm all other bytes in the ASCII range ar rejected
            for byte in UInt8(0)...UInt8(127) {
                // Skip bytes that we already believe are allowed.
                if weirdAllowedFieldValue.utf8.contains(byte) {
                    continue
                }
                let forbiddenFieldValue = weirdAllowedFieldValue + String(decoding: [byte], as: UTF8.self)

                var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
                request.headers.add(name: "Weird-Value", value: forbiddenFieldValue)

                await XCTAssertThrowsError(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                ) { error in
                    XCTAssertEqual(error as? HTTPClientError, .invalidHeaderFieldValues([forbiddenFieldValue]))
                }
            }

            // All the bytes outside the ASCII range are fine though.
            for byte in UInt8(128)...UInt8(255) {
                let evenWeirderAllowedValue = weirdAllowedFieldValue + String(decoding: [byte], as: UTF8.self)

                var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/get")
                request.headers.add(name: "Weird-Value", value: evenWeirderAllowedValue)

                // This should work fine.
                guard
                    let response = await XCTAssertNoThrowWithResult(
                        try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                    )
                else {
                    return
                }

                XCTAssertEqual(response.status, .ok)
            }
        }
    }

    func testUsingGetMethodInsteadOfWait() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let request = try HTTPClient.Request(url: "https://localhost:\(bin.port)/get")

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request: request).get()
                )
            else {
                return
            }

            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.version, .http2)
        }
    }

    func testSimpleContentLengthErrorNoBody() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))
            let request = HTTPClientRequest(url: "https://localhost:\(bin.port)/content-length-without-body")
            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }
            await XCTAssertThrowsError(
                try await response.body.collect(upTo: 3)
            ) {
                XCTAssertEqualTypeAndValue($0, NIOTooManyBytesError(maxBytes: 3))
            }
        }
    }

    // MARK: - POST to GET conversion on redirects

    @available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
    private func _testPostConvertedToGetOnRedirect(
        statusPath: String,
        expectedStatus: HTTPResponseStatus
    ) {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)\(statusPath)")
            request.method = .POST
            request.body = .bytes(ByteBuffer(string: "test body"))

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }

            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.history.count, 2, "Expected 2 entries in history for \(statusPath)")
            XCTAssertEqual(
                response.history[0].request.method,
                .POST,
                "Original request should be POST for \(statusPath)"
            )
            XCTAssertEqual(
                response.history[1].request.method,
                .GET,
                "Redirected request should be converted to GET for \(statusPath)"
            )
            XCTAssertEqual(
                response.history[0].responseHead.status,
                expectedStatus,
                "Expected \(expectedStatus) for \(statusPath)"
            )
        }
    }

    func testPostConvertedToGetOn301Redirect() {
        self._testPostConvertedToGetOnRedirect(
            statusPath: "/redirect/301",
            expectedStatus: .movedPermanently
        )
    }

    func testPostConvertedToGetOn302Redirect() {
        self._testPostConvertedToGetOnRedirect(
            statusPath: "/redirect/302",
            expectedStatus: .found
        )
    }

    func testPostConvertedToGetOn303Redirect() {
        self._testPostConvertedToGetOnRedirect(
            statusPath: "/redirect/303",
            expectedStatus: .seeOther
        )
    }

    func testGetMethodUnchangedOnRedirect() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            let client = makeDefaultHTTPClient()
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

            // Test that non-POST methods remain unchanged
            let requestGet = HTTPClientRequest(url: "https://localhost:\(bin.port)/redirect/302")

            guard
                let responseGet = await XCTAssertNoThrowWithResult(
                    try await client.execute(requestGet, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }

            XCTAssertEqual(responseGet.status, .ok)
            XCTAssertEqual(responseGet.history.count, 2)
            XCTAssertEqual(responseGet.history[0].request.method, .GET, "Original request should be GET")
            XCTAssertEqual(responseGet.history[1].request.method, .GET, "Redirected request should remain GET")
        }
    }

    func testRedirectPreservesPerRequestTLSConfiguration() {
        XCTAsyncTest {
            let bin = HTTPBin(.http2(compress: false))
            defer { XCTAssertNoThrow(try bin.shutdown()) }
            // No client-level TLS configuration: default verification rejects HTTPBin's self-signed certificate,
            // so the redirected request only succeeds if the per-request configuration is carried over.
            let client = HTTPClient(eventLoopGroupProvider: .singleton)
            defer { XCTAssertNoThrow(try client.syncShutdown()) }
            let logger = Logger(label: "HTTPClient", factory: StreamLogHandler.standardOutput(label:))

            var request = HTTPClientRequest(url: "https://localhost:\(bin.port)/redirect/302")
            var tlsConfiguration = TLSConfiguration.makeClientConfiguration()
            tlsConfiguration.certificateVerification = .none
            request.tlsConfiguration = tlsConfiguration

            guard
                let response = await XCTAssertNoThrowWithResult(
                    try await client.execute(request, deadline: .now() + .seconds(10), logger: logger)
                )
            else { return }

            XCTAssertEqual(response.status, .ok)
            XCTAssertEqual(response.history.count, 2)
        }
    }

    // MARK: - Integration tests: local address binding

    func testLocalAddressBinding_configLevel() async throws {
        // On Linux, 127.0.0.0/8 all route to loopback, so we can use a
        // non-default address to prove the bind actually happened.
        #if os(Linux)
        let localAddress = "127.0.0.127"
        #else
        let localAddress = "127.0.0.1"
        #endif

        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = localAddress

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-ip")
        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, localAddress)
    }

    func testLocalAddressBinding_perRequest() async throws {
        #if os(Linux)
        let localAddress = "127.0.0.127"
        #else
        let localAddress = "127.0.0.1"
        #endif

        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-ip")
        request.localAddress = localAddress

        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, localAddress)
    }

    func testLocalAddressBinding_perRequestOverridesConfig() async throws {
        #if os(Linux)
        let localAddress = "127.0.0.127"
        #else
        let localAddress = "127.0.0.1"
        #endif

        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-ip")
        request.localAddress = localAddress

        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, localAddress)
    }

    func testLocalAddressBinding_invalidAddress() async throws {
        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "not-a-valid-ip"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let request = HTTPClientRequest(url: "http://127.0.0.1/ok")
        do {
            _ = try await client.execute(request, deadline: .now() + .seconds(10))
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertEqual(error as? HTTPClientError, .invalidLocalAddress)
        }
    }

    func testLocalAddressBinding_withTLS() async throws {
        #if os(Linux)
        let localAddress = "127.0.0.127"
        #else
        let localAddress = "127.0.0.1"
        #endif

        let bin = HTTPBin(.http2(compress: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.tlsConfiguration = .clientDefault
        config.tlsConfiguration?.certificateVerification = .none
        config.localAddress = localAddress

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let request = HTTPClientRequest(url: "https://127.0.0.1:\(bin.port)/echo-client-ip")
        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, localAddress)
    }

    // MARK: - Integration tests: local port binding

    func testLocalPortBinding_perRequest() async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let localPort = try reserveEphemeralPort()

        let config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
        request.localAddress = "127.0.0.1"
        request.localPort = localPort

        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, "\(localPort)")
    }

    func testLocalPortBinding_defaultsToEphemeralPort() async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        let request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        let boundPort = requestInfo.flatMap { Int($0.data) }
        XCTAssertNotNil(boundPort)
        XCTAssertNotEqual(boundPort, 0)
    }

    func testLocalPortBinding_withTLS() async throws {
        let bin = HTTPBin(.http2(compress: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let localPort = try reserveEphemeralPort()

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.tlsConfiguration = .clientDefault
        config.tlsConfiguration?.certificateVerification = .none
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "https://127.0.0.1:\(bin.port)/echo-client-port")
        request.localPort = localPort
        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, "\(localPort)")
    }

    func testLocalPortBinding_portAlreadyInUseFailsRequest() async throws {
        // Keep a listener on the port so that binding the client socket to it fails.
        let blocker = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .bind(host: "127.0.0.1", port: 0)
            .get()
        defer { XCTAssertNoThrow(try blocker.close().wait()) }
        let localPort = blocker.localAddress!.port!

        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
        request.localPort = localPort
        await XCTAssertThrowsError(try await client.execute(request, deadline: .now() + .seconds(10)))
    }

    func testLocalPortBinding_outOfRangePort() async throws {
        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1/ok")
        request.localPort = 100_000
        do {
            _ = try await client.execute(request, deadline: .now() + .seconds(10))
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertEqual(error as? HTTPClientError, .invalidLocalPort)
        }
    }

    func testLocalPortBinding_outOfRangePortWithTLS() async throws {
        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "https://127.0.0.1/ok")
        request.localPort = -1
        do {
            _ = try await client.execute(request, deadline: .now() + .seconds(10))
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertEqual(error as? HTTPClientError, .invalidLocalPort)
        }
    }

    func testLocalPortBinding_portWithoutLocalAddressFails() async throws {
        let config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        for url in ["http://127.0.0.1/ok", "https://127.0.0.1/ok"] {
            var request = HTTPClientRequest(url: url)
            request.localPort = 12345
            do {
                _ = try await client.execute(request, deadline: .now() + .seconds(10))
                XCTFail("Expected error to be thrown")
            } catch {
                XCTAssertEqual(error as? HTTPClientError, .localPortRequiresLocalAddress)
            }
        }
    }

    func testLocalPortBinding_zeroPortWithoutLocalAddressIsAllowed() async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
        request.localPort = 0
        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)
    }

    /// Binds an explicit local port using the given event loop group, so that both the NIOPosix
    /// and the NIOTransportServices code paths are covered regardless of the platform default.
    private func assertBindsLocalPort(using group: EventLoopGroup) async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let localPort = try reserveEphemeralPort()

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .shared(group), configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
        request.localPort = localPort

        let response = try await client.execute(request, deadline: .now() + .seconds(10))
        XCTAssertEqual(response.status, .ok)

        var body = try await response.body.collect(upTo: 1024)
        let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
        XCTAssertEqual(requestInfo?.data, "\(localPort)")
    }

    func testLocalPortBinding_withNIOPosixEventLoopGroup() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        do {
            try await self.assertBindsLocalPort(using: group)
        } catch {
            try await group.shutdownGracefully()
            throw error
        }
        try await group.shutdownGracefully()
    }

    #if canImport(Network)
    func testLocalPortBinding_withNIOTransportServicesEventLoopGroup() async throws {
        guard #available(macOS 10.14, iOS 12.0, tvOS 12.0, watchOS 6.0, *) else { return }
        let group = NIOTSEventLoopGroup(loopCount: 1, defaultQoS: .default)
        do {
            try await self.assertBindsLocalPort(using: group)
        } catch {
            try await group.shutdownGracefully()
            throw error
        }
        try await group.shutdownGracefully()
    }
    #endif

    func testLocalPortBinding_concurrentRequestsWithSamePortShareOneConnection() async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let localPort = try reserveEphemeralPort()

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        // Without a limit of one connection, these would dial in parallel and all but the first
        // would fail to bind the port.
        let ports = try await withThrowingTaskGroup(of: String?.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
                    request.localPort = localPort

                    let response = try await client.execute(request, deadline: .now() + .seconds(10))
                    XCTAssertEqual(response.status, .ok)

                    var body = try await response.body.collect(upTo: 1024)
                    let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
                    return requestInfo?.data
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(ports, Array(repeating: "\(localPort)", count: 10))
    }

    func testLocalPortBinding_differentPortsPerRequestOnSameClient() async throws {
        let bin = HTTPBin(.http1_1(ssl: false))
        defer { XCTAssertNoThrow(try bin.shutdown()) }

        let portA = try reserveEphemeralPort()
        let portB = try reserveEphemeralPort()
        XCTAssertNotEqual(portA, portB)

        var config = HTTPClient.Configuration()
            .enableFastFailureModeForTesting()
        config.localAddress = "127.0.0.1"

        let client = HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
        defer { XCTAssertNoThrow(try client.syncShutdown()) }

        // A repeated port reuses the pooled keep-alive connection; a different port is pooled
        // separately and so gets its own connection bound to that port.
        for port in [portA, portA, portB] {
            var request = HTTPClientRequest(url: "http://127.0.0.1:\(bin.port)/echo-client-port")
            request.localPort = port

            let response = try await client.execute(request, deadline: .now() + .seconds(10))
            XCTAssertEqual(response.status, .ok)

            var body = try await response.body.collect(upTo: 1024)
            let requestInfo = try body.readJSONDecodable(RequestInfo.self, length: body.readableBytes)
            XCTAssertEqual(requestInfo?.data, "\(port)")
        }
    }
}

struct AnySendableSequence<Element>: @unchecked Sendable {
    private let wrapped: AnySequence<Element>
    init<WrappedSequence: Sequence & Sendable>(
        _ sequence: WrappedSequence
    ) where WrappedSequence.Element == Element {
        self.wrapped = .init(sequence)
    }
}

extension AnySendableSequence: Sequence {
    func makeIterator() -> AnySequence<Element>.Iterator {
        self.wrapped.makeIterator()
    }
}

struct AnySendableCollection<Element>: @unchecked Sendable {
    private let wrapped: AnyCollection<Element>
    init<WrappedCollection: Collection & Sendable>(
        _ collection: WrappedCollection
    ) where WrappedCollection.Element == Element {
        self.wrapped = .init(collection)
    }
}

extension AnySendableCollection: Collection {
    var startIndex: AnyCollection<Element>.Index {
        self.wrapped.startIndex
    }

    var endIndex: AnyCollection<Element>.Index {
        self.wrapped.endIndex
    }

    func index(after i: AnyIndex) -> AnyIndex {
        self.wrapped.index(after: i)
    }

    subscript(position: AnyCollection<Element>.Index) -> Element {
        self.wrapped[position]
    }
}
