# Patterns (W3 walking skeleton, updated in W3b)

Short, copyable conventions. Feature IDs (for example `SRV-06`) refer to the
product backlog; no requirement text is repeated here. Later work copies these
patterns instead of inventing new ones.

## 1. Where things live

```
packages/core            ServerProfile, AuthMode, AppError/ErrorCategory,
                         kOfflineFallbackCategories, Result, ParsedRows,
                         off-isolate helper (ParseRunner, parseOffIsolate),
                         change detection (`package:core/change_detection.dart`,
                         section 15)
packages/security        TLS trust, pins, secret/pin stores, secure Dio factory
packages/arr_api         ArrClientBase (+ shared models), SonarrClient (hand written, tolerant)
packages/torrent_clients TorrentClient (+ actions), QBittorrentClient (pure Dart)
packages/observability   event catalog (yaml -> typed API), breadcrumbs, redactor
packages/design_system   tokens, theme, reusable widgets (no l10n, no features)
apps/consolarr/lib/
  features/<feature>/
    <feature>_routes.dart   the feature's AppDestination(s)
    data/                   drift tables (<feature>_tables.drift, <feature>_migration.dart),
                            repositories, storage adapters
    application/            Riverpod providers, controllers (no widgets)
    presentation/           screens and feature widgets (no I/O)
    l10n/                   app_en.arb, app_ar.arb
  shared/                   used by several features
    errors/                 connectionErrorMessage (AppError -> copy)
    l10n/                   app_{en,ar}.arb (connection errors, common actions),
                            reserved_keys.txt
  src/                      app wiring: providers.dart (infrastructure seams),
                            router.dart, navigation/, database/, cache/, images/
```

Dependency direction: `presentation -> application -> data -> packages`.
Widgets never call Dio, drift or storage directly. Features never import each
other's `application`/`data`; they share through `shared/` and `src/`.

**Recorded exception (settings).** `features/settings` reads the server list
for the connection check and for scrubbing known values out of the diagnostics
bundle, so it imports `serversProvider`, `serverRepositoryProvider` and
`ServerRepository` from `features/servers`, `uiServersProvider` from
`features/shell` and `ScreenTracker` from `features/servers/presentation`.
They stay where they are until the open Sonarr, Torrents and Radarr branches
have merged (all of them import these by path); moving them to `lib/src/` is a
mechanical follow-up. Do not add further cross-feature imports.

## 2. Errors

* Every fallible call returns `Result<T>`; failures are `AppError` with an
  `ErrorCategory` (stable snake_case `code`). No exceptions cross a package API.
* `appErrorFromDio` (package `security`) is the only Dio-to-`AppError` mapper.
  The secure client puts typed errors (`CertificateDecisionRequired`,
  `TlsPinMismatch`, `CertificateExpired`, cleartext/redirect/size/deadline
  refusals) into `DioException.error`; the mapper passes them through.
* `SecretStore.read` throws `SecretStoreUnavailable` when the Keystore cannot
  be read. The **pin path fails closed** (the request is blocked, never a
  first-use trust prompt); only the credential path maps it to "needs
  credentials".
* **Copy:** `connectionErrorMessage(l10n, error)` in
  `lib/shared/errors/connection_error_message.dart` is the one function that
  turns an `AppError` into a message plus fix hint (`connError<Category>Message`
  / `Hint` in `shared/l10n`). Use it unless a screen needs its own headline
  (the Sonarr library has `sonarrErrorCopy` for that; do not add more copies).
* `AppError.debugDetail` is developer-only, secret-free, never shown.
* **Offline fallback:** only the categories in `kOfflineFallbackCategories`
  (unreachable, timeout, 5xx, not found, parse, too large) may fall back to
  cached or last-good data. `auth_failed`, `unsupported_version` and every TLS
  category are shown as such, never hidden behind old data.
* **Checking on open (Radarr):** data loaded earlier is only marked offline
  by its next load, so a screen that shows it calls
  `SnapshotNotifier.checkReachable()` when it opens and when it becomes
  visible again (`PollVisibility`, after the first frame): one status call, no
  reload. Unreachable marks the shown snapshot offline (banner, writes off);
  reachable while offline, or a failure that may not fall back, reloads.
* **Per-row tolerance:** list parsers use `parseRowsTolerant` / `parseArrList`:
  malformed rows are skipped and only their *count* is logged (clients take an
  `onRowsSkipped` callback); a payload where no row parses is `parse_error`.

## 3. Providers (Riverpod) and state

* Providers are created lazily; nothing reads them before the first frame
  (`uiServersProvider` is the first-frame-safe server list).
* `<feature>/application/<feature>_providers.dart` holds the providers;
  repositories are plain classes behind a provider so tests override them.
* **Canonical state: a sealed class** exposed by an `AsyncNotifier`:
  `NoServer`, `Data(...)` (with an offline marker carrying the `AppError`),
  and, for failures that must block, `Failure(AppError)` *or* the provider's
  own `AsyncError` (torrents use `AsyncError`; Sonarr's `LibraryFailure` is a
  state). Never a bag of booleans.
* **A server switch is a reload.** Riverpod keeps the previous value through
  `AsyncLoading` and `AsyncError`, so a screen checks, in order,
  `isLoading` -> skeleton, `hasError` -> error, then `value`. Reading `.value`
  first shows the previous server's data as current.
* **Stale writes.** A notifier bumps a generation counter in `build()`;
  `refresh()` captures it before each `await` and drops the result when
  `!ref.mounted` or the generation moved. Overlapping refreshes are coalesced
  per generation, and a refresh during a reload is ignored.
* Disable Riverpod's automatic retry (`retry: (_, _) => null`) for providers
  that surface `AppError`s.
