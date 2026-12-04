# Security policy

## Reporting a vulnerability

Please report vulnerabilities **privately** using GitHub Security Advisories:
open the repository's **Security** tab and choose **Report a vulnerability**
(a private advisory). Do not open a public issue, pull request or discussion
for a suspected vulnerability, and do not include real server addresses,
credentials or personal data in your report.

You can expect an acknowledgement within a few days. We will keep you
informed, credit you if you wish, and publish an advisory when a fix is
released.

## Supported versions

Consolarr is pre-release and has had no store release yet, so only the
current `main` branch is supported. Fixes land on `main`.

## Security posture

- No telemetry SDKs in the foss app; any future telemetry is opt-in and lives
  only in the Play entry point. A test walks the resolved dependency graph of
  both apps for advertising, analytics and crash SDKs; the Play allowlist is
  empty.
- Android: `allowBackup="false"` with empty-by-exclusion data-extraction and
  backup rules; platform cleartext denied (per-server cleartext opt-in is
  enforced in Dart); R8 and obfuscation for release builds; deep links off;
  the root view ignores touches while another window covers it (tapjacking).
- Permissions (the merged manifest is checked in CI and may request nothing
  else):
  - `INTERNET`: to reach the servers you add.
  - `USE_BIOMETRIC`: the opt-in app lock (the system authenticator).
  - `USE_FINGERPRINT`: merged by `androidx.biometric` for the API 26-27
    fallback of that same prompt. Not used for anything else.
- Secrets live only in the Android Keystore-backed store. A Keystore error is
  never turned into "empty": the store is opened with `resetOnError: false`,
  reads fail closed (`SecretStoreUnavailable`), and the only way to clear is
  the user-confirmed "Reset secure storage" action. A pinned server whose pin
  disappeared is shown as a pin mismatch, never as a first-use prompt.
  Some Keystore failures (for example `UnrecoverableKeyException` or
  `ProviderException`) are not cleared by the plugin even with
  `resetOnError: true`: the in-app reset then fails closed and says "reset
  failed", and the only recovery is Android "Clear storage" for the app, which
  deletes all local data.
- Session cookies and ids (qBittorrent, Deluge, Transmission) are accepted
  only from a response whose **final hop** is the configured server's origin.
