# Architecture

Consolarr is a melos/pub-workspace monorepo. The root `pubspec.yaml` lists the
workspace members; `flutter pub get` at the root resolves everything into one
`pubspec.lock`.

```
apps/consolarr  ────────────┐          (foss app + shared app library)
apps/consolarr_play ──────► consolarr   (Play entry point, only place for telemetry SDKs)

            ┌─────────── features (apps/consolarr/lib/features/*) ───────────┐
            ▼                ▼                 ▼               ▼              ▼
     design_system         l10n         observability      arr_api      torrent_clients
                                                              │               │
                                                              ▼               ▼
                                                            core ◄──────── security
```

## Packages

| Package | Kind | Depends on | Purpose |
| --- | --- | --- | --- |
| `core` | pure Dart | - | `ServerProfile`, `Result`/`AppError` + `ErrorCategory`, `CleartextPolicy`, `ParsedRows`, and the one off-isolate parse helper (`ParseRunner`, `isolateRunner`, `parseOffIsolate`, 64 KB threshold; imports only `dart:isolate`). `arr_api` and `torrent_clients` keep their old names as thin delegates. |
| `security` | pure Dart | `core`, `dio` | `SecretStore`, `PinStore` (+ `PinKey`, `UserPinConfirmation`, `decidePin`), `SecureHttpClientFactory` contracts. The only package allowed to touch TLS trust. |
| `arr_api` | pure Dart | `core`, `security` | Sonarr client and models (`RadarrApi` interface only). |
| `torrent_clients` | pure Dart | `core`, `security` | `TorrentClient` interface and the qBittorrent, Transmission and Deluge clients. |
| `observability` | pure Dart | - | `CrashReporter`, `Analytics`, `ConsentStore` + no-ops, `Redactor`, `AppLogger`. No SDKs. |
| `design_system` | Flutter | - | Tokens, theme, bundled Inter font. |
| `l10n` | Flutter | `material_ui` | Generated `AppLocalizations`, merged from feature ARBs. |
| `test_harness` | Flutter, dev-only | `design_system`, `l10n`, `dio` | Matrix pumping, accessibility, goldens, fault injection, first-frame guard. |
| `apps/consolarr` | Flutter app | UI packages + `observability` | App shell, router, features. Library + `main.dart`. |
| `apps/consolarr_play` | Flutter app | `consolarr`, `observability` | Play entry point. |

See `docs/patterns.md` for the feature layout, provider and error
conventions. App data (server profiles, cached payloads, app state) lives in a
drift database whose generated code is built, not committed (as are the
event catalog and the merged localizations: `dart run melos run codegen`).

## Dependency rules

1. **Features depend on packages, never the other way round.** Packages must
   not import from `apps/`.
2. **`core` and `security` have no UI.** They must not depend on Flutter,
   `design_system`, `l10n` or `material_ui`. Keep them pure Dart so they can be
   unit-tested with `dart test` semantics and reused.
3. **API packages (`arr_api`, `torrent_clients`) depend on `core` only** (plus
   `security` for HTTP when implemented), never on UI packages.
4. **`observability` has no third-party SDKs.** Telemetry SDKs may only be
   added to `apps/consolarr_play`, wired in by overriding Riverpod providers
   (`crashReporterProvider`, `analyticsProvider`, `consentStoreProvider`).
   A test walks the resolved dependency graph (`dart pub deps --json`) and fails
   if the foss app gains a telemetry dependency, direct or transitive.
5. **`test_harness` is a dev dependency only**; production code never imports it.
6. **All HTTP goes through `SecureHttpClientFactory`.** TLS trust APIs
   (`badCertificateCallback`, `onBadCertificate`, `HttpOverrides`,
   `setTrustedCertificates`, `withTrustedRoots: false`) are only allowed in
   `packages/security/lib/src/http/secure_http_client_factory.dart` (lint +
   Semgrep; the test harness's access guard may name `HttpOverrides` to observe
   client creation). The rule also covers generated `*.g.dart` files, and CI
   fails on any `// ignore: consolarr_...`, `type=lint` or `nosemgrep` /
   `nosem` suppression (line or block comment, wherever it sits on the line)
   that is not in `tools/ci/suppression_allowlist.txt`; Semgrep also runs with
   `--disable-nosem`. Only real build output (`build/`, `apps|packages|tools/*/build/`)
   is excluded from analysis and scanning, the repo guard rejects tracked files
   under any `build/`, and every nested `analysis_options.yaml` must include the
   root one so the plugin stays loaded. `UserPinConfirmation.userAccepted` is
   matched by constructor name, so aliases and tear-offs are caught. `.github/CODEOWNERS` requires
   the owner's review for `packages/security/**`, `tools/**` and `.github/**`.
