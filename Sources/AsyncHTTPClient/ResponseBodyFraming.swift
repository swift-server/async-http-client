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

/// How a response's body is delimited, decided from its head by RFC 9112 §6.3.
enum ResponseBodyFraming: Equatable {
    case noBody
    case contentLength
    case chunked
    case untilClose
    case unsupportedTransferEncoding

    init(requestMethod: HTTPMethod, status: HTTPResponseStatus, headers: HTTPHeaders) {
        // As per RFC 9112 §6.3 HEAD responses have no body
        if requestMethod == .HEAD {
            self = .noBody
            return
        }

        // Successful CONNECT responses have no body
        if requestMethod == .CONNECT && (200..<300).contains(status.code) {
            self = .noBody
            return
        }

        // Informational, No Content, and Not Modified statuses have no body
        switch status.code {
        case 100..<200, 204, 304:
            self = .noBody
            return
        default:
            break
        }

        if headers.contains(name: "transfer-encoding") {
            self.init(parsingTransferEncodingHeaders: headers[canonicalForm: "transfer-encoding"])
            return
        }

        if headers.contains(name: "content-length") {
            self = .contentLength
            return
        }

        self = .untilClose
    }

    private init(parsingTransferEncodingHeaders transferCodings: [Substring]) {
        guard let finalCoding = transferCodings.last else {
            self = .untilClose
            return
        }

        guard finalCoding.lowercased() == "chunked" else {
            self = .unsupportedTransferEncoding
            return
        }

        let isChunkedOnlyMentionedOnce = !transferCodings.dropLast().contains { $0.lowercased() == "chunked" }
        guard isChunkedOnlyMentionedOnce else {
            self = .unsupportedTransferEncoding
            return
        }

        self = .chunked
    }
}