* **Live connection.** `activeConnectionProvider(kind)` rebuilds whenever
  `ServerRepository.watchConnectionKey(kind)` changes: the active server id
  plus a revision that `save()` bumps. Set-active, the switcher and credential
  edits therefore need no manual `invalidate`. (It subscribes with a plain
  stream listener: Riverpod pauses dependencies of providers nobody listens
  to yet.)
* Infrastructure seams (`secretStoreProvider`, `pinStoreProvider`,
  `secureHttpClientFactoryProvider`, `databaseProvider`, `clockProvider`,
  `monotonicClockProvider`, `secureScreenProvider`, `loggerProvider`) live in
  `lib/src/providers.dart`; tests and the Play entry point override them.
* **Settings are read once.** `storedRowsProvider` reads the settings table
  after the first frame; `SettingsNotifier` and the consent store share that
  one read. A failed read is retried once; after that the app **fails closed**
  (`LockPhase.loadFailed`: content hidden, window secure, retry button).
* **Consent.** `consentManagerProvider` loads the stored choice right after the
  first frame, so consent applies from startup. Entry points (Play) override
  `rawCrashReporterProvider` / `rawAnalyticsProvider` only, never the gated
  `crashReporterProvider` / `analyticsProvider` (a test guards this). While
  consent is off the raw sinks get no call at all.
* **The window secure flag is reference counted by owner**
  (`SecureScreen.setSecure(secure:, owner:)`): the app lock and "block
  screenshots" are one owner, every revealed secret field tracker another.
  Never clear the flag directly.
* **Settings setters** apply the value, write it and revert that field if the
  write fails (logging only the error type); they return whether it was stored.
* **Time away** (the app lock delay) uses the monotonic clock together with the
  wall clock: the longer of the two counts, so changing the wall clock cannot
  extend it. The **unlock cool-down** is measured on the monotonic clock only,
  and the failed-attempt counter is stored (a restart does not reset it; a
  restart during a cool-down starts it again).

## 4. Secrets

* The profile never holds secrets. Secrets live in `SecretStore` under
  `<serverId>/api_key`, `<serverId>/username`, `<serverId>/password`,
  `<serverId>/header/<name>`; the drift row only references the server id.
* A missing or unreadable secret means "needs credentials": the server is
  marked, the UI asks for re-entry. Never throw.
* **Keystore errors never wipe anything.** `FlutterSecureSecretStore` opens
  the plugin with `AndroidOptions(resetOnError: false)` (the plugin's default
  deletes every key on a cipher error and then reads as empty, which would
  turn a pinned server back into a first-use prompt). A read error is
  `SecretStoreUnavailable`; the pin path stays closed.
