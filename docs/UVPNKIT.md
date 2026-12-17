# UvpnKit

The Swift package the iOS and macOS clients share: the apps and their
packet tunnel extensions take everything but their screens from it.
iOS 18 and macOS 15 and later.

    swift test                 # after scripts/mac-bootstrap.sh engine
    scripts/mac-bootstrap.sh kit

## Targets

- **UvpnNet**: plain Swift, no NetworkExtension, no C.
  - `NetSet`: the network settings uvpn commits, parsed from the text
    `uvpn_netset_format()` writes (uvpn's `docs/PRIVSEP.md`, "net-set").
    One bad record refuses the set; an unknown key is skipped.
  - `TunnelSettings`: what a set makes the packet tunnel. A family
    carries traffic only with an address of its own. A redirect is the
    family's default route, and a bypassed peer an excluded host route.
    The first DNS record wins, for its domains or for all names; a set
    without DNS sends no DNS over the tunnel. The empty set means no
    tunnel.
  - What an app shows (uvpn's `docs/STATUS.md`), carried by protocol
    v1: `Message`, `Request`, `SessionStatus` with its `PeerStatus` and
    `AuthPrompt`, and `Clean`, which cleans all text from outside before
    it is shown. `TunnelClient` is the app's side; it sends over whatever
    it is given, `sendProviderMessage` in an app. The tests run uvpn's
    vectors (`test/vectors`, from the submodule).
- **UvpnKit**: the engine, over `UvpnEngine.xcframework` (uvpn and
  libdco) and `OpenSSL.xcframework`.
  - `Engine`: runs `uvpn_main()` on a thread of its own, one per
    process. `start(config:)`, `stop()`, `reload()`, `respond(_:)` for a
    sign-in challenge, and `checkConfig(at:)`. What uvpn reports goes to
    the closures of `Engine.Events`:
    - `apply(NetSet) -> Bool`: the tunnel's settings, on uvpn's thread,
      which waits for the answer;
    - `peers([Peer])`, `authPending(AuthRequest)`, `log(String)`,
      `exited(Int32)`.
  - `PacketFlow`: the tunnel's packets. `TunnelPacketFlow` wraps
    `NEPacketTunnelProvider.packetFlow`. Packets read from it go to
    libdco's packet interface; when its queue is full the rest waits
    until there is room. The packets of one event pass are written back
    in one call.
  - `TunnelSettings.networkSettings`: the settings as
    `NEPacketTunnelNetworkSettings`.
  - `StatusHost`: the tunnel's side of protocol v1. It keeps the
    session's status from `Engine.Events` and answers the app's
    requests, arriving through `handleAppMessage`.

## The app and its tunnel

A packet tunnel runs only while it is connected, so the app asks it over
protocol v1 only for what a running tunnel knows: `hello`, `status`,
`disconnect`, `cr-response` and `log`. The rest of protocol v1 is the
app's own work: it connects with `startVPNTunnel(options:)`, keeps the
profiles as files in the app group's container, and, while no tunnel
runs, takes its state from `NEVPNStatus`.

## A packet tunnel, in outline

```swift
final class Tunnel: NEPacketTunnelProvider {
    var engine: Engine?
    var host: StatusHost?

    override func startTunnel(options: [String: NSObject]?) async throws {
        let host = StatusHost(profile: profileName, profiles: { listProfiles() },
                              respond: { [unowned self] in engine?.respond($0) },
                              disconnect: { [unowned self] in cancelTunnelWithError(nil) })
        let engine = Engine(flow: TunnelPacketFlow(packetFlow), events: .init(
            apply: { [unowned self] set in
                host.applied(set)
                // uvpn's thread waits for the answer
                let done = DispatchSemaphore(value: 0)
                var ok = false
                setTunnelNetworkSettings(TunnelSettings(set)?.networkSettings) { error in
                    ok = error == nil
                    done.signal()
                }
                done.wait()
                return ok
            },
            peers: host.peers, authPending: host.authPending, log: host.log,
            exited: { _ in host.exited() }))
        try engine.start(config: profilePath)
        (self.engine, self.host) = (engine, host)
    }

    override func handleAppMessage(_ data: Data) async -> Data? {
        await host?.handle(data)
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        await engine?.stop()
    }
}
```

## Tests

`swift test` runs everything but the tunnel test anywhere the
xcframeworks are built. The tunnel test also needs uvpn's `embed-host`:
`UVPN_EMBED_HOST` names it, as `scripts/mac-bootstrap.sh kit` does after
the `native` step. The Swift engine then meshes with it over 127.0.0.1
and pings it through the tunnel with ICMP packets of its own, and checks
the status an app would read about the peer.

`scripts/mesh-sim.sh [N]` runs a mesh of this Mac and N iOS simulators
(4 by default), each node a process with its own engine: the mesh-node
test, which the script alone enables. Every node is a peer of every
other over 127.0.0.1 and pings each of them through the tunnel; the run
passes when every pair answered both ways and every engine stopped
cleanly. A simulator runs no packet tunnel extension, so the engine
runs in the test's process: this covers uvpn, libdco and `Engine` on
iOS, not NetworkExtension.
