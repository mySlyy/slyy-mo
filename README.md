# Slyy for iOS

The native iPhone client for Slyy, the enterprise agent product by
Wapsol GmbH. Everything runs in the user's own Slyy VM in the EU;
the phone is a thin client that shows chats, starts turns and answers
approvals.

```text
iPhone ──wss──▶ host-core --gateway ──ws (loopback)──▶ pi-host (Agent Host)
         TLS, perimeter checks, bearer token        in the user's microVM
```

The phone speaks **RACP** (Remote Agent Control Protocol): JSON-RPC 2.0 over
a WebSocket at `/v1/racp/ws`, subprotocol `pi-racp.v1.jsonrpc`, with
`Authorization: Bearer <token>`.

## Status

This is an early MVP. Be precise about what has actually been checked:

| Part | State |
| --- | --- |
| `SlyyCore` (models, pairing parser, RACP connection, event cursor, transcript reducer) | Builds in Swift 6 language mode; `swift test` passes on Linux (Swift 6.4). |
| `AppModel` (connection loop, resume, approvals) | Type-checked in Swift 6 mode on Linux against stubs for UIKit, Combine, Keychain and LocalAuthentication. |
| SwiftUI views, Keychain, Face ID gate, VisionKit QR scanner | **Not yet compiled.** They were reviewed by hand for iOS 16 API availability and concurrency; the first real build is the macOS CI job. |
| CI workflow (`.github/workflows/ios.yml`) | Written, **not yet run.** |
| Live pairing against a real Host | **Not yet run.** The gated test needs macOS (Linux Foundation lacks WebSocket support). |
| Localizations (en, de) | Key parity, format arguments and key usage checked by `scripts/check-strings.mjs`. |

## Features

- **Pairing**: scan the QR code from Slyy desktop (VisionKit) or paste the
  code. The phone gets its own device credential with the `controller` and
  `approver` roles, never `owner`.
- **Chats**: list, open, start new chats, send messages, stop a running
  turn, live streaming of answers and tool calls.
- **Approvals**: pending agent actions across all chats with their risk;
  allow, deny, approve or reject. Face ID, Touch ID or the passcode is
  required before every decision (on by default).
- **Settings**: this phone's device id, the approval lock, sign out.
- English and German (formal "Sie").

Not yet: push notifications, the Spaces tab, and the desktop "Pair a phone"
screen; see [Not yet](#not-yet).

## Repository layout

```text
contract/racp.schema.json      RACP JSON Schema, vendored from the Slyy Host
scripts/gen-racp-swift.mjs     generates SlyyCore/RacpModels.swift from it
scripts/check-strings.mjs      checks the en/de localizations
ios/project.yml                XcodeGen spec (the .xcodeproj is not committed)
ios/Slyy/                      SwiftUI app: AppModel, Keychain, Face ID, views
ios/SlyyCore/                  Swift package with the protocol core and tests
```

## Design choices

| | |
| --- | --- |
| UI | SwiftUI, iOS 16+, iPhone, portrait, light palette |
| WebSocket | `URLSessionWebSocketTask`, client ping every 25 s |
| JSON | `Codable`, models generated from the contract |
| Credential store | Keychain, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` (never synced or restored to another device) |
| Approval gate | LocalAuthentication, `.deviceOwnerAuthentication` |
| QR scan | VisionKit `DataScannerViewController` |
| Dependencies | none |

Palette: paper `#F4F4F2`, ink `#0A0A0A`, muted `#5C5C5C`, line `#E2E2E2`,
blue `#2B3BFF`, danger `#B42318`; square corners.

## Build

Requirements: macOS with **Xcode 16 or newer**, and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd ios
xcodegen generate
open Slyy.xcodeproj
```

Pick an iPhone simulator or your device and run. For a device, set your own
development team and, if needed, a bundle identifier of your own.

Command-line build without signing:

```bash
cd ios
xcodebuild build -project Slyy.xcodeproj -scheme Slyy \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

## Test

```bash
cd ios/SlyyCore && swift test
```

This runs on macOS and Linux (Swift 6.0 or newer). The same tests run on an
iOS Simulator through the app's scheme (`⌘U` in Xcode, or
`xcodebuild test -scheme Slyy -destination 'platform=iOS Simulator,name=iPhone 16'`).

