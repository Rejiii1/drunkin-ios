# Releasing Drunkin to the App Store

Everything that builds and signs runs on GitHub's macOS runners, so no Mac is required. You do
need an iPhone to test on and an Apple Developer Program membership ($99/year, Apple's fee; there
is no hosting cost).

## One-time setup

### 1. Apple Developer Program
Enroll at <https://developer.apple.com/programs/enroll/> (individual is fine). Note your
**Team ID** (Membership details page, 10 characters).

### 2. Register the bundle ID and create the app
Pick a reverse-DNS prefix you own (for example `com.yourname`). The repo only holds the
placeholder `com.example`; your real prefix goes in the `BUNDLE_ID_PREFIX` repository variable
(CI) and in the gitignored `Config/Local.xcconfig` (a Mac, if you ever use one).

1. <https://developer.apple.com/account/resources/identifiers/list> → **+** → App IDs → App →
   Bundle ID **explicit** `<prefix>.drunkin`, description "Drunkin". No capabilities needed
   (Multipeer Connectivity needs no entitlement).
2. <https://appstoreconnect.apple.com/apps> → **+ New App** → iOS, name **Drunkin**, language
   English (U.S.), bundle ID `<prefix>.drunkin`, SKU `drunkin-ios-1`, Full Access.
   If the name is taken, use the fallback in [listing.md](app-store/listing.md).

### 3. App Store Connect API key (lets CI sign and upload)
App Store Connect → Users and Access → **Integrations** → App Store Connect API → Team Keys →
**+**. Name `GitHub Actions`, access **Admin** (needed so Xcode can create the distribution
certificate and profile in the cloud). Download the `.p8` once; note the **Key ID** and the
**Issuer ID**.

### 4. GitHub secrets and variables
Repo → Settings → Secrets and variables → Actions:

| Kind | Name | Value |
|---|---|---|
| Variable | `BUNDLE_ID_PREFIX` | your prefix (step 2) |
| Secret | `APPLE_TEAM_ID` | Team ID from step 1 |
| Secret | `ASC_KEY_ID` | Key ID from step 3 |
| Secret | `ASC_ISSUER_ID` | Issuer ID from step 3 |
| Secret | `ASC_KEY_P8_BASE64` | the `.p8` file, base64: PowerShell `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8"))` |
| Secret | `PERSONAL_TERMS` | private words for the CI privacy scan, comma separated |
| Secret | `CLOUDKIT_MANAGEMENT_TOKEN` | CloudKit Console → API Access → Management Tokens (for the schema workflow) |

The same Apple values work for every app on the team, so they can be copied from another repo.
Each TestFlight run revokes the development certificates earlier CI runs created
(`scripts/revoke-ci-dev-certs.mjs`), so Apple's certificate limit is never hit.

Then delete the `.p8` from your Downloads (keep a copy in your password manager).
Repo → Settings → Environments → `release` → add yourself as a required reviewer, so nobody can
upload a build without your approval.

### 4b. iCloud for the Home bar shelf
1. Identifiers → your App ID → enable **iCloud** (CloudKit) and **Push Notifications**.
2. Identifiers → iCloud Containers → **+** → `iCloud.<prefix>.drunkin`, then assign it to the App
   ID's iCloud capability. (Automatic signing in the release workflow may create these itself.)