* **Recovery is user-confirmed.** "Reset secure storage" (Settings, Security,
  and the banner on the servers list while the store cannot be read) asks a
  destructive confirmation that says keys, passwords and pins are deleted and
  must be entered again; only then `SecureStorageReset.reset()` runs
  (`deleteAll`, markers cleared, every server's connection revision bumped).
  Servers then read "credentials needed". A failed clear is reported and keeps
  the markers. Nothing else may clear the store.
  Some Keystore failures (for example `UnrecoverableKeyException` or
  `ProviderException`) are not cleared by the plugin even with
  `resetOnError: true`. The reset then fails closed ("reset failed") and the
  only recovery is Android "Clear storage" for the app; the failed message
  (`resetStorageFailed`, en and ar) says so. Never add a code path that tries
  to get around this by deleting keys by hand.
* **Every `FlutterSecureStorage(` construction passes `AndroidOptions` with an
  explicit `resetOnError`** (the plugin default is true, also for a bare
  `AndroidOptions()`); `reset_on_error_guard_test.dart` fails otherwise, and
  only the reset path may pass `true`.
* **Pinned marker.** Every pin write also writes a non-secret marker
  (`pinned_marker_rows`, schema version 6) through `MarkedPinStore`. A marker
  with no pin in the secret store reads as a fingerprint nothing can match, so
  the connection is blocked and shown as a **pin mismatch**, never as first
  use. Explicit clear and re-trust remove and re-write both. Code that deletes
  pins directly (server delete, identity edit) removes the marker too.
* **Session capture.** A cookie or session id (qBittorrent `SID`, Deluge
  `_session_id`, Transmission `X-Transmission-Session-Id`) is taken only from a
  response whose final hop is the configured origin
  (`answeredByServerOrigin`, reading `finalUriExtraKey` that the secure adapter
  sets; `realUri` is always the first URI).
* **Secrets never follow an address change.** When scheme, host or port
  changes, the editor and the connection test require the secrets again and
  the repository drops the stored ones that are not re-supplied. Editing the
  identity (kind, address, path prefix) also clears the cached payloads and the
  old pins. `save()` keeps the alternate address.
* **Sonarr and Radarr always need the API key** (their API has no username and
  password login). A username and password for a reverse proxy in front of
  them is an optional extra: it is stored under the same
  `<serverId>/username` / `<serverId>/password` keys and sent as
  `Authorization: Basic` *in addition to* `X-Api-Key`
  (`ServerEntry.proxyLogin` is derived from the stored secrets, so there is no
  profile column). Profiles saved in the old `basic` or `none` mode open in the
  editor with the key required and keep their login as the proxy login.
* Secret fields use `SecretTextField` (masked, reveal toggle); the editor route
  sets the platform secure flag while any secret is revealed.
* Addresses: ports must be 1..65535, no backslash, no non-ASCII host (enter the
  punycode form); each has its own localized validation message.

## 5. TLS and HTTP

* All HTTP clients come from `SecureHttpClientFactory.create(profile)`
  (Dio) - also for images. Never construct `HttpClient`/`Dio` elsewhere.
* Limits (`HttpLimits`): connect/send/receive timeouts are per-chunk;
  `requestDeadline` bounds the whole request (all redirect hops and the body);
  the API body cap is 16 MiB (images raise it per request with
  `maxResponseBytesKey`).
* TOFU: `CertificateDecisionRequired` -> trust sheet -> on accept the feature
  code builds `UserPinConfirmation.userAccepted(...)` (only allowed under
  `apps/*/lib/features/`) and calls `PinStore.write`, then retries.
* API keys go in headers (`X-Api-Key`), never in URLs, including image URLs.
* **Artwork loads through the API route.** The image `url` a Radarr or Sonarr
  API returns is the UI route `{urlBase}/MediaCover/{id}/{file}`. That route
  is served under the UI authorization policy, which accepts the login cookie
  only: with authentication enabled an `X-Api-Key` request gets a redirect to
  the login page (absolute, built from the request scheme, so behind a
  TLS-terminating proxy it is an `http` URL and the redirect policy refuses it
  as a downgrade). `ArrClientBase.artworkUriFor` therefore maps it to
  `{urlBase}/api/v3/mediacover/{id}/{file}` (same query, same `poster-500`
  preference), which takes the header, serves the base size when a resized file
  is missing, and answers 404 instead of redirecting. Sources: Radarr
  `src/Radarr.Api.V3/MediaCovers/MediaCoverController.cs` (lines 30-49),
  `src/Radarr.Http/Frontend/StaticResourceController.cs` (line 14),
  `src/Radarr.Http/Authentication/UiAuthorizationPolicyProvider.cs` (lines
  29-47), `MediaCover/MediaCoverService.cs` in Radarr core (line 98); Sonarr
  has the same controller. The redirect policy is unchanged.
* **`MediaCoverProxy` images load from the server only.** Lookup results that
  are not added yet and cast photos use `{urlBase}/MediaCoverProxy/{hash}/{file}`,
  a UI-only route with no API equivalent. `SecureNetworkImage` never requests
  it: the placeholder shows, and `LoggingInterceptor.artworkProxyUnavailable`
  logs one info line per connection (`artwork_proxy_unavailable kind=radarr`).
  **Only** with the opt-in Enhanced metadata setting on (SET-16, off by
  default; Settings, Enhanced metadata) such an image loads from a public image host
  instead: `artworkImage` returns a `PublicNetworkImage` only when the address
  and every fallback are proxy routes **and** `publicArtworkUriFor` accepts the
  server's `remoteUrl` (`MetadataHosts.imageUri`: https, an image host, default
  port, no credentials, query or fragment, a known path shape). Anything the
  server can serve stays on the server. Only the entry of the **same cover
  type** is used (a poster never falls back to a banner or fanart: the
  placeholder shows instead), and a raster TMDB `original` is fetched as `w500`
  (posters, covers), `w780` (fanart, banners) or `w185` (headshots) with the
  file path unchanged (`MetadataHosts.sizedImageUri`; the
  `/t/p/{size}/{file}` form is in TMDB's "Images Basics" documentation). SVG
  is never accepted. The setting is a provider
  (`enhancedMetadataEnabledProvider`); while it is off
  `publicArtworkSourceProvider` is `null`, no public client is ever created and
  a test (`enhanced_metadata_off_test.dart`) records zero connections.
* **Public hosts.** `PublicHost` (core) is the closed enum of the three hosts
  the app may contact by itself, separate from the tap-only `ExternalHosts`.
  `SecureHttpClientFactory.createPublic(host)` returns a client bound to one of
  them: platform trust only (no pin, no trust prompt, a bad certificate is
  `tls_untrusted`), https to that host on the default port only, GET and HEAD
  only, no redirect off the origin (`off_host`), the server client's timeouts
  and size cap, and a header allowlist (`Accept*`, `User-Agent`; the only
  credential is the user's own `Authorization: Bearer`, and only on
  `api.themoviedb.org`). No server key, cookie, Basic login or custom header
  can reach it, and a secret-looking query parameter is refused on **every**
  hop, redirects included. Trust is the platform's only: the extra roots of
  `additionalTrustedRootsPem` (for self-hosted servers) never apply to it. The
  response must have an allowed image content type (JPEG, PNG, WebP, GIF)
  **and** the magic bytes of that very type (`image/png` carrying JPEG bytes
  is refused), and the 8 MiB
  artwork cap and the decode-at-display-size wrapper apply as for server
  images. `remoteUrl` is kept on `ArrImage` (untrusted text) but is never
  written to the cache.
* **TMDB API (series cast and trailers).** `TmdbClient`
  (`lib/src/metadata/tmdb_client.dart`) is the only code that sends the user's
  token: a client from `createPublic(PublicHost.tmdbApi)`, a relative path
  (the host is never written in code), the token read from the secret store
  (`app/tmdb_token`) for each call and put only in `Authorization: Bearer`.
  Every failure is a closed `TmdbFailure` (`rejected`: no token or 401;
  `unavailable`: anything else), so no status text, body or header can reach a
  log or a crash report. `tmdbSeriesExtrasProvider` is lazy (only while a
  series detail screen watches it), does nothing while the setting is off, and
  with no token or after a 401 makes no authenticated request; the screen then
  shows the server's data and one small hint. Movie cast comes from the user's
  Radarr (`api/v3/credit`); only its photos use the image host. Documented
  endpoints only (developer.themoviedb.org): Validate Key, Find by ID, TV
  Series Credits and TV Series Videos.
* Public requests in logs: `public tmdb_images GET t·p·w500·{seg} failed
  category=... status=...` (the host by its closed code, a file name is
  `{seg}`; successes are not logged).
* TMDB routes in logs: `public tmdb_api GET {id}·tv·{id}·credits` (the API
  version and every id shape as `{id}`; `authentication`, `find`, `tv`,
  `credits`, `videos` and Radarr's `credit` are route words; no title or
  token can appear).
* Artwork routes in logs: `GET api·v3·mediacover·{id}·poster_jpg` (the
  `mediacover` word is in the `routeShape` vocabulary; no scrubber carve-out).

## 6. Per-kind registries (no switches on `ServiceKind`)

One line per new service, in one place each:

| What | Where | Key |
| --- | --- | --- |
| Credential headers | `servers/application/auth_headers.dart` `authHeaderBuilders` | `ServiceKind` |
| Connection probe (test + health) | `servers/application/connection_tester.dart` `connectionProbes` | `ServiceKind` |
| Torrent client factory | `torrents/application/torrent_client_registry.dart` `torrentClientFactories` | `ServiceKind` |
| Editor picker | `servers/presentation/service_kind_info.dart` `supportedServiceKinds` | list |
| Change-detection source (queue or torrent snapshot) | `shared/polling/snapshot_sources.dart` `snapshotSources` | `ServiceKind` |

A kind without a probe is **not** reported as `unsupported_version`; the tester
returns an explicit "no probe registered" failure (the picker only offers
registered kinds). `TorrentClient` declares the actions (pause, resume, delete,
add magnet/URL/file, global limits, detail); mix in `UnsupportedTorrentActions`
to answer the ones a client lacks with the typed `UnsupportedAction`. `ArrApi`
declares the shared lists (`qualityProfiles`, `rootFolders`, `tags`); fakes mix
in `EmptyArrLists`.

## 7. Navigation (NAV-01, NAV-03, NAV-04)

**The model.** One outer shell (`AppShell`, NAV-01) holds a branch per
primary destination. A top bar with a menu button opens the navigation drawer
(NAV-03). The drawer lists the main destinations (Dashboard and the services
that have a configured server), "Add server" only while no server is
configured and the list is known, and Settings in the footer; Servers has no
entry of its own and keeps Settings highlighted. A service with several pages has a second, nested shell (`ServiceShell`) that
puts a floating bottom bar of **sections** under its content. Dashboard and
Settings have no bar and use the full height.

* **`AppDestination`** describes one outer branch (`id`, `route`, icons, a
  `label` accessor, `kinds`, `screen`, the switcher kinds, `children`,
  `drawerPlacement`, `drawerParentId`). Features contribute it from
  `features/<f>/<f>_routes.dart`; `lib/src/navigation/destinations.dart`
  lists them in drawer and branch order. The router, the drawer and the back
  policy are all built from that list: no enum, no positional coupling.
* **`AppSection`** is a page of a service's bottom bar and a branch of its
  nested shell (`id`, absolute `path`, icons, `label`, `screen`, `builder`,
  `children`). The first section is the service root: its path is the
  destination's `route`. `sectionIndexForPath` and `sectionIndexForId`
  resolve a location or a link id and fall back to the first section, so an
  unknown id never leaves a service without a page.
* **`AppBarAction`** is a button of the bar that is not a section: the filled
  `primaryAction` next to the sections (Add), or the `barActions` of a
  destination without sections (Torrents: Limits, Add). It is announced as a
  button and never selected. The bar has no disabled state: `enabled(ref)`
  decides whether the action is offered, and an action that cannot be used is
  left out (the bar disappears when none is left). Select the one bool it
  needs, so other provider changes do not rebuild the service frame.
* **Child routes.** `AppDestination.children` and `AppSection.children` use
  paths **relative to** the destination or section (`series/:id`). A child
  renders inside the shell with the bar visible; a full-screen flow sets
  `parentNavigatorKey: rootNavigatorKey` and covers the bar. Children of a
  service belong to its first section. Sheets, dialogs and the drawer open on
  the root navigator, above the bar.
* **Content clears the bar.** `ServiceShell` gives its content the bar's
  measured height through `MediaQuery.padding.bottom`; scrollables pad
  themselves with it and never know about the bar. The bar is at most 560 dp
  wide and centred; the drawer is the smaller of 320 dp and the width minus
  56 dp. There is no wide-screen layout mode yet, only no breakage.
* **A single action per place.** An action lives in the bottom bar or in the
  top bar, never both. Torrents keeps Add in the bar; its top bar keeps the
  overflow menu (search, sort, pause all, resume all, refresh interval).

**Profile epoch keying.** The root page of each branch and of each section is
wrapped in a `KeyedSubtree` keyed by `profileEpochProvider` (`_epochKeyed` in
`router.dart`), so a profile switch drops that page's widget state (search
text, scroll position). Pages pushed on top are not keyed: they are dropped
by the reset instead. `SectionShells` remembers which sections of a service
still belong to the earlier profile; the next visit to a marked section goes
to its root (`goBranch(initialLocation: true)`, in `AppShell._goTo` and
`SectionShells.goTo`) instead of restoring its old stack. A section that shows
its root path clears its own mark however it was entered (drawer, tap, link),
so a page pushed afterwards survives leaving the section and coming back.

