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
import Testing

@testable import AsyncHTTPClient

@Suite
struct HTTPRequestStateMachineTransferEncodingTests {
    @Test func gzipTransferEncodingFailsTheRequest() {
        // RFC 9112 §7.4: "If the TE field value is empty or if no TE field is present, the only
        // acceptable transfer coding is chunked."
        let action = HTTPRequestStateMachine.action(receiving: .response(transferEncoding: "gzip"))
        #expect(action.failureClosingTheConnection == .unsupportedResponseTransferEncoding)
    }

    @Test func gzipTransferEncodingFailsTheRequestWhileTheRequestBodyStreams() {
        // RFC 9112 §7.4: "If the TE field value is empty or if no TE field is present, the only
        // acceptable transfer coding is chunked."
        let action = HTTPRequestStateMachine.action(
            receiving: .response(transferEncoding: "gzip"),
            inResponseTo: .POST,
            requestBody: .stream
        )
        #expect(action.failureClosingTheConnection == .unsupportedResponseTransferEncoding)
    }

    @Test func chunkedIsForwarded() {
        let head = HTTPResponseHead.response(transferEncoding: "chunked")
        #expect(
            HTTPRequestStateMachine.action(receiving: head) == .forwardResponseHead(head, pauseRequestBodyStream: false)
        )
    }

    @Test func headResponseIsForwardedWhateverItsTransferEncoding() {
        let head = HTTPResponseHead.response(transferEncoding: "gzip")
        let action = HTTPRequestStateMachine.action(receiving: head, inResponseTo: .HEAD)
        #expect(action == .forwardResponseHead(head, pauseRequestBodyStream: false))
    }
}

extension HTTPResponseHead {
    fileprivate static func response(transferEncoding: String) -> Self {
        HTTPResponseHead(version: .http1_1, status: .ok, headers: ["transfer-encoding": transferEncoding])
    }
}

extension HTTPRequestStateMachine {
    fileprivate static func action(
        receiving responseHead: HTTPResponseHead,
        inResponseTo method: HTTPMethod = .GET,
        requestBody: RequestFramingMetadata.Body = .fixedSize(0)
    ) -> Action {
        var state = HTTPRequestStateMachine(isChannelWritable: true)
        let requestHead = HTTPRequestHead(version: .http1_1, method: method, uri: "/")
        _ = state.startRequest(head: requestHead, metadata: .init(connectionClose: false, body: requestBody))
        return state.channelRead(.head(responseHead))
    }
}

extension HTTPRequestStateMachine.Action {
    fileprivate var failureClosingTheConnection: HTTPClientError? {
        if case .failRequest(let error as HTTPClientError, .close(nil)) = self { error } else { nil }
    }
}