7. **No hardcoded user-facing text.** Strings live in per-feature ARB files.

## Application shell

- `MaterialApp.router` (`go_router`) inside a Riverpod `ProviderScope`.
- Navigation (NAV-01, NAV-03, NAV-04): a stateful outer shell with one branch
  per `AppDestination` and a navigation drawer; a service with pages has a
  nested shell with a floating bottom bar of `AppSection`s and `AppBarAction`s.
  Full-screen flows sit on the root navigator above both. Pages are keyed by
  the profile epoch; system back follows a fixed order and exits only from
  Dashboard's root. Pushed pages use the theme's Android transition, a
  cross-fade under reduced motion. The model and how to extend it are in
  [patterns.md](patterns.md#7-navigation-nav-01-nav-03-nav-04).
- Localizations and theme come from `l10n` and `design_system`; dark is the
  default.
- Nothing runs before the first frame: `main()` only calls `runApp`; routers
  and providers are created lazily.

## Cleartext traffic

Dart's own sockets (`dart:io`) do not consult Android's network security
configuration, so the manifest flag (`usesCleartextTraffic="false"`) only covers
platform HTTP stacks. Per-server cleartext opt-in is therefore enforced in Dart
by `CleartextPolicy` (package `core`), which every client factory must call.

## Certificate pinning contract (TOFU)

- A pin is addressed by `PinKey` (server-profile id, normalised host, explicit
  port) and holds a SHA-256 `CertificateFingerprint`.
- `decidePin` is evaluated for **every** TLS connection, not only when the
  platform rejects the chain. A pinned server presenting a different
  certificate is blocked even if that certificate chains to a system CA.
- With no pin and an untrusted chain the verdict is `unpinnedUntrusted` and the
  bad-certificate callback returns `false`; only the confirmation UI may then
  create a pin.
- `PinStore.write`/`clear` require a `UserPinConfirmation` bound to exactly the
  key and fingerprint the user saw. A Semgrep rule rejects constructing it
  outside the confirmation UI.
- `ServerProfile.parse` rejects credentials and query strings in the address.

## Localization pipeline

1. Hand-written ARB files per feature:
   `apps/consolarr/lib/features/<feature>/l10n/app_{en,ar}.arb`, plus
   `apps/consolarr/lib/shared/l10n/` for strings several features use.
2. `dart run melos run codegen` (or `melos run l10n` alone) merges them
   (failing on duplicate keys) into `packages/l10n/lib/arb/`, generates
   `app_en_XA.arb` (accented, ~40% longer; never hand-edited) and runs
   `flutter gen-l10n`. The output is **git-ignored** and generated by CI
   before analyze, test and build.
3. `packages/l10n/test/l10n_keys_test.dart` fails on missing/extra keys, missing
   `@description`, unused keys (real `l10n.<key>` / `AppLocalizations.of(..).<key>`
   accessors only; comments and string contents are ignored; keys listed in
   `shared/l10n/reserved_keys.txt` are tolerated until used) or stale generated
   files.
4. Use `appLocalizationsDelegates` (not the generated
   `AppLocalizations.localizationsDelegates`) with `MaterialApp`, because the
   Material library now lives in the `material_ui` package.

## Quality gates

See `.github/workflows/ci.yml`. In short: format, analyze (VGA lints plus
`tools/consolarr_lints`), SPDX, suppression guard, tests with coverage and goldens, gitleaks (pinned release
binary, checksum-verified, with a planted-token canary), osv-scanner (both
lockfiles), Semgrep (hash-locked install), licence check, Gradle wrapper
validation, repo guard (clean-room terms from a secret, never printed),
debug builds of both apps with assertions on the **merged** Android manifest
(only INTERNET and the app-lock biometric permissions USE_BIOMETRIC and USE_FINGERPRINT requested, backup and network-security resources present, no advertising or analytics metadata, only the launcher activity exported) and an arm64
release APK size gate (20 MiB). Release builds without `key.properties` are
refused unless debug signing is explicitly allowed (CI does). A nightly workflow runs an emulator smoke
test on API 34.

### CI layout notes

- **Tests run in four legs** (`test-shards` in `ci.yml`): every package except
  the app (`melos exec --ignore=consolarr --dir-exists=test`, which includes the
  l10n key check in `packages/l10n`) and the app in three shards
  (`flutter test --total-shards 3 --shard-index 0..2`; the index is 0-based). The required check "Unit, widget and
  golden tests" is a gate job that is green only when all four legs are; a
  failed, skipped or cancelled leg turns it red. Coverage and golden-failure
  artifacts are uploaded per leg.
- **The Android NDK and CMake are cached** (`.github/actions/android-ndk-cache`).
  The NDK version is read from the pinned Flutter SDK and the key from
  `.fvmrc`. Only pushes to `main` save the cache; pull requests, the signing
  dry run and the nightly only restore it. To confirm it works, open a build
  job of a pull request opened after a run on `main` has saved the cache: the
  "Restore the Android NDK and CMake" step reports a cache hit and the build log
  has no "Installing NDK" line. `release.yml` does not use it.
- **Docs-only pull requests skip the heavy steps** (`tools/ci/changed_scope.sh`,
  run through `.github/actions/changed-scope`). On a `pull_request` the static,
  test-leg and build jobs check out two commits and classify
  `git diff --name-only --no-renames HEAD^1 HEAD` (the merge commit against the
  base). Only if every changed file is `docs/**`, a root `*.md` other than
  `README.md`, an issue or pull request template, `.agents/**`, `.claude/**`,
  `.mcp.json` or `LICENSE` is `code` false. Any error, an empty diff, any other
  path or a push gives true. The jobs still run and keep their names; only
  Flutter setup, analysis, tests and builds are skipped (the steps test
  `code != 'false'`, so a missing output runs them). The supply-chain job
  (gitleaks over the full history, repo guard, Semgrep, osv, licences), the
  workflow lint, and the SPDX, suppression and analysis-options checks always
  run. `README.md` counts as code because an app test reads it. The gate "Unit,
  widget and golden tests" is unchanged: green only if every leg succeeded.
- **The sqlite3 hook output is cached** (`.github/actions/hooks-cache`). The
  `sqlite3` package's build hook downloads a prebuilt library from GitHub
  Releases and checks it against SHA-256 hashes pinned in the package; that
  download intermittently fails ("Unexpected response code: 618
  jwt:expired"). The Dart hooks runner keeps hook outputs, and that download,
  in `.dart_tool/hooks_runner` at the workspace root
  (`shared/sqlite3/build/download-*/libsqlite3.*`). The directory is restored
  in every job that runs `flutter test` or builds (test legs, both build
  jobs, the signing dry run, the nightly), keyed on `pubspec.lock`, `.fvmrc`,
  OS and architecture. On an exact hit the hooks runner skips the hook and
  reuses the cached output without re-checking the library: the entry is
  trusted because only pushes to `main` write it (the same model as the NDK
  cache). The pinned SHA-256 is checked only when the hook re-runs, for example
  after an input or lockfile change. Entries are `tests` (host
  library) and `android` (host plus the Android ABIs). Only pushes to `main`
  save them (one leg per key), so a pull request restores a cache that only
  `main` wrote, and a pull request that changes `pubspec.lock` downloads
  until it is merged. `release.yml` does not use it: the signed release build
  always downloads fresh and verifies the hashes. To confirm a hit, open
  a job on a pull request opened after a run on `main` saved the cache: the
  "Restore the Dart hook outputs" step reports a cache hit. Locally,
  restoring `.dart_tool/hooks_runner` into a clean checkout and running
  `flutter test` with an unreachable proxy still passes, and without the
  directory it fails with "attepted to download".
- A running job on `main` is never cancelled (those jobs write the caches). A
  `main` run still queued can be replaced by a newer push, which is fine: the
  newer run saves the same caches. Putting the commit SHA in the group would
  let `main` runs race to save one key, so it is not done. Superseded pull
  request runs are cancelled. Only one build leg (`consolarr`) saves the NDK
  cache, and one test leg (`app 1/3`) the hook outputs, because a key can be
  created once.