**Back policy (NAV-04).** System back takes the first step that applies:

1. an open drawer, sheet or dialog closes (they are routes above the shell, so
   they never reach `AppShell`);
2. a pushed page pops;
3. a section that is not the first goes to the service's first section and
   keeps that section's own stack;
4. a service root that is not Dashboard goes to Dashboard;
5. Dashboard's root exits, with the system back-to-home preview.

`AppShell` computes `PopScope.canPop` before the gesture starts and it is true
only in step 5, so the preview plays only where the app really leaves. It is
recomputed on every router change (push, pop, section change). A screen with
state to protect (the server editor, onboarding) has its own `PopScope` and
takes its own step first. `test/shell/back_table_test.dart` is the table of
every path, drawer, sheet and dialog included; add a row when you add a
route.

**Page transitions.** `ConsolarrTheme` sets the Android transition
explicitly (`ConsolarrPageTransitionsBuilder`): the platform's predictive-back
transition normally, a plain cross-fade when the system setting or the app's
reduce-motion setting is on. Do not set a transition on a route; use the
theme's.

**Polling pauses while the app is locked, hidden or in the background.** The
content stays mounted (hidden) behind the lock, and so does every section of a
nested shell, so every timer or poll that talks to a server must be
**cancelled** (not left to tick and skip) while `appLockedProvider` is true,
the app is not resumed, the branch or section is not the one showing
(`TickerMode`) or another route is on top, and started again when that
changes. `lib/shared/polling/poll_visibility.dart` (`PollVisibility`) folds
all four into one `isVisible` flag; section 15 shows how to use it. Radarr's
`VisiblePoller` wraps it for the queue.

