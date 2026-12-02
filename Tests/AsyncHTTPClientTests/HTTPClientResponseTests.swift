//===----------------------------------------------------------------------===//
//
// This source file is part of the AsyncHTTPClient open source project
//
// Copyright (c) 2023 Apple Inc. and the AsyncHTTPClient project authors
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
import NIOHTTP1
import NIOHTTPCompression
import XCTest

@testable import AsyncHTTPClient

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
final class HTTPClientResponseTests: XCTestCase {
    func testSimpleResponse() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "1025"],
            status: .ok
        )
        XCTAssertEqual(response, 1025)
    }

    func testSimpleResponseNotModified() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "1025"],
            status: .notModified
        )
        XCTAssertEqual(response, 0)
    }

    func testSimpleResponseHeadRequestMethod() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .HEAD,
            headers: ["content-length": "1025"],
            status: .ok
        )
        XCTAssertEqual(response, 0)
    }

    func testResponseNoContentLengthHeader() {
        let response = HTTPClientResponse.expectedContentLength(requestMethod: .GET, headers: [:], status: .ok)
        XCTAssertEqual(response, nil)
    }

    func testResponseInvalidInteger() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "none"],
            status: .ok
        )
        XCTAssertEqual(response, nil)
    }

    func testSuccessfulConnectResponse() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .CONNECT,
            headers: ["content-length": "7"],
            status: .created
        )
        XCTAssertEqual(response, 0)
    }

    func testRejectedConnectResponse() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .CONNECT,
            headers: ["content-length": "7"],
            status: .forbidden
        )
        XCTAssertEqual(response, nil)
    }

    func testSimpleResponseSwitchingProtocols() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "5"],
            status: .switchingProtocols
        )
        XCTAssertEqual(response, 0)
    }

    func testSimpleResponseNoContent() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "5000"],
            status: .noContent
        )
        XCTAssertEqual(response, 0)
    }

    func testResponseTransferEncodingWinsOverContentLength() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["transfer-encoding": "chunked", "content-length": "5"],
            status: .ok
        )
        XCTAssertEqual(response, nil)
    }

    func testResponseRepeatedContentLength() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "300, 300"],
            status: .ok
        )
        XCTAssertEqual(response, 300)
    }

    func testResponseIdentityContentEncodingWhenDecompressing() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-encoding": "Identity", "content-length": "300"],
            status: .ok,
            decompression: .enabled(limit: .none)
        )
        XCTAssertEqual(response, 300)
    }

    func testResponseWithoutContentEncodingWhenDecompressing() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-length": "300"],
            status: .ok,
            decompression: .enabled(limit: .none)
        )
        XCTAssertEqual(response, 300)
    }

    func testResponseGzipContentEncodingWithoutDecompression() {
        let response = HTTPClientResponse.expectedContentLength(
            requestMethod: .GET,
            headers: ["content-encoding": "gzip", "content-length": "300"],
            status: .ok
        )
        XCTAssertEqual(response, 300)
    }

    func testBodyLength() {
        XCTAssertEqual(HTTPClientResponse.Body().length, .known(Int64(0)))
        XCTAssertEqual(HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).length, .known(Int64(5)))
        XCTAssertEqual(HTTPClientResponse.Body.stream(EmptyCollection<ByteBuffer>().async).length, .unknown)
    }

    func testCollectAcceptsABodyOfExactlyTheLimit() async throws {
        let body = try await HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).collect(upTo: 5)
        XCTAssertEqual(body, ByteBuffer(string: "hello"))
    }
}

extension HTTPClientResponse {
    fileprivate static func expectedContentLength(
        requestMethod: HTTPMethod,
        headers: HTTPHeaders,
        status: HTTPResponseStatus,
        decompression: HTTPClient.Decompression = .disabled
    ) -> Int64? {
        HTTPClientBodyLength(responseTo: requestMethod, status: status, headers: headers, decompression: decompression)
            .knownCount
    }
}
