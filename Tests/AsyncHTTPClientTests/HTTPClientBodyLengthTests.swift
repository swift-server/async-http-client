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

@Suite
struct HTTPClientBodyLengthTests {
    @Test func contentLengthIsTheKnownLength() {
        #expect(HTTPClientBodyLength.response(headers: ["content-length": "1025"]) == .known(Int64(1025)))
    }

    @Test func missingContentLengthIsUnknown() {
        #expect(HTTPClientBodyLength.response(headers: [:]) == .unknown)
    }

    @Test func invalidContentLengthIsUnknown() {
        #expect(HTTPClientBodyLength.response(headers: ["content-length": "none"]) == .unknown)
    }

    @Test func chunkedBodyIsUnknown() {
        #expect(HTTPClientBodyLength.response(headers: ["transfer-encoding": "chunked"]) == .unknown)
    }

    @Test func headResponseIsEmptyWhateverItsContentLength() {
        #expect(HTTPClientBodyLength.response(to: .HEAD, headers: ["content-length": "1025"]) == .known(Int64(0)))
    }

    @Test func connectResponseIsEmptyWhateverItsContentLength() {
        #expect(HTTPClientBodyLength.response(to: .CONNECT, headers: ["content-length": "7"]) == .known(Int64(0)))
    }

    @Test func rejectedConnectResponseHasAnUnknownLength() {
        let length = HTTPClientBodyLength.response(to: .CONNECT, status: .forbidden, headers: ["content-length": "7"])
        #expect(length == .unknown)
    }

    @Test func switchingProtocolsResponseIsEmptyWhateverItsContentLength() {
        let length = HTTPClientBodyLength.response(status: .switchingProtocols, headers: ["content-length": "5"])
        #expect(length == .known(Int64(0)))
    }

    @Test func noContentResponseIsEmptyWhateverItsContentLength() {
        let length = HTTPClientBodyLength.response(status: .noContent, headers: ["content-length": "5000"])
        #expect(length == .known(Int64(0)))
    }

    @Test func notModifiedResponseIsEmptyWhateverItsContentLength() {
        let length = HTTPClientBodyLength.response(status: .notModified, headers: ["content-length": "1025"])
        #expect(length == .known(Int64(0)))
    }

    @Test func gzipBodyIsUnknownWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "gzip", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .unknown)
    }

    @Test func deflateBodyIsUnknownWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "deflate", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .unknown)
    }

    @Test func contentEncodingIsMatchedCaseInsensitivelyWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "GZIP", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .unknown)
    }

    @Test func anyContentEncodingIsUnknownWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "br", "content-length": "300"],
            decompression: .enabled(limit: .none)
        )
        #expect(length == .unknown)
    }

    @Test func identityContentEncodingKeepsTheContentLengthWhenDecompressing() {
        let length = HTTPClientBodyLength.response(
            headers: ["content-encoding": "identity", "content-length": "300"],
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

    @Test func knownLengthHasAKnownCount() {
        #expect(HTTPClientBodyLength.known(Int64(5)).knownCount == 5)
    }

    @Test func unknownLengthHasNoKnownCount() {
        #expect(HTTPClientBodyLength.unknown.knownCount == nil)
    }

    @Test func bytesBodyHasTheLengthOfItsBuffer() {
        #expect(HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).length == .known(Int64(5)))
    }

    @Test func streamBodyHasAnUnknownLength() {
        #expect(HTTPClientResponse.Body.stream(EmptyCollection<ByteBuffer>().async).length == .unknown)
    }

    @Test func emptyBodyHasALengthOfZero() {
        #expect(HTTPClientResponse.Body().length == .known(Int64(0)))
    }

    @Test func requestOptionsCarryTheDecompressionSetting() {
        let options = RequestOptions.fromClientConfiguration(
            HTTPClient.Configuration(decompression: .enabled(limit: .none))
        )
        guard case .enabled = options.decompression else {
            Issue.record("expected decompression to be enabled, got \(options.decompression)")
            return
        }
    }

    @Test func collectThrowsWhenTheKnownLengthExceedsTheLimit() async {
        await #expect(throws: NIOTooManyBytesError.self) {
            try await HTTPClientResponse.Body.bytes(ByteBuffer(string: "hello")).collect(upTo: 4)
        }
    }
}
