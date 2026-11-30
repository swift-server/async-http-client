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

/// The length of an HTTP message body.
public struct HTTPClientBodyLength: Sendable, Equatable {
    /// The size of the body is not known in advance.
    public static let unknown: Self = .init(storage: .unknown)

    /// The size of the body is known and exactly `count` bytes.
    @available(*, deprecated, message: "Use `known(_ count: Int64)` with an explicit Int64 argument instead")
    @_disfavoredOverload
    public static func known(_ count: Int) -> Self {
        .init(storage: .known(Int64(count)))
    }

    /// The size of the body is known and exactly `count` bytes.
    public static func known(_ count: Int64) -> Self {
        .init(storage: .known(count))
    }

    /// The number of bytes in the body, or `nil` if the length is ``unknown``.
    public var knownCount: Int64? {
        switch self.storage {
        case .unknown: nil
        case .known(let count): count
        }
    }

    @usableFromInline
    internal var storage: RequestBodyLength
}
