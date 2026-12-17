// SPDX-License-Identifier: MPL-2.0
//
// UvpnKit: tunnel settings as NetworkExtension takes them
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import NetworkExtension
import UvpnNet

extension TunnelSettings {
    /// The settings for NEPacketTunnelProvider.setTunnelNetworkSettings().
    public var networkSettings: NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remoteAddress)
        if let f = ipv4 {
            let v4 = NEIPv4Settings(addresses: f.addresses,
                                    subnetMasks: f.prefixLengths.map(Self.ipv4Mask))
            v4.includedRoutes = f.includedRoutes.map(\.ipv4)
            v4.excludedRoutes = f.excludedRoutes.map(\.ipv4)
            s.ipv4Settings = v4
        }
        if let f = ipv6 {
            let v6 = NEIPv6Settings(addresses: f.addresses,
                                    networkPrefixLengths: f.prefixLengths.map { NSNumber(value: $0) })
            v6.includedRoutes = f.includedRoutes.map(\.ipv6)
            v6.excludedRoutes = f.excludedRoutes.map(\.ipv6)
            s.ipv6Settings = v6
        }
        if let d = dns {
            let n = NEDNSSettings(servers: d.servers)
            n.matchDomains = d.matchDomains
            s.dnsSettings = n
        }
        return s
    }
}

extension TunnelSettings.Route {
    var ipv4: NEIPv4Route {
        let r = isDefault ? NEIPv4Route.default()
            : NEIPv4Route(destinationAddress: destination,
                          subnetMask: TunnelSettings.ipv4Mask(prefixLength))
        r.gatewayAddress = gateway
        return r
    }

    var ipv6: NEIPv6Route {
        let r = isDefault ? NEIPv6Route.default()
            : NEIPv6Route(destinationAddress: destination,
                          networkPrefixLength: NSNumber(value: prefixLength))
        r.gatewayAddress = gateway
        return r
    }
}
