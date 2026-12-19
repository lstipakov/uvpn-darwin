# Building and testing on a Mac

What runs on any Mac with Xcode, before an Apple developer account
exists, and what waits for the account.

## Once

1. The Command Line Tools (`xcode-select --install`) are enough for the
   `native` step.  The `engine` step needs Xcode 16 or later, from the
   App Store; then

       sudo xcode-select -s /Applications/Xcode.app
       sudo xcodebuild -runFirstLaunch
       xcodebuild -downloadPlatform iOS     # the iOS SDK and a simulator

2. Homebrew (https://brew.sh).  `scripts/mac-bootstrap.sh` installs
   meson, ninja, pkgconf, openssl@3 and xcodegen from it when they are
   missing.

3. The checkout, with its submodules:

       git clone --recurse-submodules https://github.com/microvpn/uvpn-darwin.git

## Build and test

    scripts/mac-bootstrap.sh            # all of the below
    scripts/mac-bootstrap.sh native     # libdco and uvpn for this Mac, tests
    scripts/mac-bootstrap.sh engine     # the xcframeworks, checked
    scripts/mac-bootstrap.sh kit        # UvpnKit's tests (docs/UVPNKIT.md)
    scripts/mac-bootstrap.sh apps       # the iOS and macOS apps, unsigned
    scripts/mesh-sim.sh                 # a mesh of 4 iOS simulators and the Mac

`native` runs libdco's tests and uvpn's unit tests, then
`scripts/mesh-test.sh`: two processes embed the engine as the
NetworkExtension provider will, over libdco's packet interface, and
mesh over 127.0.0.1; each pings the other through the tunnel, reloads,
stops and starts again.  No tun, no root.

`engine` leaves `build/engine/UvpnEngine.xcframework` and
`build/engine/OpenSSL.xcframework`, links a test program to them for
every platform and runs it on the Mac and on a simulator (the booted
one, else one it boots and shuts down).  OpenSSL is built once, into
`build/openssl`; delete that directory to rebuild it.

The engine runs on iOS 18 and macOS 15 and later (`Engine/versions.sh`):
an app that links it targets those or later.

Only `uvpn_*` and `ldco_*` are global in `UvpnEngine`; OpenSSL's
symbols are all global in `OpenSSL.xcframework`.  An app links that one
copy of OpenSSL and no other: a second one, from an SDK, would clash at
link time or have one copy serve both.

`apps` generates `Apps/uvpn.xcodeproj` from `Apps/project.yml` and
builds the apps unsigned into `build/apps`.  The iOS app runs on a
simulator and the macOS app on the Mac, but neither can start its
packet tunnel before signing.  A debug build launched with `-demo
PHASE` (connecting, signin, signin-web, connected, mesh, disconnecting,
log) shows a sample session instead, for screenshots:

    xcrun simctl launch booted io.uvpn.ios -demo mesh

`FLAVOUR=DIR` builds another flavour (uvpn's docs/GUI-CONTRACT.md
section 5): its flavour.json's `apple` object gives the bundle prefix
(`bundle`) and, in managed mode, the provider's Objective-C class name
(`provider`), compiled from the folder's `apple/` sources.  `native`
names a folder of the flavour's C code: built into a static library
with the engine's OpenSSL (its headers included), imported in Swift
through the folder's `module.modulemap`, with the build settings of its
`native.xcconfig` if there is one.  A managed macOS app may reach the
network and its own Keychain group: its provider runs in it.  What a
provider may count on, wherever it runs, is docs/PROVIDER.md.
`test/flavour` is a managed example, its provider a stub that signs in
by itself and hands out `test/flavour/stub.ovpn`, a profile of your own
server carrying its credentials (not in git; without it the stub cannot
connect):

    FLAVOUR=test/flavour scripts/mac-bootstrap.sh apps

### The macOS agent

With `apple.agent` (true), a managed flavour's provider runs in an agent
on macOS instead of in the app: a launchd agent of the user's that the
app registers (SMAppService) and the user sees among the login items.
The account and the tunnel then outlive the app's window.  The agent is
built with the flavour's `apple/` and `native` code; the macOS app with
none of it, only the screens.  The iOS app is as before.

    app (sandboxed) --XPC-->  uvpn-agent (sandboxed): the provider, its host
           |                       |
           | makes the VPN         | starts and stops it (SCNetworkConnection);
           | configuration         | the profile into the app group
           v                       v
                     packet tunnel (app extension)

- **The app and the agent** meet over XPC, the agent's Mach service the
  app group's name, `.agent`.  Each side checks the other's signature: the
  same team, the other's identifier (the app's; the agent's, the app's
  `.agent`).  The agent sends its status and log to a client only after
  its first call (`hello`), which the check has passed.  A debug build
  without a team (unsigned, ad hoc) checks nothing; a release build
  without one refuses every peer.  The requirement is the team and the
  identifier, so any build of them passes, an older one or a development
  build with `get-task-allow` (into which another program of the user's
  may inject) included; so is the app hardened only in a flavour with an
  agent.  The agent takes the app it serves from its own signature, never
  from the bundle around it.  A Mac App Store build, signed by Apple, will
  need another requirement.
- **The agent and the tunnel**: the app makes the managed configuration
  once; the agent, no NetworkExtension app of its own, starts and stops it
  through SystemConfiguration, as `scutil --nc` does, and writes the
  profile to the app group's managed store, where the tunnel reads it.
  A running tunnel's down is told apart by the connection's extended
  status, its VPN's `LastCause`: 1 for a stop command (the agent's,
  Control Center's, System Settings'), others the tunnel's own end (3: it
  stopped itself).  The key is not documented (measured on macOS 26);
  without it a down is the tunnel's failure, never a hold the user did
  not ask for.  A start's down is its failure,
  whatever ended it: its LastCause may be an older session's.  A start
  that shows nothing within 30 s fails, and is stopped; a replace whose
  stop shows nothing is asked again, and fails on its down.
- **Lifetimes**: the agent outlives the app.  It watches its own program
  (every 10 s): replaced (an update), it ends and launchd starts the new
  one; gone for a minute (the app removed), it stops the tunnel it
  started and ends for good.  It runs from login (`RunAtLoad`), signed in
  or not, as uvpn-windows' service runs the provider for the user at the
  console: a tunnel the user left connected comes back.  A build of the
  flavour without `apple.agent` does not unregister it: the user removes
  the login item.  A provider
  that crashes takes the agent with it, and launchd starts it again
  (every 10 s at most, without end).  One the build names but does not
  have leaves the agent up, saying so in the app's log.  The app reaches
  it again whenever it ends.

An unsigned build runs, but the agent and the tunnel do not share the
app group's container: the managed profile is not found.

The same steps run in CI (`.github/workflows/engine.yml`), on an Intel
runner; on Apple silicon the arm64 slices are the ones that run.

Everything above also runs over SSH, except `xcodebuild -runFirstLaunch`
and the first Xcode licence prompt.

## Waiting for the developer account

- The Network Extension packet tunnel: its entitlement comes from a
  provisioning profile, which a free Apple ID cannot get, so the
  provider runs on neither a device nor the Mac before the account.
- Signing, the app group shared by the app and its extension, and the
  bundle ids.
- TestFlight, and the macOS distribution (still to be decided).

What doesn't wait for the account: UvpnKit, the Swift layer over the
engine, and its tests on the simulator and the Mac. Xcode brings Swift.
