// SPDX-License-Identifier: MPL-2.0
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import Testing
@testable import UvpnNet

// uvpn's docs/PRIVSEP.md, "net-set", as uvpn_netset_format() writes it
let privsepExample = """
    addr=10.8.0.2/24
    addr=fd00:8::2/64
    route=10.9.0.0/16 via 10.8.0.1 src 10.8.0.2
    redirect=4 via 10.8.0.1
    bypass=203.0.113.7
    dns=10.8.0.1,10.8.0.53 corp.example lab.example
    dns=10.8.0.1
    dns-block=1

    """

@Suite struct NetSetParsing {
    @Test func privsepExample() throws {
        let s = try NetSet(text: UvpnNetTests.privsepExample)
        #expect(s.addresses.map(\.description) == ["10.8.0.2/24", "fd00:8::2/64"])
        #expect(s.routes == [.init(destination: IPPrefix("10.9.0.0/16")!,
                                   gateway: IPAddress("10.8.0.1"),
                                   source: IPAddress("10.8.0.2"))])
        #expect(s.redirects == [.init(family: .v4, gateway: IPAddress("10.8.0.1"))])
        #expect(s.bypass == [IPAddress("203.0.113.7")!])
        #expect(s.dns.count == 2)
        #expect(s.dns[0].servers.map(\.text) == ["10.8.0.1", "10.8.0.53"])
        #expect(s.dns[0].domains == ["corp.example", "lab.example"])
        #expect(s.dns[1].domains.isEmpty)
        #expect(s.dnsBlock)
        #expect(!s.isEmpty)
    }

    @Test func emptyText() throws {
        #expect(try NetSet(text: "").isEmpty)
    }

    @Test func onLinkRouteAndIPv6() throws {
        let s = try NetSet(text: "route=fd00:9::/48\nredirect=6\n")
        #expect(s.routes == [.init(destination: IPPrefix("fd00:9::/48")!, gateway: nil, source: nil)])
        #expect(s.redirects == [.init(family: .v6, gateway: nil)])
    }

    @Test func unknownKeyIsSkipped() throws {
        let s = try NetSet(text: "addr=10.0.0.2/32\nsomething-new=1 2 3\n")
        #expect(s.addresses.count == 1)
    }

    @Test(arguments: [
        "addr=10.0.0.2",            // no prefix
        "addr=10.0.0.2/33",         // too long
        "addr=10.0.0.2/08",         // not canonical
        "addr=10.0.0.256/24",       // not an address
        "addr=10.0.0.2/24 extra",
        "route=10.9.0.0/16 via fd00::1",    // mixed families
        "route=10.9.0.0/16 via",
        "route=10.9.0.0/16 dev tun0",
        "route=10.9.0.0/16 via 10.0.0.1 via 10.0.0.2",
        "redirect=5",
        "redirect=4 via 10.0.0.1 extra",
        "redirect=6 via 10.0.0.1",
        "bypass=host.example",
        "dns=10.0.0.53,,10.0.0.54",
        "dns=",
        "dns-block=0",
        "no equals sign",
    ])
    func badRecordRefusesTheSet(line: String) {
        #expect(throws: NetSet.ParseError(line: line)) {
            try NetSet(text: "addr=10.0.0.2/32\n" + line + "\n")
        }
    }
}

@Suite struct TunnelSettingsMapping {
    @Test func emptySetIsNoTunnel() {
        #expect(TunnelSettings(NetSet()) == nil)
    }

    @Test func privsepExample() throws {
        let t = try #require(TunnelSettings(NetSet(text: UvpnNetTests.privsepExample)))
        #expect(t.remoteAddress == "203.0.113.7")

        let v4 = try #require(t.ipv4)
        #expect(v4.addresses == ["10.8.0.2"])
        #expect(v4.prefixLengths == [24])
        #expect(v4.includedRoutes == [
            .init(destination: "10.9.0.0", prefixLength: 16, gateway: "10.8.0.1"),
            .init(destination: "0.0.0.0", prefixLength: 0, gateway: "10.8.0.1"),
        ])
        #expect(v4.excludedRoutes == [.init(destination: "203.0.113.7", prefixLength: 32, gateway: nil)])

        let v6 = try #require(t.ipv6)
        #expect(v6.addresses == ["fd00:8::2"])
        #expect(v6.prefixLengths == [64])
        #expect(v6.includedRoutes.isEmpty)

        // the first DNS record wins
        #expect(t.dns == .init(servers: ["10.8.0.1", "10.8.0.53"],
                               matchDomains: ["corp.example", "lab.example"]))
    }

    @Test func familyWithoutAddressStaysOut() throws {
        let t = try #require(TunnelSettings(NetSet(text: """
            addr=10.97.0.1/32
            route=fd00:9::/48
            redirect=6
            bypass=2001:db8::7

            """)))
        #expect(t.ipv4?.addresses == ["10.97.0.1"])
        #expect(t.ipv6 == nil)
    }

    @Test func dnsForAllNames() throws {
        let t = try #require(TunnelSettings(NetSet(text: "addr=10.0.0.2/32\ndns=10.0.0.53\n")))
        #expect(t.dns == .init(servers: ["10.0.0.53"], matchDomains: nil))
    }

    @Test func noDNSRecordNoDNS() throws {
        let t = try #require(TunnelSettings(NetSet(text: "addr=10.0.0.2/32\n")))
        #expect(t.dns == nil)
        #expect(t.remoteAddress == "127.0.0.1")
    }

    @Test(arguments: [(0, "0.0.0.0"), (8, "255.0.0.0"), (24, "255.255.255.0"),
                      (31, "255.255.255.254"), (32, "255.255.255.255")])
    func ipv4Mask(length: Int, mask: String) {
        #expect(TunnelSettings.ipv4Mask(length) == mask)
    }
}
