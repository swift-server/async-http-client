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

import Atomics
import NIOCore
import NIOHTTP1
import NIOPosix
import XCTest

@testable import AsyncHTTPClient

/// A body writer that loops over `write` until its future fails must end, however the request ends while
/// it waits on back-pressure. Each test counts the writers that started and the ones that ended.
final class RequestBodyWriterEndToEndTests: XCTestCase {
    private static let chunkSize = 64 * 1024
    /// Far more than the socket buffers hold, so the writer is paused when the server stops reading.
    private static let chunkCount = 128
    private static let uploads = 20

    private final class WriterCounter: Sendable {
        private let started = ManagedAtomic(0)
        private let ended = ManagedAtomic(0)

        var counts: (started: Int, ended: Int) {
            (self.started.load(ordering: .sequentiallyConsistent), self.ended.load(ordering: .sequentiallyConsistent))
        }

        func body() -> HTTPClient.Body {
            .stream(
                contentLength: Int64(
                    RequestBodyWriterEndToEndTests.chunkSize * RequestBodyWriterEndToEndTests.chunkCount
                )
            ) {
                writer in
                self.started.wrappingIncrement(ordering: .sequentiallyConsistent)
                let chunk = ByteBuffer(repeating: 0x41, count: RequestBodyWriterEndToEndTests.chunkSize)
                func write(_ index: Int) -> EventLoopFuture<Void> {
                    let written = writer.write(.byteBuffer(chunk))
                    guard index + 1 < RequestBodyWriterEndToEndTests.chunkCount else { return written }
                    return written.flatMap { write(index + 1) }
                }
                return write(0).always { _ in
                    self.ended.wrappingIncrement(ordering: .sequentiallyConsistent)
                }
            }
        }

        /// Waits a little for the writers to end: the last write fails on the event loop after the task.
        func assertEveryWriterEnded(file: StaticString = #filePath, line: UInt = #line) {
            let deadline = NIODeadline.now() + .seconds(5)
            while self.counts.started != self.counts.ended, NIODeadline.now() < deadline {
                usleep(10_000)
            }
            let counts = self.counts
            XCTAssertGreaterThan(counts.started, 0, file: file, line: line)
            XCTAssertEqual(counts.ended, counts.started, "body writers that never ended", file: file, line: line)
        }
    }

    private var clientGroup: MultiThreadedEventLoopGroup!

    override func setUp() {
        self.clientGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    }

    override func tearDown() {
        XCTAssertNoThrow(try self.clientGroup.syncShutdownGracefully())
    }

    private func withStallingServer(_ body: (HTTPClient, Int) throws -> Void) throws {
        let bin = HTTPBin(.http1_1()) { _ in StallingUploadServerHandler() }
        defer { XCTAssertNoThrow(try bin.shutdown()) }
        let client = HTTPClient(eventLoopGroupProvider: .shared(self.clientGroup))
        defer { XCTAssertNoThrow(try client.syncShutdown()) }
        try body(client, bin.port)
    }

    func testWriterEndsWhenTheConnectionIsClosedWhileItIsPaused() throws {
        let counter = WriterCounter()
        try self.withStallingServer { client, port in
            for _ in 0..<Self.uploads {
                let request = try HTTPClient.Request(
                    url: "http://localhost:\(port)/close",
                    method: .POST,
                    body: counter.body()
                )
                XCTAssertThrowsError(try client.execute(request: request).wait())
            }
        }
        counter.assertEveryWriterEnded()
    }

    func testWriterEndsWhenTheRequestIsCancelledWhileItIsPaused() throws {
        let counter = WriterCounter()
        try self.withStallingServer { client, port in
            for _ in 0..<Self.uploads {
                let request = try HTTPClient.Request(
                    url: "http://localhost:\(port)/stall",
                    method: .POST,
                    body: counter.body()
                )
                let task = client.execute(request: request, delegate: ResponseAccumulator(request: request))
                usleep(50_000)
                task.cancel()
                XCTAssertThrowsError(try task.wait())
            }
        }
        counter.assertEveryWriterEnded()
    }

    func testWriterEndsWhenTheRequestIsRedirectedWhileItIsPaused() throws {
        let counter = WriterCounter()
        try self.withStallingServer { client, port in
            for _ in 0..<Self.uploads {
                let request = try HTTPClient.Request(
                    url: "http://localhost:\(port)/redirect",
                    method: .POST,
                    body: counter.body()
                )
                XCTAssertEqual(try client.execute(request: request).wait().status, .ok)
            }
        }
        counter.assertEveryWriterEnded()
    }
}

/// Stops reading the request body of `/close`, `/redirect` and `/stall`. After a short while it closes the
/// connection of `/close` and answers `/redirect` with a `308` to `/sink`. `/sink` reads the whole body and
/// answers `200`.
private final class StallingUploadServerHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private var isSink = false

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch self.unwrapInboundIn(data) {
        case .head(let head):
            guard head.uri != "/sink" else {
                self.isSink = true
                return
            }
            context.channel.setOption(ChannelOptions.autoRead, value: false).whenComplete { _ in }
            let uri = head.uri
            let loopBoundContext = NIOLoopBound(context, eventLoop: context.eventLoop)
            context.eventLoop.assumeIsolated().scheduleTask(in: .milliseconds(100)) {
                let context = loopBoundContext.value
                switch uri {
                case "/close":
                    context.close(promise: nil)
                case "/redirect":
                    let headers: HTTPHeaders = ["location": "/sink", "content-length": "0"]
                    context.write(
                        self.wrapOutboundOut(
                            .head(.init(version: .http1_1, status: .permanentRedirect, headers: headers))
                        ),
                        promise: nil
                    )
                    context.writeAndFlush(self.wrapOutboundOut(.end(nil)), promise: nil)
                default:
                    break
                }
            }
        case .body:
            break
        case .end:
            guard self.isSink else { return }
            let headers: HTTPHeaders = ["content-length": "0"]
            context.write(
                self.wrapOutboundOut(.head(.init(version: .http1_1, status: .ok, headers: headers))),
                promise: nil
            )
            context.writeAndFlush(self.wrapOutboundOut(.end(nil)), promise: nil)
        }
    }
}
