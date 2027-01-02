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
import NIOSSL

#if canImport(Network)
import Security
#endif

#if canImport(Darwin)
import func Darwin.pow
#elseif canImport(Musl)
import func Musl.pow
#elseif canImport(Android)
import func Android.pow
#else
import func Glibc.pow
#endif

extension HTTPConnectionPool {
    /// Whether a connection attempt failed in a way that retrying the same attempt cannot fix.
    ///
    /// Such failures are reported to the waiting requests right away, as if `retryConnectionEstablishment`
    /// was `false`. They are:
    ///
    /// - A TLS handshake that the client or the server refused: a certificate that fails verification, a
    ///   host name that does not match, no common protocol version. The same server gives the same answer,
    ///   so retrying only repeats the handshake until the connect timeout and then reports a timeout.
    /// - An ALPN answer the client cannot use.
    ///
    /// A connection that is reset or closed during the handshake stays a transient failure.
    static func isPermanentConnectionFailure(_ error: Error) -> Bool {
        switch error {
        case NIOSSLError.handshakeFailed(.sslError(let errors)):
            // NIOSSL reports the peer closing the connection as a TLS error too.
            return !errors.contains(.eofDuringHandshake)
        case NIOSSLError.handshakeFailed(.invalidSNIName):
            return true
        case let error as NIOSSLExtraError:
            return error == .failedToValidateHostname || error == .serverHostnameImpossibleToMatch
                || error == .cannotUseIPAddressInSNI || error == .invalidSNIHostname
        case let error as HTTPClientError:
            return error.isServerOfferedUnsupportedApplicationProtocol
        default:
            #if canImport(Network)
            if let error = error as? HTTPClient.NWTLSError {
                return Self.permanentNetworkFrameworkTLSStatuses.contains(error.status)
            }
            #endif
            return false
        }
    }

    #if canImport(Network)
    /// The statuses of a TLS handshake on Network.framework that a new attempt would get again: a refused
    /// certificate on either side, a failed negotiation, and App Transport Security refusals.
    static let permanentNetworkFrameworkTLSStatuses: Set<OSStatus> = [
        errSSLXCertChainInvalid, errSSLBadCert, errSSLUnknownRootCert, errSSLNoRootCert, errSSLCertExpired,
        errSSLCertNotYetValid, errSSLHostNameMismatch, errSSLHandshakeFail, errSSLPeerHandshakeFail,
        errSSLPeerBadCert, errSSLPeerUnsupportedCert, errSSLPeerCertRevoked, errSSLPeerCertExpired,
        errSSLPeerCertUnknown, errSSLPeerUnknownCA, errSSLPeerAccessDenied, errSSLPeerProtocolVersion,
        errSSLPeerInsufficientSecurity, errSSLBadConfiguration, errSSLATSViolation,
        errSSLATSMinimumVersionViolation, errSSLATSCiphersuiteViolation, errSSLATSMinimumKeySizeViolation,
        errSSLATSLeafCertificateHashAlgorithmViolation, errSSLATSCertificateHashAlgorithmViolation,
        errSSLATSCertificateTrustViolation,
    ]
    #endif

    /// Calculates the delay for the next connection attempt after the given number of failed `attempts`.
    ///
    /// Our backoff formula is: 100ms * 1.25^(attempts - 1) that is capped of at 1 minute.
    /// This means for:
    ///   -  1 failed attempt :  100ms
    ///   -  5 failed attempts: ~300ms
    ///   - 10 failed attempts: ~930ms
    ///   - 15 failed attempts: ~2.84s
    ///   - 20 failed attempts: ~8.67s
    ///   - 25 failed attempts: ~26s
    ///   - 29 failed attempts: ~60s (max out)
    ///
    /// - Parameter attempts: number of failed attempts in a row
    /// - Returns: time to wait until trying to establishing a new connection
    static func calculateBackoff(failedAttempt attempts: Int) -> TimeAmount {
        // Our backoff formula is: 100ms * 1.25^(attempts - 1) that is capped of at 1minute
        // This means for:
        //   -  1 failed attempt :  100ms
        //   -  5 failed attempts: ~300ms
        //   - 10 failed attempts: ~930ms
        //   - 15 failed attempts: ~2.84s
        //   - 20 failed attempts: ~8.67s
        //   - 25 failed attempts: ~26s
        //   - 29 failed attempts: ~60s (max out)

        let start = Double(TimeAmount.milliseconds(100).nanoseconds)
        let backoffNanosecondsDouble = start * pow(1.25, Double(attempts - 1))

        // Cap to 60s _before_ we convert to Int64, to avoid trapping in the Int64 initializer.
        let backoffNanoseconds = Int64(min(backoffNanosecondsDouble, Double(TimeAmount.seconds(60).nanoseconds)))

        let backoff = TimeAmount.nanoseconds(backoffNanoseconds)

        // Calculate a 3% jitter range
        let jitterRange = (backoff.nanoseconds / 100) * 3
        // Pick a random element from the range +/- jitter range.
        let jitter: TimeAmount = .nanoseconds(Int64.random(in: -jitterRange...jitterRange))
        let jitteredBackoff = backoff + jitter
        return jitteredBackoff
    }
}
