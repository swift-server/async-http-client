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

import NIOCore
import NIOHTTP1
import NIOHTTPCompression
import Testing

@testable import AsyncHTTPClient

@Suite
struct HTTPClientBodyLengthTests {
    @Test func successfulConnectResponseIsEmpty() {
        let length = HTTPClientBodyLength.response(to: .CONNECT, status: .created, headers: ["content-length": "7"])
        #expect(length == .known(Int64(0)))
    }

    @Test func switchingProtocolsResponseIsEmpty() {
        let length = HTTPClientBodyLength.response(status: .switchingProtocols, headers: ["content-length": "5"])
        #expect(length == .known(Int64(0)))
    }

    @Test func noContentResponseIsEmpty() {
        let length = HTTPClientBodyLength.response(status: .noContent, headers: ["content-length": "5000"])
        #expect(length == .known(Int64(0)))
    }

    @Test func transferEncodingWinsOverContentLength() {
        let length = HTTPClientBodyLength.response(headers: ["transfer-encoding": "chunked", "content-length": "5"])
        #expect(length == .unknown)
    }

    @Test func repeatedContentLengthIsReadAsOneValue() {
        #expect(HTTPClientBodyLength.response(headers: ["content-length": "300, 300"]) == .known(Int64(300)))
    }

    @Test func rejectedConnectResponseHasAnUnknownLength() {
        let length = HTTPClientBodyLength.response(to: .CONNECT, status: .forbidden, headers: ["content-length": "7"])
        #expect(length == .unknown)
    }

    @Test func identityContentEncodingKeepsTheContentLengthWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "Identity", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .known(Int64(300)))
    }

    @Test func bodyWithoutContentEncodingKeepsTheContentLengthWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .known(Int64(300)))
    }

    @Test func gzipBodyKeepsTheContentLengthWithoutDecompression() {
        let length = HTTPClientBodyLength.response(headers: ["content-encoding": "gzip", "content-length": "300"])
        #expect(length == .known(Int64(300)))
    }

    @Test func headResponseIsEmptyEvenWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            to: .HEAD,
            headers: ["content-encoding": "gzip", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .known(Int64(0)))
    }

    @Test func bytesBodyHasTheLengthOfItsBuffer() {
        #expect(HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).length == .known(Int64(5)))
    }

    @Test func collectAcceptsABodyOfExactlyTheLimit() async throws {
        let body = try await HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).collect(upTo: 5)
        #expect(body == ByteBuffer(string: "hello"))
    }

    @Test func streamBodyHasAnUnknownLength() {
        #expect(HTTPClientResponse.Body.stream(EmptyCollection<ByteBuffer>().async).length == .unknown)
    }

    @Test func emptyBodyHasALengthOfZero() {
        #expect(HTTPClientResponse.Body().length == .known(Int64(0)))
    }
}

extension HTTPClientBodyLength {
    fileprivate static func response(
        to method: HTTPMethod = .GET,
        status: HTTPResponseStatus = .ok,
        headers: HTTPHeaders,
        decompression: HTTPClient.Decompression = .disabled
    ) -> Self {
        HTTPClientBodyLength(responseTo: method, status: status, headers: headers, decompression: decompression)
    }
}