3. CloudKit schema (once, and after any model change). TestFlight and App Store builds always
   use CloudKit's **Production** environment, which needs the schema deployed from Development:
   1. Actions → **CloudKit schema** → Run workflow with **import** (uploads `schema/cloudkit.ckdb`
      to Development; needs `CLOUDKIT_MANAGEMENT_TOKEN`). Or: Actions → **TestFlight** with
      **cloudkit_env = Development**, install it, open the Home bar tab once on Wi-Fi.
   2. [CloudKit Console](https://icloud.developer.apple.com) → the container → check that
      `CD_ShelfBottle` and `CD_WishItem` have `CD_moveReceipt` as **Bytes**, and that
      `cloudkit.share` exists → **Deploy Schema Changes**.
   3. Run TestFlight with **Production** from then on. Data from a Development build stays in
      Development.

   Production fields can never be removed or change type, so check the types before deploying.

### 4c. Bottles without an app update
New bottles go from the web repo to every phone through the app's public iCloud database. Once:

1. Actions → **CloudKit schema** → **import**, then [CloudKit Console](https://icloud.developer.apple.com)
   → the container → **Deploy Schema Changes** (adds the `BottleFile` record type).
2. Make a key pair: `openssl ecparam -name prime256v1 -genkey -noout -out eckey.pem`, then
   `openssl ec -in eckey.pem -pubout`.
3. CloudKit Console → the container → **Production** → Tokens & Keys → Server-to-Server Keys → **+**
   → paste the public key → Save. Note the Key ID.
4. In the **web repo**: Settings → Secrets and variables → Actions → secrets `CLOUDKIT_KEY_ID` and
   `CLOUDKIT_PRIVATE_KEY` (all of `eckey.pem`), and the variable `CLOUDKIT_CONTAINER`
   (`iCloud.<prefix>.drunkin`). Then keep `eckey.pem` in your password manager and delete the file.
5. Web repo → Actions → **Bottles** → Run workflow. The first run uploads every bottle.

After that, each push of bottles to the web repo's main reaches phones by itself, the next time the
app opens (Settings → Bottles shows when). Until it's set up, new bottles come with app builds.

### 5. Privacy policy and support pages (required)
Apple requires a public Privacy Policy URL and Support URL. They're in `docs/`.
1. Replace `SUPPORT_EMAIL` in `docs/privacy.html` and `docs/support.html` with a real address
   you'll answer (Apple and users will use it).
2. Publish `docs/` somewhere public and free:
   - **GitHub Pages** (Settings → Pages → Deploy from branch → `main` / `/docs`). Free for public
     repos; private repos need GitHub Pro. The app links to
     `https://rejiii1.github.io/drunkin-ios/privacy.html` and `.../support.html`.
   - If you host it elsewhere, update `AppLinks` in `Drunkin/Views/SettingsView.swift` and the
     URLs in [listing.md](app-store/listing.md).

## Every release

1. Bump nothing by hand: the build number is the workflow run number.
2. Actions → **TestFlight** → Run workflow (enter a version like `1.0.1` for updates, blank for
   1.0.0) → approve the `release` environment.
3. ~10 to 15 minutes later the build shows in App Store Connect → TestFlight. Answer nothing for
   export compliance (Info.plist already says no non-exempt encryption).

The workflow also runs on its own every day at 10:00 UTC, and uploads a build only when the app
has changed since the last successful TestFlight run: this repo, or the parts of the web repo that
are built in (the bar's room). New bottles alone don't count once they reach phones through iCloud
(4c). Otherwise that run finishes in seconds without building. It tries again at 20:00 UTC, because GitHub sometimes cancels a build when no Mac runner
frees up within 15 minutes; schedules also often start hours late.

4. Install via the TestFlight app on two iPhones. Run through the
   [test plan](#test-plan-before-submitting).
5. App Store Connect → version page → pick the build, fill in [listing.md](app-store/listing.md),
   [review-notes.md](app-store/review-notes.md), [age-rating.md](app-store/age-rating.md),
   App Privacy = "Data Not Collected", upload screenshots → **Add for Review** → Submit.

## Screenshots

Need 3 to 10 at **6.9"** (1320 × 2868 or 1290 × 2796). Easiest without a Mac: on an iPhone 16/17
Pro Max (or Plus/Air at 1290 × 2796), install the TestFlight build, host a tasting with the
Bourbon basics template, score a few pours, and take screenshots (side + volume up). AirDrop them
to your PC and upload them as-is. Screenshots from a smaller iPhone are rejected for the 6.9" slot.

## Test plan before submitting

- [ ] Fresh install: age gate shows; "No" blocks; "Yes" continues and is remembered.
- [ ] Host a tasting on phone A; join code shows; phone A asks for Local Network once.
- [ ] Phone B: Join → sees the tasting → wrong code fails → right code joins → pick name.
- [ ] Both score a pour: hidden on B until A scores too, then reveals on both with a toast.
- [ ] Airplane mode with Bluetooth on (no Wi-Fi network): still syncs.
- [ ] B scores while A's app is in the background; reopen A; B's score arrives.
- [ ] Host tools: Reveal now / Hide again; remove from table; rename; bench; edit menu; clear scores.
- [ ] Add a profile photo on B; shows on A.
- [ ] Share tasting file from A → AirDrop to B → opens in Drunkin as a saved copy.
- [ ] Hand off hosting A → B; A rejoins as a guest automatically.
- [ ] Settings → Delete all data works.
- [ ] VoiceOver reads the score buttons and chips; Large text doesn't clip.

## If App Review pushes back

- **1.4.3 / alcohol**: point to the age gate, 18+ rating, and that the app is a scorecard. Don't
  add features that reward drinking more.
- **4.2 minimum functionality**: unlikely for a native app, but the review notes explain how to
  use every feature on one device.
- **2.1 can't test multi-device**: the review notes already cover single-device use; offer a
  video of two phones syncing if asked.
- **5.1.1 privacy**: the app collects nothing; the policy URL must load.
