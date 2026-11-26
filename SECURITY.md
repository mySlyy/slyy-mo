# Security Policy

The Slyy iOS client holds a device credential that can start agent turns and
approve agent actions in its owner's Slyy. We take reports about it seriously.

## Reporting a vulnerability

Please report suspected vulnerabilities **privately** through GitHub's
security advisories for this repository:
[Report a vulnerability](https://github.com/mySlyy/slyy-mo/security/advisories/new).

Do not open a public issue, pull request or discussion for a security
problem. Include what you found, how to reproduce it, the app version and iOS
version, and the impact you expect. We will acknowledge the report, keep you
informed while we work on a fix, and credit you in the advisory if you wish.

## Scope

In scope: this repository's code, for example the pairing flow and QR
parsing, credential storage in the Keychain, the RACP WebSocket client, the
approval gate (Face ID / Touch ID / passcode) and anything that could leak or
misuse the device token.

Issues in the Slyy Host, the gateway (`host-core --gateway`) or the desktop
app belong to those projects; if unsure, report here and we will route it.

## Supported versions

Only the latest release and `main` receive security fixes.
