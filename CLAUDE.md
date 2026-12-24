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
- Release: `.github/workflows/release.yml` (manual, plus twice a day when the app itself
  changed) → TestFlight. See docs/RELEASING.md.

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
- The bar (`Drunkin/Bar`) is a port of the self-hosted Drunkin web app: Bar, Pick, Log, Hunt,
  More tabs. `Bar/Logic` mirrors the web app's `shared/` (derive, picker, flavor) and stays pure
  and tested. Core Data built in code (`BarModel.model`), mirrored to the private CloudKit
  database; records point at each other by id string, no relationships. Every attribute optional
  or defaulted. Adding fields is fine; renaming or removing breaks sync. Any model change must
  also update `schema/cloudkit.ckdb` and `BarTests.testModelMatchesCloudKitSchemaFile`.
  All writes go through `BarStore`; everything goes through the `sanitized()` helpers in
  `BarSanitize.swift`. `Resources/Catalog.json` is the bundled catalog (facts and brand colors
  only), generated from the web repo's `seed/catalog.json` by `web-embed/catalog.mjs`; every
  TestFlight build regenerates it, so edit the catalog in the web repo.
- **Bottles reach phones without an app build.** A push to the web repo runs its `bottles.yml`: it
  draws only the bottles that changed (`web-embed/bottles.sh`, `kit/sources.mjs`), keeps the kit as
  the private `bottle-kit` release, and publishes it to the app's *public* CloudKit database
  (`kit/publish.mjs`, record type `BottleFile`). `Bar/Store/BottleLibrary.swift` fetches what's
  missing. Read bottles through `BottleKit.manifest` / `BottleShelf.url` and the catalog through
  `Catalog.current`, never straight from the bundle. Files are named by their content. If a change
  to the kit would break older apps, raise `FORMAT` in `kit/packs.mjs` and `BottleShelf.format`
  together. Never upload bottle art as an artifact or cache here: this repo is public.
- Batches (`Bar/Logic/Batches.swift`, the web app's `shared/batches.js`): an expression's `line`
  is its base's id; a bottle on a base carries its own `batch`, `proof`, `age`. No brand artwork or retailer images, ever.
- No third-party dependencies, no network calls besides CloudKit, no analytics. If that ever changes, update
  `PrivacyInfo.xcprivacy`, `docs/privacy.html`, and the App Privacy answers.
- `NSBonjourServices` must match `Wire.serviceType` (`drunkin-tst`).
- Bump `Wire.version` for incompatible message changes; `TastingFile.currentVersion` for file
  format changes (older apps refuse newer files with a clear message).
