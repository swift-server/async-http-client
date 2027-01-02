//===----------------------------------------------------------------------===//
//
// This source file is part of the AsyncHTTPClient open source project
//
// Copyright (c) 2020 Apple Inc. and the AsyncHTTPClient project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of AsyncHTTPClient project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

#if canImport(Network)

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Dispatch
import Logging
import Network
import NIOCore
import NIOSSL
import NIOTransportServices

extension TLSVersion {
    /// return Network framework TLS protocol version
    @available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
    var nwTLSProtocolVersion: tls_protocol_version_t {
        switch self {
        case .tlsv1:
            return .TLSv10
        case .tlsv11:
            return .TLSv11
        case .tlsv12:
            return .TLSv12
        case .tlsv13:
            return .TLSv13
        }
    }
}

extension TLSVersion {
    /// return as SSL protocol
    @available(macOS, deprecated: 10.15, message: "legacy functionality")
    @available(iOS, deprecated: 13.0, message: "legacy functionality")
    @available(tvOS, deprecated: 13.0, message: "legacy functionality")
    @available(watchOS, deprecated: 6.0, message: "legacy functionality")
    var sslProtocol: SSLProtocol {
        switch self {
        case .tlsv1:
            return .tlsProtocol1
        case .tlsv11:
            return .tlsProtocol11
        case .tlsv12:
            return .tlsProtocol12
        case .tlsv13:
            return .tlsProtocol13
        }
    }
}

@available(macOS 10.14, iOS 12.0, tvOS 12.0, watchOS 5.0, *)
extension TLSConfiguration {
    /// Dispatch queue used by Network framework TLS to control certificate verification
    static let tlsDispatchQueue = DispatchQueue(label: "TLSDispatch")

    /// create NWProtocolTLS.Options for use with NIOTransportServices from the NIOSSL TLSConfiguration
    ///
    /// - Parameter eventLoop: EventLoop to wait for creation of options on
    /// - Parameter localIdentity: A client identity (certificate + private key) to present for mTLS —
    ///   see ``HTTPClient/Configuration/tlsLocalIdentityNetworkFramework``.
    /// - Parameter localIdentityCertificates: Intermediate certificates to present along with
    ///   `localIdentity` — see ``HTTPClient/Configuration/tlsLocalIdentityChainProviderNetworkFramework``.
    ///   Ignored when `localIdentity` is `nil`.
    /// - Returns: Future holding NWProtocolTLS Options
    func getNWProtocolTLSOptions(
        on eventLoop: EventLoop,
        serverNameIndicatorOverride: String?,
        localIdentity: SecIdentity? = nil,
        localIdentityCertificates: [SecCertificate] = [],
        logger: Logger
    ) -> EventLoopFuture<NWProtocolTLS.Options> {
        let promise = eventLoop.makePromise(of: NWProtocolTLS.Options.self)
        Self.tlsDispatchQueue.async {
            do {
                let options = try self.getNWProtocolTLSOptions(
                    serverNameIndicatorOverride: serverNameIndicatorOverride,
                    localIdentity: localIdentity,
                    localIdentityCertificates: localIdentityCertificates,
                    logger: logger
                )
                promise.succeed(options)
            } catch {
                promise.fail(error)
            }
        }
        return promise.futureResult
    }

    /// create NWProtocolTLS.Options for use with NIOTransportServices from the NIOSSL TLSConfiguration
    ///
    /// - Parameter localIdentity: A client identity (certificate + private key) to present for mTLS —
    ///   see ``HTTPClient/Configuration/tlsLocalIdentityNetworkFramework``.
    /// - Parameter localIdentityCertificates: Intermediate certificates to present along with
    ///   `localIdentity` — see ``HTTPClient/Configuration/tlsLocalIdentityChainProviderNetworkFramework``.
    ///   Ignored when `localIdentity` is `nil`.
    /// - Returns: Equivalent NWProtocolTLS Options
    func getNWProtocolTLSOptions(
        serverNameIndicatorOverride: String?,
        localIdentity: SecIdentity? = nil,
        localIdentityCertificates: [SecCertificate] = [],
        logger: Logger = HTTPClient.loggingDisabled
    ) throws -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()

