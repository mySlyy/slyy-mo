# Contributing

Thanks for helping improve the Slyy iOS client. Small, focused pull requests
are easiest to review.

## Ground rules

- The app stays native and lean: SwiftUI, Foundation, Security,
  LocalAuthentication and VisionKit. Please do not add third-party
  dependencies.
- User-facing text goes into both `ios/Slyy/en.lproj` and
  `ios/Slyy/de.lproj` (German uses the formal "Sie").
- `RacpModels.swift` is generated. Change the contract in
  `contract/racp.schema.json` (vendored from the Slyy Host) and run
  `node scripts/gen-racp-swift.mjs`; never edit the generated file by hand.
- Protocol logic belongs in `ios/SlyyCore`, with unit tests, so it can be
  tested without a simulator.
- Write code, comments and commit messages in English. Use
  [Conventional Commits](https://www.conventionalcommits.org/)
  (`feat(ios): …`, `fix: …`, `ci: …`) and explain *why* in the body.

## Before you open a pull request

```bash
node scripts/gen-racp-swift.mjs --check
node scripts/check-strings.mjs
(cd ios/SlyyCore && swift test)
(cd ios && xcodegen generate && xcodebuild build -scheme Slyy \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO)
```

CI runs the same checks on every pull request.

## Security

Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md),
not in a public issue.

## License

By contributing you agree that your contribution is licensed under the
GNU LGPL-3.0-or-later, like the rest of this repository.
