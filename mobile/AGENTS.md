# Statika · nosníky — mobile app (agent instructions)

**First step of every task:** merge the open Dependabot PRs as described in [../AGENTS.md](../AGENTS.md) → "Before any task: merge Dependabot updates".

Kotlin Multiplatform + Compose Multiplatform app for Android and iOS: `:shared` (model, trainer logic, UI, tests),
`:app` (Android), `iosApp/` (XcodeGen project + Swift bridges). Architecture, build and test commands, store pages:
[README.md](README.md), [iosApp/store/README.md](iosApp/store/README.md),
[docs/google-play/README.md](docs/google-play/README.md). Project documentation and code comments are in Czech.

Everyday commands (from `mobile/`, no secrets needed):

```bash
./gradlew :shared:jvmTest          # model, steps, parity with the web generator
./gradlew :app:assembleDebug       # debug APK
./iosApp/ci.sh                     # iOS simulator tests + build + UI tests
python3 scripts/check_store.py     # store texts, IAP ids, privacy manifest, workflow triggers and paths
```

On the owner's Mac simulators and emulators are shared with other sessions. Book them; never start `emulator` or
`simctl boot` yourself and never touch a device you did not book:

```bash
~/.local/bin/devices take statika "ci.sh" --ios     # prints export IOS_SIMULATOR_UDID=…  (iPhone)
~/.local/bin/devices take statika "ci.sh" --ipad    # the same for the iPad
IPHONE_UDID=<iPhone> IPAD_UDID=<iPad> ./iosApp/ci.sh
~/.local/bin/devices release                        # right after the run
```

`ci.sh` needs both, and they take both iOS slots of the Mac. For Android: `devices take statika "<purpose>"`, then pass
the printed `ANDROID_SERIAL` to `adb` and Gradle. No free slot: wait; `devices list` shows who holds what.

## Release, signing & secrets

App slug: `statika` · Android package: `cz.usharik.statika` · iOS bundle id: `cz.usharik.statika` · fastlane root: `mobile/`
(all commands below run from the fastlane root, i.e. `cd mobile` first).

### Rules for coding agents

- **Secrets come from Infisical, through `scripts/release.sh` only.** It runs
  `msec run statika -- bundle exec fastlane "$@"`, which puts the secrets into the environment of that one process and
  creates temporary key files that are deleted when it exits.
- **Never ask for, print, log, copy or save a secret value** (keystore, passwords, service-account JSON, `.p8`, `.p12`).
  To see what is available, list names only: `msec names statika`.
- **Never create** `keystore.properties`, `pc-api-key.json`, `*.jks` / `*.keystore`, `AuthKey_*.p8`, or `signing.*`
  entries in `local.properties`. If a build cannot find a secret, the fix is to run it through `scripts/release.sh`.
- **Never commit** `google-services.json` or `GoogleService-Info.plist`. They are git-ignored and are written from
  Infisical by `Msec.firebase!` during `android build` and `ios build` / `ios beta` (or by
  `msec firebase statika [<git-toplevel>]`; pass the toplevel when you work in a git worktree). Do not remove them
  from `.gitignore`.
- **Always run `dry_run:true` first. Do a real upload only when the owner explicitly asks for it** in the current task.
  A dry run publishes nothing: it does not commit a Play edit and does not upload to App Store Connect.
  The option is strict: only `dry_run:true` (or `1`/`yes`) is a dry run and only an absent option or
  `dry_run:false` (`0`/`no`) is a real run. Any other value (a typo such as `dry_run:treu`) stops the lane with
  `Invalid dry_run value` before anything is uploaded.
- **Options are a whitelist, in the script and in the lanes.** `scripts/release.sh` accepts only
  `[platform] lane key:value …` (lower-case names, each key once). It rejects every argument that starts with `-`
  (fastlane options such as `--env`, `--verbose`, `--troubleshoot` cannot be passed through it), bare words after the
  lane, and every other spelling of the dry-run option (`dry_run=true`, `dry_run`, `dryRun:true`, `dryrun:true`,
  `--dry-run`). Do not weaken or bypass this check, and do not call `bundle exec fastlane` directly for a lane that
  needs secrets.
- **Every lane starts with `opts = Msec.lane_options!(options, :key1, :key2, …)`** listing exactly the options it
  supports (`dry_run` is always allowed), and then reads only `opts` (`opts[:dry_run]` is always `true` or `false`).
  An option the lane does not list, or a misspelled `dry_run` key, stops the lane before anything is uploaded. This is
  mandatory for lanes that change anything in Play / App Store Connect and expected for the others. When you add an
  option to a lane, add it to that list; when a lane calls another lane, pass only the keys that lane supports.
