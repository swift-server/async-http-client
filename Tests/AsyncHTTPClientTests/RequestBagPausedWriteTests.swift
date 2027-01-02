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
import XCTest

@testable import AsyncHTTPClient

/// A request body writer that waits on back-pressure must always see its write future complete, whatever
/// ends the request. Otherwise the code that drives the writer waits forever and keeps what it holds.
final class RequestBagPausedWriteTests: XCTestCase {
    private struct PausedUpload {
        let eventLoop: EmbeddedEventLoop
        let bag: RequestBag<UploadCountingDelegate>
        let delegate: UploadCountingDelegate
        let redirectTask: HTTPClient.Task<Void>
        /// The result of the body stream, set once the pending write completes.
        let streamResult: NIOLockedValueBox<Result<Void, any Error>?>

        func shutdown() {
            // The task that follows a redirect never runs here.
            self.redirectTask.promise.fail(HTTPClientError.cancelled)
            XCTAssertNoThrow(try self.eventLoop.syncShutdownGracefully())
        }
    }

    /// Starts a request whose second body write is pending because the executor paused the stream.
    private func makePausedUpload() throws -> PausedUpload {
        let eventLoop = EmbeddedEventLoop()
        let logger = Logger(label: "test")
        let writeSecondPart = eventLoop.makePromise(of: Void.self)
        let streamResult = NIOLockedValueBox<Result<Void, any Error>?>(nil)

        let request = try HTTPClient.Request(
            url: "https://swift.org",
            method: .POST,
            body: .stream(contentLength: 8) { writer in
                writer.write(.byteBuffer(.init(bytes: 0...3))).flatMap { _ in
                    writeSecondPart.futureResult
                }.flatMap {
                    writer.write(.byteBuffer(.init(bytes: 4...7)))
                }.always { result in
                    streamResult.withLockedValue { $0 = result }
                }
            }
        )
        let redirectTask = HTTPClient.Task<Void>(eventLoop: eventLoop, logger: logger)
        let delegate = UploadCountingDelegate(eventLoop: eventLoop)
        let bag = try RequestBag(
            request: request,
            eventLoopPreference: .delegate(on: eventLoop),
            task: .init(eventLoop: eventLoop, logger: logger),
            redirectHandler: .init(
                request: request,
                redirectState: RedirectState(
                    .follow(
                        .init(
                            max: 5,
                            allowCycles: false,
                            retainHTTPMethodAndBodyOn301: false,
                            retainHTTPMethodAndBodyOn302: false
                        )
                    ),
                    initialURL: request.url.absoluteString
                )!,
                execute: { _, _ in redirectTask }
            ),
            connectionDeadline: .now() + .seconds(30),
            requestOptions: .forTests(),
            delegate: delegate
        )

        let executor = MockRequestExecutor(eventLoop: eventLoop)
        executor.runRequest(bag)
        bag.resumeRequestBodyStream()
        bag.pauseRequestBodyStream()
        writeSecondPart.succeed(())
        XCTAssertNil(streamResult.withLockedValue { $0 }, "the second write waits on back-pressure")

        return PausedUpload(
            eventLoop: eventLoop,
            bag: bag,
            delegate: delegate,
            redirectTask: redirectTask,
            streamResult: streamResult
        )
    }

    private func assertStreamFailed(
        _ upload: PausedUpload,
        with expected: HTTPClientError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let result = upload.streamResult.withLockedValue({ $0 }) else {
            return XCTFail("the pending write never completed", file: file, line: line)
        }
        XCTAssertThrowsError(try result.get(), file: file, line: line) {
            XCTAssertEqual($0 as? HTTPClientError, expected, file: file, line: line)
        }
    }

    func testPendingWriteFailsWhenTheRequestFailsBeforeTheResponse() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.fail(HTTPClientError.cancelled)

        self.assertStreamFailed(upload, with: .cancelled)
        XCTAssertThrowsError(try upload.bag.task.futureResult.wait())
    }

    func testPendingWriteFailsWhenTheRequestFailsWhileTheHeadIsConsumed() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(.init(version: .http1_1, status: .ok))
        XCTAssertNotNil(upload.delegate.backpressurePromise)
        upload.bag.fail(HTTPClientError.readTimeout)

        self.assertStreamFailed(upload, with: .readTimeout)
        XCTAssertNoThrow(try XCTUnwrap(upload.delegate.backpressurePromise).succeed(()))
        XCTAssertThrowsError(try upload.bag.task.futureResult.wait())
    }

    func testPendingWriteFailsWhenTheRequestFailsWhileWaitingForTheBody() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(.init(version: .http1_1, status: .ok))
        XCTAssertNoThrow(try XCTUnwrap(upload.delegate.backpressurePromise).succeed(()))
        upload.bag.fail(HTTPClientError.remoteConnectionClosed)

        self.assertStreamFailed(upload, with: .remoteConnectionClosed)
        XCTAssertThrowsError(try upload.bag.task.futureResult.wait())
    }

    func testPendingWriteFailsWhenTheConnectionFailsWhileTheLastPartIsConsumed() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(.init(version: .http1_1, status: .ok))
        upload.bag.receiveResponseEnd([ByteBuffer(string: "done")], trailers: nil)
        upload.bag.fail(HTTPClientError.remoteConnectionClosed)
        XCTAssertNoThrow(try XCTUnwrap(upload.delegate.backpressurePromise).succeed(()))

        self.assertStreamFailed(upload, with: .remoteConnectionClosed)
        XCTAssertThrowsError(try upload.bag.task.futureResult.wait())
    }

    func testPendingWriteFailsWhenTheDelegateFailsTheHead() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(.init(version: .http1_1, status: .ok))
        XCTAssertNoThrow(try XCTUnwrap(upload.delegate.backpressurePromise).fail(HTTPClientError.invalidProxyResponse))

        self.assertStreamFailed(upload, with: .invalidProxyResponse)
        XCTAssertThrowsError(try upload.bag.task.futureResult.wait())
    }

    func testPendingWriteFailsWhenARedirectWithASmallBodyIsFollowed() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(
            .init(
                version: .http1_1,
                status: .movedPermanently,
                headers: ["content-length": "0", "location": "https://swift.org/sswg"]
            )
        )

        self.assertStreamFailed(upload, with: .cancelled)
    }

    func testPendingWriteFailsWhenARedirectWithALargeBodyIsFollowed() throws {
        let upload = try self.makePausedUpload()
        defer { upload.shutdown() }

        upload.bag.receiveResponseHead(
            .init(
                version: .http1_1,
                status: .movedPermanently,
                headers: ["content-length": "4096", "location": "https://swift.org/sswg"]
            )
        )

        self.assertStreamFailed(upload, with: .cancelled)
    }
}
