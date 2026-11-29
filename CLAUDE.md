# Drunkin (iOS) — Project Guide for Claude

Native SwiftUI iPhone app for blind-scored tastings. Ported from the Deer Camp PWA
(a self-hosted web app), but with **no server**: phones sync peer-to-peer. Read README.md first.

## Hard rule: no personal data in this repo

The repo is public. Never commit real names of guests, emails, hostnames, IPs, paths from
personal machines or servers, secrets, real tastings, exports or git history from other repos.
Use placeholder data and `com.example`. Run `scripts/scan-personal-data.sh` before every push
(`scripts/install-hooks.sh` adds it as a pre-push hook; CI runs it too). Commit with a GitHub
noreply email.

## Build

- The user is on Windows. There is no local Swift toolchain: **CI is the compiler.** Push and
  check `gh run list -w CI` / `gh run view <id> --log-failed`. Keep changes compiling.
- `project.yml` is the source of truth (XcodeGen). `Drunkin.xcodeproj` and `Drunkin/Info.plist`
  are generated and gitignored. Info.plist keys go in `project.yml` → `targets.Drunkin.info`.
- Bundle ID is `$(BUNDLE_ID_PREFIX).drunkin`; the prefix comes from `Config/Base.xcconfig`
  (placeholder) overridden by gitignored `Config/Local.xcconfig`. Never hardcode it.
- Swift 5 language mode, minimal concurrency checking. `AppModel`, `HostService`,
  `GuestService` are `@MainActor`; Multipeer delegate methods are `nonisolated` and hop to main
  with `DispatchQueue.main.async { MainActor.assumeIsolated { … } }` (keeps message order).
- Release: `.github/workflows/release.yml` (manual) → TestFlight. See docs/RELEASING.md.

## Invariants

- **Hidden scores never leave the host** until revealed. `Tasting.snapshot(for:)` is the only
  thing sent to guests; `TastingFile.results` the only thing in share files. Tests in
  `EngineTests`/`SharingTests` guard this. Don't add fields to either without checking.
- Each phone only writes its own entries. Host applies guest edits only for the taster bound to
  that phone (`Member.tasterID`), only for known pours, only at the current reset generation,
  and only if `rev` is newer. Scores lock once revealed; notes don't.
- Everything from a peer or file goes through `Sanitize` / `sanitizedImport` / `ImageTools`.
  New fields need the same treatment.
- Store only token **hashes** on the host. Tokens live in the guest's Keychain.
- App Review 1.4.3: never add features that encourage drinking more (no drinking games, no
  volume counters). The app is a scorecard. Age gate + 18+ rating stay.
- Home bar shelf (`Drunkin/Shelf`): Core Data built in code (`ShelfModel.model`) mirrored to the
  private CloudKit database. Every attribute optional or defaulted, no unique constraints.
  Adding fields is fine; renaming or removing breaks sync. Any model change must also update
  `schema/cloudkit.ckdb` and `ShelfTests.testModelMatchesCloudKitSchemaFile`. All writes go
  through `ShelfStore`; pure rules live in `Shelf/Logic` with tests; imports go through
  `ShelfFile.decode` (sanitized). Track fill level, never consumption. No brand artwork.
- No third-party dependencies, no network calls besides CloudKit, no analytics. If that ever changes, update
  `PrivacyInfo.xcprivacy`, `docs/privacy.html`, and the App Privacy answers.
- `NSBonjourServices` must match `Wire.serviceType` (`drunkin-tst`).
- Bump `Wire.version` for incompatible message changes; `TastingFile.currentVersion` for file
  format changes (older apps refuse newer files with a clear message).
