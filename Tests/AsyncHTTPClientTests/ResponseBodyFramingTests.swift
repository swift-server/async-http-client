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

import NIOHTTP1
import Testing

@testable import AsyncHTTPClient

@Suite
struct ResponseBodyFramingTests {
    @Test func headResponseHasNoBody() {
        let framing = ResponseBodyFraming.response(to: .HEAD, headers: ["content-length": "1025"])
        #expect(framing == .noBody)
    }

    @Test func connectResponseHasNoBody() {
        let framing = ResponseBodyFraming.response(to: .CONNECT, headers: ["transfer-encoding": "chunked"])
        #expect(framing == .noBody)
    }

    @Test func switchingProtocolsResponseHasNoBody() {
        let framing = ResponseBodyFraming.response(status: .switchingProtocols, headers: ["content-length": "5"])
        #expect(framing == .noBody)
    }

    @Test func noContentResponseHasNoBody() {
        let framing = ResponseBodyFraming.response(status: .noContent, headers: ["transfer-encoding": "gzip"])
        #expect(framing == .noBody)
    }

    @Test func notModifiedResponseHasNoBody() {
        let framing = ResponseBodyFraming.response(status: .notModified, headers: ["content-length": "1025"])
        #expect(framing == .noBody)
    }

    @Test func contentLengthFramesTheBody() {
        #expect(ResponseBodyFraming.response(headers: ["content-length": "1025"]) == .contentLength)
    }

    @Test func chunkedFramesTheBody() {
        #expect(ResponseBodyFraming.response(headers: ["transfer-encoding": "chunked"]) == .chunked)
    }

    @Test func chunkedIsMatchedCaseInsensitively() {
        #expect(ResponseBodyFraming.response(headers: ["transfer-encoding": "Chunked"]) == .chunked)
    }

    @Test func codingBeforeChunkedIsChunked() {
        #expect(ResponseBodyFraming.response(headers: ["transfer-encoding": "gzip, chunked"]) == .chunked)
    }

    @Test func codingBeforeChunkedOnASeparateFieldLineIsChunked() {
        let headers = HTTPHeaders([("transfer-encoding", "gzip"), ("transfer-encoding", "chunked")])
        #expect(ResponseBodyFraming.response(headers: headers) == .chunked)
    }

    @Test func transferEncodingWinsOverContentLength() {
        let framing = ResponseBodyFraming.response(headers: ["transfer-encoding": "chunked", "content-length": "5"])
        #expect(framing == .chunked)
    }

    @Test func emptyTransferEncodingWinsOverContentLength() {
        let framing = ResponseBodyFraming.response(headers: ["transfer-encoding": "", "content-length": "5"])
        #expect(framing == .untilClose)
    }

    @Test func rejectedConnectResponseIsFramedByItsContentLength() {
        // RFC 9112 §6.3 rule 2: "Any 2xx (Successful) response to a CONNECT request implies that the
        // connection will become a tunnel immediately after the empty line that concludes the header fields."
        let framing = ResponseBodyFraming.response(
            to: .CONNECT,
            status: .proxyAuthenticationRequired,
            headers: ["content-length": "7"]
        )
        #expect(framing == .contentLength)
    }

    @Test func bodyWithoutFramingFieldsRunsUntilClose() {
        #expect(ResponseBodyFraming.response(headers: [:]) == .untilClose)
    }

    @Test func emptyTransferEncodingRunsUntilClose() {
        // RFC 9112 §6.3 rule 4: "If a Transfer-Encoding header field is present in a response and the
        // chunked transfer coding is not the final encoding, the message body length is determined by
        // reading the connection until it is closed by the server." RFC 9110 §5.6.1.1 allows the empty list.
        #expect(ResponseBodyFraming.response(headers: ["transfer-encoding": ""]) == .untilClose)
    }

    @Test func gzipTransferEncodingIsUnsupported() {
        // RFC 9112 §7.4: "If the TE field value is empty or if no TE field is present, the only
        // acceptable transfer coding is chunked." AHC never sends TE.
        #expect(ResponseBodyFraming.response(headers: ["transfer-encoding": "gzip"]) == .unsupportedTransferEncoding)
    }

    @Test func codingAfterChunkedIsUnsupported() {
        // RFC 9112 §7.4: "If the TE field value is empty or if no TE field is present, the only
        // acceptable transfer coding is chunked." AHC never sends TE.
        let framing = ResponseBodyFraming.response(headers: ["transfer-encoding": "chunked, gzip"])
        #expect(framing == .unsupportedTransferEncoding)
    }

    @Test func repeatedChunkedIsUnsupported() {
        // RFC 9112 §6.1: "A sender MUST NOT apply the chunked transfer coding more than once to a
        // message body (i.e., chunking an already chunked message is not allowed)."
        let framing = ResponseBodyFraming.response(headers: ["transfer-encoding": "chunked, chunked"])
        #expect(framing == .unsupportedTransferEncoding)
    }
}

extension ResponseBodyFraming {
    fileprivate static func response(
        to method: HTTPMethod = .GET,
        status: HTTPResponseStatus = .ok,
        headers: HTTPHeaders
    ) -> Self {
        ResponseBodyFraming(requestMethod: method, status: status, headers: headers)
    }
}