**"Today" rolls over at midnight.** A screen that labels days as today or
tomorrow watches `currentDayProvider` (`lib/shared/time/current_day.dart`)
and reports its visibility with `setVisible(visible, owner: this)`; the
midnight timer runs only while some owner is visible (Dashboard, Radarr
calendar). Do not write another day timer.

**Offering a destination.** A destination with `kinds` is offered once a
server of any of those kinds exists; the open branch is always shown, so the
drawer never highlights another entry for the screen you are on.
`routeForKind(kind)` replaces switches that map a kind to a route.
`drawerPlacement` is `main`, `footer` (after the main group, for Settings) or
`hidden`; a hidden destination (Servers) names the entry that stays
highlighted in `drawerParentId`.

**How to add a section.** In the service's routes file add an `AppSection`
to the destination's `sections` (a path under the destination's route, icons,
a label accessor to an ARB key whose `@description` says it is a bottom bar
section, a `screen` name, a `builder`). Wrap nothing in the epoch key or the
frame: the router does it. Poll with `PollVisibility`. Add a row to the back
table and a case to the section tests; the bar, the screen reporting and the
back policy follow from the list.

**How to add a bar action.** Add an `AppBarAction` to `primaryAction` or
`barActions` with an `enabled` that selects one bool (loaded and reachable,
not the data itself), a label from an ARB key, and an `onPressed` that opens
a sheet or pushes a route. Take the action out of the screen's top bar, so it
is offered once.

**How to add a destination.** One `AppDestination` in the feature's routes
file and one line in `destinations.dart`; add its drawer label and ARB keys,
and rows to the back table.

## 8. Observability

* Events are declared in `packages/observability/events/<area>.yaml`
  (`servers`, `sonarr`, `radarr`, `torrents`, `settings`, `dashboard`,
  `polling`); parameters are closed enums, ints or bools, so URLs, hosts, keys,
  usernames and titles cannot be reported by construction. Every planned
  `screen_name` and every `service_kind_param` value is declared up front.
* Names: `snake_case`, the area prefix, then noun and past-tense verb or state
  (`servers_added`, `sonarr_search_started`). The prefix is the file's
  (`servers_`, `sonarr_`, `radarr_`, `torrents_`, `settings_`, `dashboard_`,
  and `poll_` for `polling.yaml`); the generator fails an event without it.
* Counts are **buckets** (`CountBucketParam`: 0, 1, 2, 3-5, 6+; `countBucket`)
  and major versions a closed `MajorVersionParam`; never an exact number.
  `dashboard_refreshed` is sent once per session (`DashboardRefreshReportGate`).
* Every event needs a line in `privacyPayloadItems` (a test compares it with
  the catalog). Shipped code never calls `Analytics.logEvent` (a test
  enforces it); events go through `EventTracker.track(AppEvent)`.
* **Crash gate.** The consent gate never forwards an error object: the sink
  gets a `CrashPayload` (runtime type, closed `ErrorCategoryParam`, frames as
  `package:name/file.dart:line`). Breadcrumbs are recorded only while crash
  consent is on and cleared when it is withdrawn.
* The build flavor is stated by each entry point (`appFlavorProvider`), never
  inferred from which sinks exist.
* Navigation and API error categories are recorded as breadcrumbs. Logs go
  through `loggerProvider` (redacted); log counts and categories only.
