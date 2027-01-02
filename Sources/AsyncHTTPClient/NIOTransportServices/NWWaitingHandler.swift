//===----------------------------------------------------------------------===//
//
// This source file is part of the AsyncHTTPClient open source project
//
// Copyright (c) 2022 Apple Inc. and the AsyncHTTPClient project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of AsyncHTTPClient project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

#if canImport(Network)
import Network
import NIOConcurrencyHelpers
import NIOCore
import NIOHTTP1
import NIOTransportServices

@available(OSX 10.14, iOS 12.0, tvOS 12.0, watchOS 6.0, *)
final class NWWaitingHandler<Requester: HTTPConnectionRequester>: ChannelInboundHandler {
    typealias InboundIn = Any
    typealias InboundOut = Any

    private var requester: Requester
    private let connectionID: HTTPConnectionPool.Connection.ID
    private let permanentFailure: NIOLockedValueBox<Error?>?

    /// - Parameter permanentFailure: When set, a waiting error that a new attempt would get again (see
    ///   `HTTPConnectionPool.isPermanentConnectionFailure`) is stored here and the channel is closed, so the
    ///   connection attempt fails at once instead of waiting for the connect timeout.
    init(
        requester: Requester,
        connectionID: HTTPConnectionPool.Connection.ID,
        permanentFailure: NIOLockedValueBox<Error?>? = nil
    ) {
        self.requester = requester
        self.connectionID = connectionID
        self.permanentFailure = permanentFailure
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let waitingEvent = event as? NIOTSNetworkEvents.WaitingForConnectivity {
            let error = HTTPClient.NWErrorHandler.translateError(waitingEvent.transientError)
            self.requester.waitingForConnectivity(self.connectionID, error: error)

            // A refused certificate puts the connection in the waiting state, where Network.framework does
            // not try again on its own until the network changes.
            if let permanentFailure = self.permanentFailure, HTTPConnectionPool.isPermanentConnectionFailure(error) {
                permanentFailure.withLockedValue { $0 = error }
                context.close(promise: nil)
                return
            }
        }
        context.fireUserInboundEventTriggered(event)
    }
}
#endif