        let useMTELGExplainer = """
            You can still use this configuration option on macOS if you initialize HTTPClient \
            with a MultiThreadedEventLoopGroup. Please note that using MultiThreadedEventLoopGroup \
            will make AsyncHTTPClient use NIO on BSD Sockets and not Network.framework (which is the preferred \
            platform networking stack).
            """

        if let serverNameIndicatorOverride = serverNameIndicatorOverride {
            serverNameIndicatorOverride.withCString { serverNameIndicatorOverride in
                sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, serverNameIndicatorOverride)
            }
        }

        // minimum TLS protocol
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *) {
            sec_protocol_options_set_min_tls_protocol_version(
                options.securityProtocolOptions,
                self.minimumTLSVersion.nwTLSProtocolVersion
            )
        } else {
            sec_protocol_options_set_tls_min_version(
                options.securityProtocolOptions,
                self.minimumTLSVersion.sslProtocol
            )
        }

        // maximum TLS protocol
        if let maximumTLSVersion = self.maximumTLSVersion {
            if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *) {
                sec_protocol_options_set_max_tls_protocol_version(
                    options.securityProtocolOptions,
                    maximumTLSVersion.nwTLSProtocolVersion
                )
            } else {
                sec_protocol_options_set_tls_max_version(options.securityProtocolOptions, maximumTLSVersion.sslProtocol)
            }
        }

        // application protocols
        for applicationProtocol in self.applicationProtocols {
            applicationProtocol.withCString { buffer in
                sec_protocol_options_add_tls_application_protocol(options.securityProtocolOptions, buffer)
            }
        }

        // cipher suites
        if self.cipherSuites.count > 0 {
            // TODO: Requires NIOSSL to provide list of cipher values before we can continue
            // https://github.com/apple/swift-nio-ssl/issues/207
        }

        // key log callback
        if self.keyLogCallback != nil {
            preconditionFailure("TLSConfiguration.keyLogCallback is not supported. \(useMTELGExplainer)")
        }

        // the certificate chain
        if self.certificateChain.count > 0 {
            preconditionFailure("TLSConfiguration.certificateChain is not supported. \(useMTELGExplainer)")
        }

        // private key
        if self.privateKey != nil {
            preconditionFailure("TLSConfiguration.privateKey is not supported. \(useMTELGExplainer)")
        }

        // local identity (mTLS) — the Network.framework equivalent of certificateChain/privateKey
        // above, which this backend doesn't support directly (see HTTPClient.Configuration's
        // tlsLocalIdentityNetworkFramework doc comment: building the SecIdentity is the caller's
        // responsibility, not AsyncHTTPClient's).
        if let localIdentity {
            // Network.framework presents only the identity's own certificate unless it is handed the
            // intermediates too, so a server that trusts just the root would reject the handshake.
            let secIdentity: sec_identity_t?
            if localIdentityCertificates.isEmpty {
                secIdentity = sec_identity_create(localIdentity)
            } else {
                secIdentity = sec_identity_create_with_certificates(
                    localIdentity,
                    localIdentityCertificates as CFArray
                )
            }
            guard let identity = secIdentity else {
                throw NWLocalIdentityError.identityCreationFailed
            }
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity)
        }

        // renegotiation support key is unsupported

        // trust roots
        var secTrustRoots: [SecCertificate]?
        switch trustRoots {
        case .some(.certificates(let certificates)):
            secTrustRoots = try certificates.compactMap { certificate in
                try SecCertificateCreateWithData(nil, Data(certificate.toDERBytes()) as CFData)
            }
        case .some(.file(let file)):
            let certificates = try NIOSSLCertificate.fromPEMFile(file)
            secTrustRoots = try certificates.compactMap { certificate in
                try SecCertificateCreateWithData(nil, Data(certificate.toDERBytes()) as CFData)
            }

        case .some(.default), .none:
            break
        }

        precondition(
            self.certificateVerification != .noHostnameVerification,
            "TLSConfiguration.certificateVerification = .noHostnameVerification is not supported. \(useMTELGExplainer)"
        )

        if certificateVerification != .fullVerification || trustRoots != nil {
            // add verify block to control certificate verification
            sec_protocol_options_set_verify_block(
                options.securityProtocolOptions,
                { _, sec_trust, sec_protocol_verify_complete in
                    guard self.certificateVerification != .none else {
                        sec_protocol_verify_complete(true)
                        return
                    }

                    let trust = sec_trust_copy_ref(sec_trust).takeRetainedValue()
                    if let trustRootCertificates = secTrustRoots {
                        SecTrustSetAnchorCertificates(trust, trustRootCertificates as CFArray)
                    }
                    if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *) {
                        dispatchPrecondition(condition: .onQueue(Self.tlsDispatchQueue))
                        SecTrustEvaluateAsyncWithError(trust, Self.tlsDispatchQueue) { _, result, error in
                            if let error = error {
                                logger.debug(
                                    "trust evaluation failed",
                                    metadata: ["ahc-error": "\(error.localizedDescription)"]
                                )
                            }
                            sec_protocol_verify_complete(result)
                        }
                    } else {
                        SecTrustEvaluateAsync(trust, Self.tlsDispatchQueue) { _, result in
                            switch result {
                            case .proceed, .unspecified:
                                sec_protocol_verify_complete(true)
                            default:
                                sec_protocol_verify_complete(false)
                            }
                        }
                    }
                },
                Self.tlsDispatchQueue
            )
        }
        return options
    }
}

