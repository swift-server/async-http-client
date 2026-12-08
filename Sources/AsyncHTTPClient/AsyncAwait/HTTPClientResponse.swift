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

import NIOCore
import NIOHTTP1

#if canImport(FoundationEssentials)
import struct FoundationEssentials.URL
#else
import struct Foundation.URL
#endif

/// A representation of an HTTP response for the Swift Concurrency HTTPClient API.
///
/// This object is similar to ``HTTPClient/Response``, but used for the Swift Concurrency API.
@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
public struct HTTPClientResponse: Sendable {
    /// The HTTP version on which the response was received.
    public var version: HTTPVersion

    /// The HTTP status for this response.
    public var status: HTTPResponseStatus

    /// The HTTP headers of this response.
    public var headers: HTTPHeaders

    /// The body of this HTTP response.
    public var body: Body

    /// The history of all requests and responses in redirect order.
    public var history: [HTTPClientRequestResponse]

    /// The target URL (after redirects) of the response.
    public var url: URL? {
        guard let lastRequestURL = self.history.last?.request.url else {
            return nil
        }

        return URL(string: lastRequestURL)
    }

    @inlinable public init(
        version: HTTPVersion = .http1_1,
        status: HTTPResponseStatus = .ok,
        headers: HTTPHeaders = [:],
        body: Body = Body()
    ) {
        self.version = version
        self.status = status
        self.headers = headers
        self.body = body
        self.history = []
    }

    @inlinable public init(
        version: HTTPVersion = .http1_1,
        status: HTTPResponseStatus = .ok,
        headers: HTTPHeaders = [:],
        body: Body = Body(),
        history: [HTTPClientRequestResponse] = []
    ) {
        self.version = version
        self.status = status
        self.headers = headers
        self.body = body
        self.history = history
    }

