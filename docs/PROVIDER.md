# Providers on Apple

A **provider** is a vendor's code that talks to its organisation's
controller and turns its state into a uvpn profile. What a provider and
its host say to each other, and the rules the host holds it to, are
uvpn's `docs/PROVIDER.md` (`external/uvpn`). This file is what only
Apple has: how a provider is built in, the interface it is given, and
where it runs.

The provider is the vendor's, uvpn-darwin the host's: the vendor builds
the product, from its flavour and uvpn-darwin at a version it pins. The
two meet only at what this file describes; a change to it is said here.

## Building it in

The flavour (docs/MAC.md) names it in flavour.json's `apple` object:

| key | |
|---|---|
| `provider` | its Objective-C class name: an `NSObject` subclass that is a `Provider`, made with `init()` |
| `native` | a folder of its C code, if any: a static library with the engine's OpenSSL, imported through the folder's `module.modulemap` |
| `agent` | true: on macOS it runs in the agent, not the app |

Its Swift is the flavour's `apple/` folder. It imports `UvpnManaged`
(the interface) and `UvpnNet` (`Message`), nothing else of uvpn-darwin's.

## The interface

Interface 1. `Sources/UvpnManaged/Provider.swift`:

- `start(link:)`, once; then `receive(_:)` for each reply and event, one
  at a time, on a serial queue of the host's. Neither may block: the
  provider does its slow work (its controller, a sign-in) on its own
  queues.
- `link.send(_:)`: a request to the host, from any thread, handled in
  the order sent. A message over `Message.providerMax` is dropped, with
  a line in the host's log.
- `link.secrets`: where it keeps its secrets (`get`, `put`, `delete`, by
  name; a put replaces one whole). Its own: the host never reads them. It
  keeps them nowhere else.
  - Names as the provider likes (`[a-z][a-z-]{0,31}` is safe), values of
    up to 1 MiB. There is no list: removing a device deletes the names
    it knows.
  - Calls may take time (the keychain): from its own queues, never the
    main thread.
  - `get` throws when a secret is there but cannot be read (the keychain
    locked, a signature it no longer trusts): not the same as absent. The
    provider says so (an account error) and never signs in or enrols
    over keys it could not read.
- `link.browser`: the sign-in's page.
  - `open(url, ended:)` shows it: https, or http to 127.0.0.1 or ::1; any
    other URL is refused (`ended`, at once). A page already up is
    replaced.
  - `ended` comes (on the main queue) if the page goes before the
    provider's `close()`: the user closed it, or it could not be shown;
    the provider then cancels its sign-in. A browser's tab closed by the
    user is not seen: the sign-in's own timeout (phost's) ends it.
  - `close()` once the sign-in is over (its redirect answered, or given
    up); without a page up it does nothing.

The provider's log is its `log` requests: the host's log, which the
user's screens show and the system log keeps, readable by anyone on the
Mac: never a secret in it. Its standard output goes nowhere.

It may be ended at any moment, without an event: the agent ends for an
update, launchd ends it at logout, iOS suspends and ends the app. It
stores its state whole at each step.

`test/flavour/apple/StubProvider.swift` is an example of the interface,
not of a real provider. The tests' fakes (`Tests/UvpnManagedTests`)
show how to run a provider against `ProviderHost`.

## Where it runs

| | iOS app | macOS app | macOS agent (`agent`) |
|---|---|---|---|
| process | the app | the app | `uvpn-agent`, a launchd agent of the user's |
| lifetime | while the app runs, suspended in the background | while the app runs | from login to logout; started again after an update, or a crash (every 10 s at most, without end) |
| main thread | a run loop | a run loop | the main queue only (`dispatchMain`): no `RunLoop.main`, so no `Timer.scheduledTimer` or run-loop sources there; use dispatch |
| sandbox | the app's | the app's | the agent's: no files but its own container |
| network | client | client and server | client and server |
| `link.secrets` | the data-protection keychain, the app's group: this device only | the same | the user's login keychain (the agent, a program, has no keychain group): in backups and migrations; read without a prompt only by the agent, which never prompts (an error instead) |
| `link.browser` | a sheet over the app (in the browser the app would be suspended, and a listener on 127.0.0.1 with it) | the user's browser | the user's browser |
| `Bundle.main` | the app | the app | its resources the app's (`flavour.json`, assets); its `bundleIdentifier` the agent's |
| windows | none of its own | none of its own | none at all |

In all three a sign-in's redirect to 127.0.0.1 reaches it (a listener
of its own). A provider that crashes takes its host with it: in the
agent launchd starts both again; in an app the user does.

The provider runs in its host's process: what the host may do, it may
(the app group's managed profile, the VPN configuration). The boundary
that holds against a provider gone wrong is the tunnel's: it refuses a
profile with an unsafe directive, and checks it with the engine.

## Compatibility

The vendor builds against the uvpn-darwin it pins. A change to
`Provider` (a new requirement) breaks the vendor's build, where it is
seen; `ProviderSecrets` and `ProviderBrowser` are the host's to
implement, so what is added there breaks nothing. Each change of the
interface takes the next number, here.

## Changes

- Interface 1: `link.secrets` and `link.browser`, the store and the
  sign-in page given by the host instead of the provider's own; the
  macOS agent (`apple.agent`). Moving an installed base to the agent
  moves its store (the app's keychain group to the login keychain):
  every Mac signs in and enrols again.