* **Request log.** Every server connection (`activeConnectionProvider`) and
  every connection test carries a `LoggingInterceptor`
  (`lib/shared/logging/`): `GET api·v3·movie·{id} -> 200, 12ms` at debug,
  `... failed category=auth_failed status=401, 12ms` at warning. It reads the
  method, the path (reduced by `routeShape`), the status and the clock, never
  the host, port, query, headers, bodies or credentials. A route has **no `/`,
  `.` or `:`** (the diagnostics scrubber reads those as a file path, a host
  and an IPv6 address and would print `[REDACTED]`): segments are joined with
  `·`, may only be words of the closed `routeVocabulary` (the clients' own
  endpoints), digits become `{id}` and anything else `{seg}`. A test runs
  every line through `DiagnosticsScrubber` and asserts it is unchanged; the
  scrubber itself is never loosened. App-level lines
  (`server_switch`, `needs_credentials`, `offline_fallback`,
  `connection_test`) are built in `shared/logging/log_events.dart` from closed
  values only. Artwork failures are visible the same way (the image loader
  uses the connection's Dio); a 200 that is not an image is logged by
  `LoggingInterceptor.artworkRejected`.

## 9. UI

* Strings: per-feature ARB files with `@description`; ICU plurals; numbers
  through ARB number-format placeholders (`decimalPattern` /
  `decimalPatternDigits`) so digits localize.
* **Bidi isolation (ar).** A `String` placeholder in `app_ar.arb` (a title,
  server name, host, version, file name, unit) is written
  `\u2068{name}\u2069` (FSI ... PDI), so translators keep control of where the
  isolate sits and the surrounding punctuation and digits do not reorder. A
  placeholder inside an already-open LRI/FSI pair needs no second wrap.
  `bidi_isolation_test` checks every String placeholder from the English
  metadata. For text composed in Dart use `isolate()` from `package:l10n`.
  Isolates are display-only: never put them in analytics or log payloads.
  **Raw values shown from data** (a save path, root folder, trailer URL, host,
  version) go through `displayRaw(context, value)` (`lib/shared/l10n/raw_text.dart`),
  which wraps the value with `isolate()` in a right-to-left layout and returns
  it unchanged otherwise. One approach for app code: not a per-widget
  `textDirection`, which also flips the alignment. The only exceptions are
  fixed-format blocks in `design_system` (which cannot import `l10n`) and the
  English diagnostics bundle, which are wrapped in an explicit
  `Directionality(textDirection: TextDirection.ltr)`. Clipboard copies, copied
  semantics values, data, logs and analytics stay raw. Tests assert the
  isolated text in `ar` and the raw clipboard value.
  **One more exception, for editable fields:** a field whose content is a URL
  or a path (server address, path prefix, torrent link) sets
  `textDirection: TextDirection.ltr` on that `TextField` only. Typing into such
  a field in an `ar` layout would otherwise reorder the slashes, dots and the
  scheme as you type. The label, hint, helper and error text keep following
  the locale, the stored value is exactly what was typed (nothing is wrapped
  or rewritten), and fields that hold prose (a name) are left alone. Every such
  field has an `ar` widget test.
* **One numeral system per locale.** `ar` keeps the locale default of the
  pinned intl data (Western digits; `ar_EG` would be Arabic-Indic), so counts,
  sizes, speeds, dates and ids all match. Every `int`/`num`/`double`/`DateTime`
  placeholder declares a `format` (`placeholder_format_test`); values where grouping would
  change the meaning (resolution, ports, ids) are String placeholders filled
  with `plainInt`; years go through `plainInt`; design-system code formats
  through `MaterialLocalizations.formatDecimal`. Never `'$n'` for display.
  `numerals_test` fails if a message mixes systems.
* **Joining parts.** Never hardcode `', '`, `'. '`, `' · '`, `'• '` or a
  `title (year)` pattern. Use `joinList`, `joinSentences`, `joinParts` and the
  `sharedBulletLine` / `sharedTitleWithYear` messages (the Arabic comma and
  the order of the parts then localize). Design-system widgets read
  `ConsolarrSeparators.of(context)`, which the app fills from the same ARB
  messages. `no_hardcoded_separators_test` guards presentation code.
* **Busy indicators.** Use `BusyIndicator` from `design_system`, never a raw
  indeterminate `CircularProgressIndicator`/`LinearProgressIndicator` (a test
  bans them): it is a static hourglass under the platform's remove-animations
  flag or the in-app reduce-motion setting, takes the caller's localized
  label (or `null` when text beside it already says it) and announces itself
  once when it first appears.
* **Contrast is never exempted in tests.** `expectAccessible` and the matrix
  tests take no label skips. If the guideline fails, fix the colour token or
  the layout (for example, glass sheets use `ConsolarrBlur.sheetTintOpacity`,
  floated field labels use the strongest text colour, and the unit switch of
  the limits sheet stacks under the field on narrow widths).
* **Sort and filter sheets** open with `showGlassSheet(scrollBuilder: (context,
  controller) => SortSheet(scrollController: controller, discardPrompt: ...))`
  (same for `FilterSheet`). The options scroll; **Apply's footer is pinned
  below them while the sheet leaves room for two touch targets of options
  above it, otherwise it follows the last row inside the same scroll view**
  (short sheets: landscape phones, large text, the half-height detent), so
  "Save as default" and the last options are never hidden under it. The
  footer keeps its state and focus when it moves between the two (one
  scroll view, a `GlobalKey` on the footer), and it is padded by
  `glassSheetBottomInset` (the tallest of `viewPadding`, `padding` and
  `systemGestureInsets` at the bottom), so it never sits under the system
  bar or the gesture handle. **Unapplied choices are never dropped silently: we chose
  "Discard changes?" over applying live** (a live apply would make "Save as
  default" and Apply meaningless and re-sort a 10,000 row library on every
  tap). While the draft differs from what was applied, the close button,
  Escape, system Back, a tap on the scrim and a drag down all ask first
  (`DiscardPrompt`, strings in `shared/l10n`, `discardPromptFor(l10n)`); a
  draft that is back at its start closes at once. Content reports its draft to
  the sheet through `GlassSheetScope` / `GlassSheetGuard`.
* **Bottom bar labels.** The floating nav bar shows its labels at the
  `navLabel` token (10, bold, always the strongest text colour) and only when
  every one fits whole in its slot; otherwise the whole bar is icons only
  (full names in the semantics, tooltip on long press). At 360x800, scale 1.0,
  `en`, all six labels, "Dashboard" included, show in full (a widget test
  pins it); icons only is for where they truly cannot fit (`ar` or `en_XA` at
  2.0 on 320). Keep nav labels short. Only the open tab is `selected` (never
  a "Selected" hint on every item).
* Shared strings (connection errors, common actions) live in
  `lib/shared/l10n`. `reserved_keys.txt` lists keys declared ahead of use: the
  key test tolerates them unused and fails once one is used (remove its line).
* Components receive already-localized strings as parameters.
* Floating glass bars only over scrolling lists; content is padded by the
  measured bar height; solid fallback via `ConsolarrEffects`.
* State is always icon + text, never colour alone. Progress rows expose state
  and percentage in their semantics label; decorative graphs are excluded from
  semantics and repaint on their own `RepaintBoundary`.
* Images: `SecureNetworkImage` through the server's secure Dio, wrapped in
  `ResizeImage` at the `cacheWidth` that `PosterCard` supplies; the image cache
  is capped at 50 MB after the first frame. Never `Image.network`.

## 10. Generated code (never committed)

`dart run melos run codegen` generates, in this order: the event catalog
(`packages/observability/lib/src/events/catalog.dart`), the merged
localizations (`packages/l10n/lib/arb/*`, `lib/src/generated/*`, including the
`en_XA` pseudo-locale) and the drift code (`app_database.g.dart`). All are
git-ignored and the repo guard rejects tracked copies. CI runs it in the
`setup-flutter` action before analyze, test and build.

**Regenerate after merging** a branch that changed an ARB file, an event YAML
or a drift table, and after every fresh `pub get`:
`dart run melos run codegen`. The l10n and event tests fail with that hint
when the generated files are stale.

Per-feature files so parallel work does not collide:

* ARB: `features/<f>/l10n/app_{en,ar}.arb` (keys unique across features);
* events: `packages/observability/events/<area>.yaml`;
* drift: `features/<f>/data/<f>_tables.drift` and
  `<f>_migration.dart`, one pre-allocated schema version per feature
  (`lib/src/database/migrations.dart`: 2 sonarr, 3 radarr, 4 torrents,
  5 settings, 6 storage: pinned markers). A feature creates its tables only in
  its own step; a later change appends a new slot.

## 11. Tests

* Test first. Packages: unit tests with local `HttpServer` (certificates are
  generated at test time into `test/.generated/`, which is git-ignored).
* Widgets: every state through `pumpMatrix` (sizes x text scale x locales),
  plus `expectAccessible`; stress variant: 320x568, scale 2.0, `ar` and
  `en_XA`. Every design-system widget needs a sample in `componentSamples()`
  (a test enforces it). Goldens only where listed in the PR.
* **`test_harness` is the accessibility gate, so it is not configurable.** No
  `analysis_options` file may exist under `packages/test_harness` (CI
  `check_suppressions.sh`), and no rule is switched off or suppressed there
  beyond the allowlisted fixture strings. `expectTextContrast` reads the
  rendered pixels and judges a `Text.rich` **span by span**, each by its own
  colour, size and weight over the boxes it paints: the root style or a
  readable neighbouring span never vouches for another. Any change to the
  guideline needs a failing-first self-test in `accessibility_test.dart`, and
  the existing self-tests and the full app matrix must still pass unchanged.
* **Provider-transition tests** (switching servers, credential edits) use the
  real providers and a real screen, not hand-built fake states.
* Network scenarios use the harness `FaultInjectingAdapter`.
* The first-frame test observes provider creation (database, repository,
  pins, clients) as well as I/O.

## 12. Concrete recipes (copy these)

**A new service feature** (`features/<name>/`):
1. `data/<name>_repository.dart`: takes the client (built from
   `activeConnectionProvider(kind)`), returns `Result`, writes the last good
   payload to `PayloadCache` (`<name>.<resource>` key) and falls back to it
   only for `kOfflineFallbackCategories`.
2. `application/<name>_providers.dart`: one `AsyncNotifier` exposing a sealed
   state (section 3), generation guard, `retry: (_, _) => null`.
3. `presentation/<name>_screen.dart`: `FloatingTopBarScaffold` + a
   `bodyBuilder` that uses the padding it is given; check `isLoading`,
   `hasError`, then `value`.
4. `<name>_routes.dart`: the `AppDestination`; add it to `appDestinations`.
5. Strings in `l10n/app_{en,ar}.arb`, events in the area YAML, registry
   entries (section 6), then `dart run melos run codegen`.
6. Tests: repository (fake adapter), notifier, provider-transition tests, every
   state under `pumpMatrix` with `harnessApp` + `ProviderScope(overrides:)`,
   a11y at scale 2.0 in `ar` and `en_XA`, 0/10,000-item extremes, 1-2 goldens.

**Provider conventions:** `<thing>Provider`; infrastructure seams in
`lib/src/providers.dart`; anything that touches the database or network is
reached only after `firstFrameDoneProvider` is true.

**TLS/TOFU flow:** see `packages/security` doc comments. A pinned server uses
an empty trust set so only the exact pinned certificate completes the
handshake (before any request bytes); an unpinned untrusted server fails with
`CertificateDecisionRequired`; the feature UI shows `CertificateTrustSheet`,
builds `UserPinConfirmation.userAccepted` in its accept handler and retries on
the same Dio.

## 13. Nightly integration

`tools/integration/` starts digest-pinned Sonarr, qBittorrent and toxiproxy
containers, seeds them (one series needs outbound internet for Sonarr's
metadata lookup; the torrent is generated locally) and
`apps/consolarr/integration_test/servers_to_lists_test.dart` adds both servers
and opens both lists on the emulator, then runs a latency + connection-drop
scenario.

## 14. Size budget

The release arm64 APK has a 20 MiB gate (`tools/ci/check_apk_size.sh`, with a
warning from 90%). Native libraries are stored compressed
(`packaging.jniLibs.useLegacyPackaging`), plugin libraries of other ABIs are
dropped when `--target-platform` is given, and Inter is subset to Latin
(`design_system/assets/fonts/README.md`; Arabic uses the system fonts).
Android resources are limited to `en` and `ar` (`androidResources.localeFilters`
in both flavors), which drops the ~70 translations AndroidX libraries bring.
Sharing text uses a first-party method channel (`consolarr/share`,
`ACTION_SEND`) instead of a plugin. `local_auth` (androidx.biometric, the app
lock) is the one deliberate size cost; see the PR for its budget exception.

## 15. Polling and change detection (notifications-ready, nothing ships)

Code: `apps/consolarr/lib/shared/polling/`. **Nothing here runs in the MVP:** no
provider of this layer exists, nothing is read before the first frame or by a
screen, and there is no WorkManager, notification plugin, permission, service
or receiver (a test guards the pubspecs and both manifests). It is the seam
that SET-09 (notifications, later) plugs into.

* **`PollScheduler`** (`poll_scheduler.dart`): one delay-based loop with
  exponential back-off (cap 60 s) that cancels its timer while hidden and
  polls at once when it becomes visible again. The torrent list and sheet use
  it; Radarr's `VisiblePoller` is a thin widget over it.
* **`PollVisibility`** (`poll_visibility.dart`): a state mixin that folds
  lifecycle, `TickerMode`, `ModalRoute.isCurrentOf` and `appLockedProvider`
  into `isVisible` and calls `onVisibilityChanged` only on a real change.
  Mix it into a `ConsumerState` that also mixes in `WidgetsBindingObserver`.
  *Migrate when next touched:* the Sonarr queue notifier, the torrent screens
  and the Sonarr search-progress loop still have their own copy of the rule
  (same behaviour, tested); move them onto `PollScheduler` + `PollVisibility`
  the next time they change, not in a refactor of their own.
* **Change detection** (pure Dart; `packages/core/lib/src/change_detection/`,
  library `package:core/change_detection.dart`, re-exported from
  `lib/shared/polling/change_detection/change_detection.dart` so the polling
  layer keeps its imports). It lives in `packages/core`, which has no Flutter
  dependency, so `dart test` in that package runs its tests with no Flutter
  binding (a test keeps the pubspec Flutter-free and checks every resolved
  import of the directory against an allowlist). It is a separate library from
  `package:core/core.dart`, so the rest of the app does not get these names by
  importing the domain models. Contents: `TrackedItem`
  (`arrQueue`|`torrent`, `active|completed|failed|other`), `ServiceSnapshot`
  per server, `diffSnapshots(prev, next)`, a bounded `ChangeLedger` behind the
  `ChangeStore` interface, and `PollCycle.run(targets)`.
  * First snapshot of a server = baseline, no events.
  * A failed or partial fetch (or a throwing source) keeps the previous
    snapshot and emits nothing: an error is never "everything vanished".
  * An item that disappears without a terminal state emits nothing; only an
    observed transition (present and not terminal -> completed or failed)
    counts; each `(server, item)` fires at most once.
  * Servers are fetched independently with bounded concurrency (4); one
    failure never touches another. A server that does not answer within
    `targetTimeout` (30 s) fails on its own (`PollFailure.timeout`) and keeps
    its previous snapshot; a throwing source is `PollFailure.unexpected`.
    `run` calls are serialised (the last-good snapshots are shared).
  * `ChangeEvent.title` exists for a future notification text only: it is
    in memory, excluded from `toString`/`toJson`, never persisted or logged.
    The ledger is in-memory only (persistence is deferred, so an item may fire
    once more after a restart). **Known limit:** it holds 512 entries and drops
    the oldest first, so an item whose entry was evicted (more than 512 other
    items fired since) can fire a second time if it transitions again. The
    notification layer must treat an event as "at least once", not "exactly
    once", until a persisted store replaces the in-memory one.
* **Sources** (`snapshot_sources.dart`): `arrQueueSource` and `torrentSource`
  adapt the existing `queue()` / `listTorrents()`; `snapshotSources` is the
  per-kind registry. No new endpoint.
* **Telemetry** (`poll_telemetry.dart`, `events/polling.yaml`): `poll_cycle_finished{servers,
  failed, changes}` and `poll_change_detected{change}`; counts and closed enums
  only.
* **Wiring to real servers (not shipped):** for each configured server read
  `activeConnectionProvider(kind)` (or the repository's client for that
  server), build `PollTarget(serverId, kind, source: snapshotSources[kind]!(clients))`,
  and call `trackedPollCycle(tracker).run(targets)` from a visibility-aware
  scheduler. Request the notification permission only at the point of use.

## 16. Diagnostics bundle (SET-04, SET-05)

* The bundle holds only closed values and scrubbed text: sections App (version,
  build, flavor, profile count as a bucket, consent switches), Platform, Locale, **Services** (per kind:
  server count over all profiles as a bucket, health bucket, major version if known, cleartext
  opt-in),
  Error categories, Log. A server name, host, port or id cannot be carried.
* The Services major version is the one from the server's last successful
  check (`lastMajorsProvider`, in memory, filled by the health provider and the
  connection tests), shown as `1` to `6` or `7+`; `unknown` only until a check
  has succeeded.
* Building it never starts a network call. "Check services" in the preview is
  the only thing that probes (user-initiated, with a running state); health
  already resolved in `serverHealthProvider` counts without a new probe.
* The Services health line counts the servers of **every** profile, while
  "Check services" probes only the **active** profile's servers. A kind with
  servers in two profiles therefore reads `health=partial` until the other
  profile's servers have been checked too; that is expected, not a fault.
* Every sink scrubs: `DiagnosticsLog` and `AppLogger` apply `DiagnosticsScrubber`
  at write time; the bundle scrubs again with the known values (server names,
  hosts, usernames, passwords, API keys, custom header **values**, path
  prefixes). One shared corpus (`packages/observability/test/canary_corpus.dart`)
  is asserted on every sink.
* The text is capped at 150 KB inside the bundle (newest log entries kept), so
  the preview is exactly what is shared; `capShareText` and the native guard in
  `MainActivity` (`too_large`) enforce the same constant.

## 17. Connection profiles (SRV-16)

* A profile only groups servers. A server has one `connectionProfileId`; the
  active profile is stored once (`profiles.active`). Server lists, health,
  dashboard sources and "Check services" read the active profile's servers
  (`serversProvider`); only the diagnostics scrub list and the per-kind server
  counts use `watchEverything`, because a name or host of an inactive profile
  can still be in the log.
* Change the active profile only through `ProfileSwitcher.switchTo` (pass a
  `ProfileSwitchSourceParam`: drawer, settings, delete or startup) and delete
  only through `ProfileSwitcher.deleteProfile`. Both refuse while locked, drop
  every connection and bump `profileEpochProvider`.
* A profile name is user text: show it through `isolate`/`profileTitle`, never
  in a log line, event, breadcrumb or route. The diagnostics bundle adds each
  non-empty name to the known values; the scrubber itself gets no exceptions.
* Events (closed enums, no name, id or count): `servers_profile_created`,
  `servers_profile_switched{source}`, `servers_profile_renamed`,
  `servers_profile_deleted{servers}`, `servers_moved_to_profile{service_kind}`
  and `settings_startup_profile_changed{mode}`. Fire each from the one call
  site that performs the action, only after it succeeded. A profile count is
  logged and reported as a bucket (`countBucketLabel`), never exact.