- **A dry run sends nothing to Firebase either.** In a dry run the Android build lane passes the Gradle property
  `msec.dryRun=true`, and the release build type sets Crashlytics `mappingFileUploadEnabled = !msecDryRun`, so the R8
  mapping file is uploaded only by a real release. iOS archive-only runs set `SKIP_DSYM_UPLOAD=YES`. Keep both.
- **Helper scripts are as strict as the lanes.** A release helper such as `iosApp/upload-testflight.sh` takes exactly
  `<build> [archive|upload|all]`, defaults to `archive`, and exits 2 on any other or extra argument. In `archive` mode it
  changes nothing in App Store Connect (no profile or certificate creation); a missing profile is an error.
  Upload modes run only when the real `ios beta` lane calls the script (it sets `MSEC_LANE_UPLOAD=1`); started by
  hand, the script only archives.
- **Store-admin scripts outside fastlane** (listing, screenshots, in-app products and prices, App Store Connect setup)
  change the live store and have no dry-run guarantee. Run them only on the owner's explicit request, through
  `msec run statika -- …`; read-only subcommands (status, show) are fine. Builds are never published by such scripts.
- Deploy only through the fastlane lanes below. No manual uploads, no ad-hoc `curl`/API calls to Play or App Store Connect.
- `fastlane/msec.rb` is an identical copy of `~/dev/mobile-secrets/templates/fastlane/msec.rb`. Do not edit it here.

### Local build and test (no secrets needed)

```bash
bundle install                          # once
bundle exec fastlane android test       # :shared:jvmTest (this project has no lint step)
```

Day-to-day Gradle/Xcode work (debug builds, unit tests) needs no secrets. Build and test locally first. GitHub Actions
(`.github/workflows/` in the repository root) only checks; nothing there deploys the app by itself:

| Workflow | Runs on | What it does |
|---|---|---|
| `android.yml` | push to `main` and pull requests touching `mobile/**` or `src/model/**`; manual | golden file, `check_store.py`, `:shared:jvmTest`, debug + trial release build (test ads, unsigned) |
| `ios.yml` | push to `main` and pull requests touching `mobile/**` or `src/model/**`; manual | iOS simulator tests and build (`iosApp/ci.sh`) |
| `pages.yml` | push to `main`; manual | web app tests, build, GitHub Pages |
| `ios-screenshots.yml` | manual; tag `ios-screenshots*` | store screenshots as an artifact |
| `asc-setup.yml` | manual only | App Store Connect setup commands with the GitHub secrets (changes the store: owner only) |
| `deploy.yml`, `testflight.yml` | manual only | release fallbacks, see "Fallbacks" below (`testflight.yml` asks for the build number) |

### Standard lanes

| Command | What it does |
|---|---|
| `bundle exec fastlane android test` | Local unit tests (`:shared:jvmTest`). No secrets. |
| `scripts/release.sh android build dry_run:true` | Checks the environment, writes the Firebase config, builds the signed release AAB, verifies its signing certificate against `ANDROID_UPLOAD_CERT_SHA256`. Uploads nothing. (Without `dry_run:true` the build itself is the same, but the Crashlytics plugin sends the R8 mapping file to Firebase.) |
| `scripts/release.sh android deploy track:internal dry_run:true` | test → build → read-only Play access check → Play validation of the AAB (`validate_only`, only if the versionCode is new). Publishes nothing. |
| `scripts/release.sh android deploy track:internal` | test → build → **real upload** to the track. Only on the owner's explicit request. Options of `deploy`: `track:internal\|alpha\|beta\|production` (default `internal`), `skip_tests:true` (skips the test step), `dry_run:true`. |
| `scripts/release.sh ios build build:<N>` | Signed archive only (checks certificate and provisioning profile). |
| `scripts/release.sh ios beta build:<N> dry_run:true` | Same as `ios build`: archive, no upload. |
| `scripts/release.sh ios beta build:<N>` | Archive + **real upload** to TestFlight. Only on the owner's explicit request. |

Other lanes in `fastlane/Fastfile` (read their `desc` before using them):