- Enhanced metadata (opt-in, **off by default**, user's own token): the only
  hosts the app may contact by itself are `api.themoviedb.org`,
  `image.tmdb.org` and `artworks.thetvdb.com`
  (`packages/core/lib/src/metadata_hosts.dart`), through
  `SecureHttpClientFactory.createPublic`: https only, platform trust only, no
  redirect off the host, read-only, an allowlist of headers (no server key,
  cookie, Basic login or custom header), the same size and time limits as the
  server client. With the setting off no public client exists.
  - **The TMDB token** is the user's own read access token; the app ships no
    key. It is stored only in the secret store under the reserved key
    `app/tmdb_token` (server ids are 32 hex characters, so they never
    collide), read for each request and never held in a provider, and it
    leaves the device only as an `Authorization: Bearer` header to
    `api.themoviedb.org`: never in a URL or query, a log line, the
    diagnostics bundle (a saved token is always a known value of the
    scrubber, whenever the secret store is readable and whatever the switch
    says; reading it makes no request), an event or a crash payload. "Reset
    secure storage" deletes it. A `401` stops its use for the rest of the session. A test with a
    recording local TLS server and a run-time canary checks every one of
    those places (`apps/consolarr/test/metadata/token_leak_test.dart`).
  - **What leaves the device, and when:** images from `image.tmdb.org` /
    `artworks.thetvdb.com` (only for a picture the user's server cannot serve:
    lookup posters and cast photos), and, only with a token and only while a
    series detail screen is open, `GET /3/find/{tvdb id}`,
    `/3/tv/{id}/credits` and `/3/tv/{id}/videos` on `api.themoviedb.org`
    (`/3/authentication` only for "Test token"). Only `api.themoviedb.org`
    sees the token, and also the series id. The image hosts
    (`image.tmdb.org`, `artworks.thetvdb.com`) see the IP address and the
    image path only, never the token. No host sees the server address, API
    keys, searches or library. Turning the switch off keeps a saved token
    (unused); "Remove token" and "Reset secure storage" delete it.
- Connection profiles (SRV-16) group servers; they are a convenience, not a
  second trust boundary beyond the server itself.
  - **Isolation is by server id.** A server belongs to exactly one profile;
    secrets, certificate pins, session state and caches are keyed by the
    server's id, so nothing of one profile can be read through another. A
    switch drops every connection and client of the old profile (cookies,
    tokens and session ids go with the closed client), cancels requests in
    flight and clears decoded and live images before the new profile shows.
  - **A switch needs the app unlocked.** While the app lock is on or still
    resolving, a switch, a delete or a move is refused, never deferred.
  - **What delete removes.** Deleting a profile either moves its servers to
    another profile (same ids, so keys and pins follow) or deletes them
    through the normal server delete: saved keys, passwords, header values,
    certificate pins, caches and per-server state. The built-in profile
    cannot be the last one removed.
  - **Names are local user text.** A profile name is stored on the device
    only. It is never sent anywhere, never put in a log line, breadcrumb,
    event or crash payload, and a name of 3 or more characters is a known
    value of the diagnostics scrubber like a server name (the scrubber skips
    shorter values, for server names too). The bundle carries only the number of
    profiles as a bucket (`1`, `2`, `3-5`, `6+`) and per-kind server counts
    over all profiles as buckets. "Check services" probes only the active
    profile's servers.
- CI: gitleaks, osv-scanner, Semgrep, licence checks, SHA-pinned actions and
  least-privilege workflow permissions.

## OWASP MASVS checklist

Status legend: `TODO` not started, `WIP` in progress, `DONE` implemented and
tested, `N/A` not applicable. Tracked against
[OWASP MASVS](https://mas.owasp.org/MASVS/). Paths are relative to the
repository root (`app` = `apps/consolarr/lib`).

| Control | Area | Status | Where |
| --- | --- | --- | --- |
| MASVS-STORAGE-1 | Secrets stored with OS-protected key storage | DONE | `app/src/storage/flutter_secure_secret_store.dart` (`resetOnError: false`, fail closed), `app/src/storage/pinned_markers.dart` (pin lost = mismatch), `app/src/storage/secure_storage_reset.dart` (user-confirmed reset) |
| MASVS-STORAGE-2 | No sensitive data in backups, logs or caches | DONE | `apps/*/android/app/src/main/res/xml/{backup_rules,data_extraction_rules}.xml`, `tools/ci/check_merged_manifest.py`, `packages/observability/lib/src/{redactor,diagnostics}.dart` (scrubbed log, closed route words), `app/src/platform/secure_screen.dart` |
| MASVS-CRYPTO-1 | Strong, current cryptography only | DONE | No custom cryptography; SHA-256 certificate fingerprints in `packages/security/lib/src/certificate.dart`, TLS by the platform |
| MASVS-CRYPTO-2 | Proper key management | DONE | The app creates no keys; wrapping keys are held by the Android Keystore through the secure-storage plugin |
| MASVS-AUTH-1 | Authentication to user servers handled securely | DONE | `app/features/servers/application/auth_headers.dart` (headers only, never URLs), final-hop session capture in `packages/torrent_clients/lib/src/client_support.dart` |
| MASVS-AUTH-2 | Local authentication (app lock) | DONE | `app/features/settings/application/lock_controller.dart` (monotonic cool-down, persisted failure counter), `.../presentation/app_lock_gate.dart` |
| MASVS-NETWORK-1 | TLS for all traffic, hostname verification always on | DONE | `packages/security/lib/src/http/secure_http_client_factory.dart`; per-server cleartext opt-in (`packages/core/lib/src/cleartext_policy.dart`); redirect policy |
| MASVS-NETWORK-2 | Trust-on-first-use pinning, mismatch blocking | DONE | Pin checked on every connection before any request bytes; explicit re-trust in `app/features/servers/presentation/certificate_flow.dart` |
| MASVS-PLATFORM-1 | Minimal exported components and permissions | DONE | `apps/*/android/app/src/main/AndroidManifest.xml`, `tools/ci/check_merged_manifest.py` (permissions, exports, backup resources), `MainActivity.kt` (`filterTouchesWhenObscured`), `apps/consolarr/test/android_hardening_test.dart` |
| MASVS-PLATFORM-2 | Safe handling of external input | DONE | External links are built from validated ids and fixed hosts (`packages/core/lib/src/external_hosts.dart`, `app/features/radarr/presentation/movie_detail_screen.dart`, `packages/arr_api/lib/src/sonarr/sonarr_series_detail.dart`); https only; deep links off |
| MASVS-CODE-1 | Dependencies scanned, builds reproducible-minded | DONE | osv-scanner, licence check and SHA-pinned actions in `.github/workflows/ci.yml` |
| MASVS-CODE-2 | Input validation, no unsafe parsing | DONE | `ServerProfile.parse`, tolerant row parsers (`packages/core/lib/src/parsed_rows.dart`), response size caps and deadlines in the secure client |
| MASVS-RESILIENCE-1 | Obfuscation / release hardening | WIP | R8 + `--obfuscate` enabled; verified per release |
| MASVS-PRIVACY-1 | Data minimisation, no tracking by default | DONE | Consent gate and typed crash payload (`packages/observability/lib/src/{consent_gating,crash_payload}.dart`), closed-enum event catalog with feature prefixes and bucketed counts, no SDKs (`apps/consolarr/test/no_telemetry_test.dart`) |
| MASVS-PRIVACY-2 | Transparent third-party contact | DONE | Every host opened on a tap is listed in the About statement and the README; a test fails when one is missing (`apps/consolarr/test/about/external_hosts_test.dart`). The public metadata hosts are a separate closed list, unreachable while the setting is off; the About statement (en, ar) and the README name them, and the same test fails when one is missing |