extension HTTPClient.Configuration {
    /// The client identity to present on a connection opened to `host`:`port`, if any.
    ///
    /// A connection is bound to a single origin, and redirects to another origin open a new connection
    /// to it, so deciding here — rather than once for the whole client — is what keeps an identity from
    /// following a redirect to a host it was not meant for. `nil` host/port (unix sockets) never
    /// consult the provider.
    func localIdentityNetworkFramework(forHost host: String?, port: Int?) -> SecIdentity? {
        if let provider = self.tlsLocalIdentityProviderNetworkFramework {
            guard let (host, port) = Self.providerOrigin(host: host, port: port) else {
                return nil
            }
            return provider(host, port)
        }
        return self.tlsLocalIdentityNetworkFramework
    }

    /// Like ``localIdentityNetworkFramework(forHost:port:)``, but also yields the intermediate
    /// certificates to present, and gives ``tlsLocalIdentityChainProviderNetworkFramework`` precedence.
    /// Without that property this is exactly ``localIdentityNetworkFramework(forHost:port:)`` with no
    /// certificates.
    func localIdentityWithCertificatesNetworkFramework(
        forHost host: String?,
        port: Int?
    ) -> NetworkFrameworkClientIdentity? {
        if let provider = self.tlsLocalIdentityChainProviderNetworkFramework {
            guard let (host, port) = Self.providerOrigin(host: host, port: port) else {
                return nil
            }
            return provider(host, port)
        }
        return self.localIdentityNetworkFramework(forHost: host, port: port).map {
            NetworkFrameworkClientIdentity(identity: $0)
        }
    }

    /// The origin handed to a provider closure: `nil` (unix socket) is never consulted, and an IPv6
    /// literal loses its square brackets.
    private static func providerOrigin(host: String?, port: Int?) -> (host: String, port: Int)? {
        guard var host, let port else {
            return nil
        }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        return (host, port)
    }
}

enum NWLocalIdentityError: Error, CustomStringConvertible {
    case identityCreationFailed

    var description: String {
        """
        sec_identity_create(_:) / sec_identity_create_with_certificates(_:_:) returned nil for the SecIdentity \
        configured through tlsLocalIdentityNetworkFramework, tlsLocalIdentityProviderNetworkFramework or \
        tlsLocalIdentityChainProviderNetworkFramework.
        """
    }
}

#endif