| Command | What it does |
|---|---|
| `scripts/release.sh android internal …` | Old name of `android deploy` (same options, same checks). |
| `scripts/release.sh android metadata dry_run:true` / `android listing dry_run:true` | Play store page (texts + graphics / texts only): Play only validates the changes in an edit that is never committed. |
| `scripts/release.sh android metadata` / `android listing` | **Publishes the Play listing**: only on the owner's request. |
| `scripts/release.sh ios listing [skip_screenshots:true] [skip_metadata:true] [version:<X.Y>]` | App Store page (texts, screenshots) through `deliver`; submits nothing for review. `skip_screenshots:true` uploads only the texts, `skip_metadata:true` only the screenshots; `version:` is the App Store version (default: `mobile/VERSION`). Changes the page: only on the owner's request. No dry run: with `dry_run:true` the lane stops before any change. |
| `bundle exec fastlane ios privacy` | App Privacy label; needs the owner's Apple ID (`FASTLANE_USER`) and 2FA, so the owner runs it. No dry run: with `dry_run:true` it stops before any change. |

Project specifics:

- **Version**: `mobile/VERSION` (`MAJOR.MINOR`, shared by Android and iOS); Android versionCode = `MAJOR*100 + MINOR`.
  A real `android deploy` stops if the versionCode is not above the published one. The iOS build number is the
  `build:<N>` option and must be above every build already in App Store Connect.
- **Android release build** (`app/build.gradle.kts`) reads the upload keystore from `ANDROID_UPLOAD_*` and the real
  AdMob ids from `ADMOB_APP_ID`, `ADMOB_BANNER_ID`, `ADMOB_INTERSTITIAL_ID` (Infisical `/apps/statika/config`).
  Without them a release build fails, unless it is a trial build with `-Pstatika.allowTestAds=true` (what CI does).
- **Firebase configs** are written to `app/src/release/google-services.json` and
  `iosApp/Statika/GoogleService-Info.plist` (both git-ignored).
- **iOS** (`ios build` / `ios beta`) runs `iosApp/upload-testflight.sh <N> archive|all` (the mode is always passed explicitly): XcodeGen project, a throwaway
  keychain with the team's distribution certificate, the "Statika App Store" profile fetched through the App Store
  Connect API, archive in `build/ios/Statika-<N>.xcarchive`. The archive-only mode sends nothing out
  (`SKIP_DSYM_UPLOAD=YES`: no dSYM upload to Crashlytics; that happens in the real `ios beta`). The iOS AdMob ids are not secrets and live in
  `iosApp/project.yml` (Release config). Needs Xcode, `xcodegen` and JDK 21.