    init(
        requestMethod: HTTPMethod,
        version: HTTPVersion,
        status: HTTPResponseStatus,
        headers: HTTPHeaders,
        transaction: Transaction,
        body: TransactionBody,
        history: [HTTPClientRequestResponse],
        decompression: HTTPClient.Decompression
    ) {
        self.init(
            version: version,
            status: status,
            headers: headers,
            body: .init(
                .transaction(
                    body,
                    transaction,
                    length: HTTPClientBodyLength(
                        responseTo: requestMethod,
                        status: status,
                        headers: headers,
                        decompression: decompression
                    )
                )
            ),
            history: history
        )
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
public struct HTTPClientRequestResponse: Sendable {
    public var request: HTTPClientRequest
    public var responseHead: HTTPResponseHead

    public init(request: HTTPClientRequest, responseHead: HTTPResponseHead) {
        self.request = request
        self.responseHead = responseHead
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse {
    /// A representation of the response body for an HTTP response.
    ///
    /// The body is streamed as an `AsyncSequence` of `ByteBuffer`, where each `ByteBuffer` contains
    /// an arbitrarily large chunk of data. The boundaries between `ByteBuffer` objects in the sequence
    /// are entirely synthetic and have no semantic meaning.
    public struct Body: AsyncSequence, Sendable {
        public typealias Element = ByteBuffer
        public struct AsyncIterator: AsyncIteratorProtocol {
            @usableFromInline var storage: Storage.AsyncIterator

            @inlinable init(storage: Storage.AsyncIterator) {
                self.storage = storage
            }

            @inlinable public mutating func next() async throws -> ByteBuffer? {
                try await self.storage.next()
            }
        }

        @usableFromInline var storage: Storage

        @inlinable public func makeAsyncIterator() -> AsyncIterator {
            .init(storage: self.storage.makeAsyncIterator())
        }

        @inlinable init(storage: Storage) {
            self.storage = storage
        }

        /// The length of a response body.
        public typealias Length = HTTPClientBodyLength

        /// The number of bytes this body yields, if the response fixed it before the body began.
        ///
        /// A known length is enforced: iterating the body yields exactly that many bytes or throws.
        ///
        /// This describes the body, not the `Content-Length` header field. A response to a `HEAD` request,
        /// a successful response to a `CONNECT` request, and one with a 1xx, 204 or 304 status have a known
        /// length of 0 whatever the field says. Any other response to a `CONNECT` request, and a body that
        /// the client may decompress, have an ``HTTPClientBodyLength/unknown`` length. To forward the field
        /// itself, read it from ``HTTPClientResponse/headers``.
        ///
        /// The server chooses this value, so check it against your own limit before allocating for it.
        public var length: Length {
            switch self.storage {
            case .transaction(_, _, let length), .anyAsyncSequence(_, let length):
                length
            }
        }

        /// Accumulates `Body` of `ByteBuffer`s into a single `ByteBuffer`.
        /// - Parameters:
        ///   - maxBytes: The maximum number of bytes this method is allowed to accumulate
        /// - Throws: `NIOTooManyBytesError` if the the sequence contains more than `maxBytes`.
        /// - Returns: the number of bytes collected over time
        @inlinable public func collect(upTo maxBytes: Int) async throws -> ByteBuffer {
            if let knownCount = self.length.knownCount, knownCount > maxBytes {
                throw NIOTooManyBytesError(maxBytes: maxBytes)
            }

            /// calling collect function within here in order to ensure the correct nested type
            func collect<Body: AsyncSequence>(_ body: Body, maxBytes: Int) async throws -> ByteBuffer
            where Body.Element == ByteBuffer {
                try await body.collect(upTo: maxBytes)
            }
            return try await collect(self, maxBytes: maxBytes)
        }

        #if UnstableHTTPAPIsSupport
        public var trailers: HTTPHeaders? {
            switch self.storage {
            case .transaction(_, let transaction, _):
                return transaction.trailers

            case .anyAsyncSequence:
                return nil
            }
        }
        #endif
    }
}

extension HTTPClientBodyLength {
    init(
        responseTo requestMethod: HTTPMethod,
        status: HTTPResponseStatus,
        headers: HTTPHeaders,
        decompression: HTTPClient.Decompression
    ) {
        // RFC 9112 §6.3 rules 1 and 2: these responses have no content, whatever their framing fields say.
        if requestMethod == .HEAD || (requestMethod == .CONNECT && (200..<300).contains(status.code)) {
            self = .known(Int64(0))
            return
        }
        switch status.code {
        case 100..<200, 204, 304:
            self = .known(Int64(0))
            return
        default:
            break
        }

        // NIOHTTP1's `HTTPResponseDecoder` skips the body of every CONNECT response, not only a 2xx one,
        // so a non-2xx one can't promise its `Content-Length` until that's fixed. `Transfer-Encoding`
        // takes precedence over `Content-Length` (RFC 9112 §6.3 rule 3). The transport has already
        // rejected a malformed or contradictory value; read it as it does.
        guard requestMethod != .CONNECT,
            !headers.contains(name: "transfer-encoding"),
            !Self.mayBeDecompressed(decompression: decompression, headers: headers),
            let contentLength = headers[canonicalForm: "content-length"].first.flatMap({ Int64($0, radix: 10) })
        else {
            self = .unknown
            return
        }
        self = .known(contentLength)
    }

    private static func mayBeDecompressed(decompression: HTTPClient.Decompression, headers: HTTPHeaders) -> Bool {
        guard case .enabled = decompression else {
            return false
        }
        return headers[canonicalForm: "content-encoding"].contains { $0.lowercased() != "identity" }
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
@usableFromInline
typealias TransactionBody = NIOThrowingAsyncSequenceProducer<
    ByteBuffer,
    Error,
    NIOAsyncSequenceProducerBackPressureStrategies.HighLowWatermark,
    AnyAsyncSequenceProducerDelegate
>

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse.Body {
    @usableFromInline enum Storage: Sendable {
        case transaction(TransactionBody, Transaction, length: HTTPClientBodyLength)
        case anyAsyncSequence(AnyAsyncSequence<ByteBuffer>, length: HTTPClientBodyLength)
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse.Body.Storage: AsyncSequence {
    @usableFromInline typealias Element = ByteBuffer

    @inlinable func makeAsyncIterator() -> AsyncIterator {
        switch self {
        case .transaction(let transaction, _, _):
            return .transaction(transaction.makeAsyncIterator())
        case .anyAsyncSequence(let anyAsyncSequence, _):
            return .anyAsyncSequence(anyAsyncSequence.makeAsyncIterator())
        }
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse.Body.Storage {
    @usableFromInline enum AsyncIterator {
        case transaction(TransactionBody.AsyncIterator)
        case anyAsyncSequence(AnyAsyncSequence<ByteBuffer>.AsyncIterator)
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse.Body.Storage.AsyncIterator: AsyncIteratorProtocol {
    @inlinable mutating func next() async throws -> ByteBuffer? {
        switch self {
        case .transaction(let iterator):
            return try await iterator.next()
        case .anyAsyncSequence(var iterator):
            defer { self = .anyAsyncSequence(iterator) }
            return try await iterator.next()
        }
    }
}

@available(macOS 10.15, iOS 13.0, watchOS 6.0, tvOS 13.0, *)
extension HTTPClientResponse.Body {
    @inlinable init(_ storage: Storage) {
        self.storage = storage
    }

    public init() {
        self = .stream(EmptyCollection<ByteBuffer>().async, length: .known(Int64(0)))
    }

    @inlinable public static func stream<SequenceOfBytes>(
        _ sequenceOfBytes: SequenceOfBytes
    ) -> Self where SequenceOfBytes: AsyncSequence & Sendable, SequenceOfBytes.Element == ByteBuffer {
        .stream(sequenceOfBytes, length: .unknown)
    }

    public static func bytes(_ byteBuffer: ByteBuffer) -> Self {
        .stream(CollectionOfOne(byteBuffer).async, length: .known(Int64(byteBuffer.readableBytes)))
    }

    @inlinable static func stream<SequenceOfBytes>(
        _ sequenceOfBytes: SequenceOfBytes,
        length: Length
    ) -> Self where SequenceOfBytes: AsyncSequence & Sendable, SequenceOfBytes.Element == ByteBuffer {
        Self(storage: .anyAsyncSequence(AnyAsyncSequence(sequenceOfBytes.singleIteratorPrecondition), length: length))
    }
}

@available(*, unavailable)
extension HTTPClientResponse.Body.AsyncIterator: Sendable {}

@available(*, unavailable)
extension HTTPClientResponse.Body.Storage.AsyncIterator: Sendable {}