Repository checks, also run in CI:

```bash
node scripts/gen-racp-swift.mjs --check   # RacpModels.swift matches the contract
node scripts/check-strings.mjs            # en and de localizations are complete
```

## The contract

`contract/racp.schema.json` is a copy of the RACP schema published by the
Slyy Host. To update it, copy the Host's `racp.schema.json` over it and run:

```bash
node scripts/gen-racp-swift.mjs
```

Unknown enum values from a newer Host decode to `.unknown(raw)` instead of
failing, so an older phone keeps working after minor protocol additions.

## Pairing

1. On the owner's desktop, Slyy issues a pairing token (`device/issuePairing`)
   and shows a QR code; operators can also start the Host with
   `pi-host --pair-mobile --public-url wss://<host>/v1/racp/ws`.
2. The QR code holds compact JSON:
   `{"slyy":1,"url":"wss://…/v1/racp/ws","token":"ppt1.…","exp":"…"}`.
   The app accepts only `wss://` (or `ws://` to loopback, for development)
   and only the RACP path.
3. The phone connects with the single-use `ppt1.` token and calls
   `connection/pair` with a device label. It receives
   `{deviceId, deviceToken: "pdt1.…", roles: ["controller", "approver"]}`,
   stores it in the Keychain and reconnects with the device token.
4. The owner revokes a phone with `device/revoke`. Its socket closes with
   code 4401 (or the next upgrade gets HTTP 401) and the app wipes the
   credential and returns to the pairing screen. A 403 is treated as a
   temporary refusal, not a revocation.

## Connection behaviour

- Reconnects with exponential backoff (1 s up to 30 s), immediately when the
  app returns to the foreground.
- Durable events are acknowledged in batches (`events/ack`) so the Host keeps
  streaming to the phone.
- After a reconnect the open chat resumes its subscription from the last
  event it applied, and the Host replays what was missed. A chat that is
  mid-turn, or whose cursor the Host no longer holds, reloads its snapshot
  instead, because streaming deltas are never replayed.
- Failed actions (sending, stopping, approving, creating a chat) show a
  dismissible notice instead of being dropped silently.

## Live test against a real Host

The gated test `LiveGatewayTests` pairs through a real gateway, checks the
phone's roles, lists sessions, verifies that a phone may not list devices and
that an unknown device token is refused. It needs a Slyy Host checkout
(slyy-desktop) with mobile pairing, and macOS, because Foundation on Linux
usually lacks WebSocket support.

In the Host checkout:

```bash
cargo build -p host-core && pnpm build:js && pnpm -C packages/agent-runtime bundle
```

```bash
node apps/pi-host/dist/cli.js --port 47311 \
  --pair-mobile --public-url ws://127.0.0.1:47312/v1/racp/ws
```

```bash
target/debug/pi-desktop-host-core --gateway \
  --listen 127.0.0.1:47312 --upstream ws://127.0.0.1:47311
```

pi-host prints `PI_HOST_MOBILE_PAIRING {"qr":"…","expiresAt":"…"}`. Pass the
`qr` value (a single-use code, valid for a few minutes) to the test:

```bash
cd ios/SlyyCore
SLYY_E2E_QR='{"slyy":1,"url":"ws://127.0.0.1:47312/v1/racp/ws","token":"ppt1.…","exp":"…"}' swift test
```

To try the app itself in the simulator, use the same setup and paste the code
on the pairing screen.

## Not yet

- **Push notifications.** Approvals appear while the app is connected. Push
  will go through Slyy's own EU push relay on the organisation's VM to APNs,
  so no agent content passes through third parties.
- **Spaces tab.** Needs the workspace backend.
- **Desktop "Pair a phone" screen.** The RACP operations exist; the desktop
  UI that shows the QR code is next. Until then use `--pair-mobile`.
- Dark mode, iPad layouts, attachments and answering agent questions
  (`input.requested`) from the phone.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately as
described in [SECURITY.md](SECURITY.md).

## License

Licensed under the GNU Lesser General Public License, version 3 or (at your
option) any later version (LGPL-3.0-or-later), like the Slyy desktop app. See
[LICENSE](LICENSE) for the LGPL and [LICENSES/GPL-3.0.txt](LICENSES/GPL-3.0.txt)
for the GNU GPL v3 it builds on.