- **Store-admin scripts of this repository** (outside fastlane; they change the live store and have no dry run):

  | Script | Read-only | Changes the store (owner's explicit request only) |
  |---|---|---|
  | `iosApp/store/tools/asc_setup.py` | `status` | `price-free`, `age-rating`, `iap`, `review-notes`, `set-version`, `attach-build` (attaches an already uploaded build to the version), `submit` (sends the version for App Review), `cancel-review` |
  | `iosApp/store/tools/asc_listing.py` | `verify` | `metadata`, `screenshots`, `review`, `availability` |
  | `iosApp/store/asc.sh <command>` | wrapper only | runs the command with the App Store Connect key from Infisical (`msec run statika`); what changes depends on the command |
  | `.github/workflows/asc-setup.yml` | `status` | the same `asc_setup.py` commands with the GitHub secrets, manual only |
  | `setup-github-secrets.sh` | without `--apply` | deprecated; `--apply` overwrites the GitHub secrets. Do not run. |

  `asc_setup.py` and `asc_listing.py` refuse an unknown or extra argument (`dry_run:true`, `--dry-run`) with exit
  code 2 before they contact App Store Connect; they have no dry run, so do not expect one from an option.
  None of them uploads a build: binaries reach Play and TestFlight only through `android deploy` and `ios beta`
  (`iosApp/upload-testflight.sh` refuses its upload modes unless that lane started it). `iosApp/store/capture_screenshots.sh`,
  `scripts/check_store.py` and `iosApp/store/tools/lint_privacy_manifest.py` are local and touch no store.
- The expected upload certificate SHA-256 starts `F7:3A:39:D7` and ends `E7:77` (full value: `ANDROID_UPLOAD_CERT_SHA256`).

Before pushing a change that touches the build, signing, versions or fastlane, run:

```bash
scripts/release.sh android deploy track:internal dry_run:true
scripts/release.sh ios beta build:<next> dry_run:true
```

### Where the secrets live

Infisical project **Main** (`2e201525-a8e8-4d99-802e-f17d1355659a`), environment `prod`:

| Path | Contents |
|---|---|
| `/shared/google-play` | Play service account (one for all apps) |
| `/shared/apple` | App Store Connect API key, distribution certificate, team id |
| `/apps/statika/android` | package name, upload keystore, its passwords and alias, upload certificate SHA-256 |
| `/apps/statika/ios` | bundle id |
| `/apps/statika/firebase` | `google-services.json` / `GoogleService-Info.plist` (base64) |
| `/apps/statika/config` | other app keys (ads etc.) |

The registry of every secret (Infisical path, origin, expiry, how to recover it) is `~/dev/mobile-secrets/registry.toml`;
the standard is `~/dev/mobile-secrets/docs/standard.md`. A new secret goes into the registry first, then into Infisical.
Adding or rotating secrets is the owner's job: propose the change, do not do it yourself.

### Fallbacks (not the normal path)

- **GitHub Actions deploy workflows** (`deploy.yml`, `testflight.yml`) are `workflow_dispatch` only: a manual fallback
  for when the local machine is unavailable. Do not trigger them, and do not add push/tag triggers to them.
- **`mobile/setup-github-secrets.sh` is deprecated.** It pushed secrets from local files to GitHub; do not run it and
  do not recreate the files it reads.
- **Legacy `local.properties` signing** (`statika.signing.*`, also as `-Pstatika.signing.*`) is used by Gradle only
  when `ANDROID_UPLOAD_KEYSTORE_PATH` is not set, i.e. for a manual `./gradlew` build, and it logs a warning. The
  same goes for the AdMob ids: `statika.admob.*` is read only when the `ADMOB_*` variable is not set. Deploy lanes
  never use these fallbacks: they fail without the Infisical environment. Do not extend them or depend on them.

### Troubleshooting

| Symptom | What to do |
|---|---|
| `Missing in the environment: …` | The lane was started without secrets. Run it through `scripts/release.sh`, not `bundle exec fastlane` directly. |
| Infisical asks to log in / returns 401 / no secrets injected | The session expired. Ask the owner to run `infisical login`; do not look for tokens yourself. |
| `msec` not found | `git clone` the owner's `mobile-secrets` repository into `~/dev/mobile-secrets` (the script falls back to `~/dev/mobile-secrets/bin/msec`), or set `MSEC=/path/to/msec`. |
| `… is not git-ignored (or is already tracked)` | Add the Firebase config path to `.gitignore` and `git rm --cached` it. Never commit the file to make the error go away. |
| `Invalid dry_run value …` | The `dry_run:` option is misspelled. Nothing was uploaded; rerun with `dry_run:true` (or without the option only if the owner asked for a real upload). |
| `Unknown option "…" for this lane. Supported options: …` | The lane got a `key:value` it does not support (usually a typo). Nothing was uploaded; use one of the listed options. If the option is new, add it to the lane's `Msec.lane_options!` list; never remove the check. |
| `Option "…" is not understood: the dry-run option is spelled exactly dry_run:true` | A variant such as `dryRun:true` / `dryrun:true` was passed. Nothing was uploaded; rerun with `dry_run:true`. |
| `release.sh: …` (exit code 2), e.g. options not supported / not in `key:value` form / key repeated | `scripts/release.sh` refused the arguments before starting fastlane, so nothing ran. Use `[platform] lane key:value …` only; no `--options`. |
| `… is a symlink; refusing to write a Firebase config through a link` | The Firebase config path (or a directory above it) is a symlink. Remove the link; the lane writes a regular file there. Do not point the path elsewhere. |
| `… is not fully signed` / `failed signature verification` / `different signers` | **Stop and report to the owner.** The AAB has entries without a valid signature, was changed after signing, or has more than one signer. Rebuild with `scripts/release.sh android build`; never upload such a bundle or bypass `Msec.verify_aab!`. |
| `Cannot verify the AAB signature: … JDK 11+ is required` | `Msec.verify_aab!` runs a small Java verifier with `java` (`$JAVA_HOME/bin/java` if set). Use the JDK the Android build uses. |
| `… is signed with the wrong key` (fingerprint mismatch) | **Stop and report to the owner.** The AAB was not signed with the upload keystore from Infisical (wrong keystore, debug key or the legacy fallback). Do not "fix" it by changing `ANDROID_UPLOAD_CERT_SHA256`, by editing or skipping `Msec.verify_aab!`, or by re-signing by hand. |
| `google-services.json is for X, not for cz.usharik.statika` | The Firebase secret in Infisical belongs to another app. Stop and report it. |
| Dry run says the validation upload was skipped | The versionCode is not above the published one. That is expected for an unchanged version; bump the version if you need Play to validate the bundle. |
| Play API 401/403 in the access check | The service account has no access to `cz.usharik.statika`. Report it to the owner; do not create or request another key. |
