# arr_api

Hand-written, tolerant clients for Sonarr (and shared Radarr types).

Endpoints used (Sonarr v3 API, tolerant of v4; from Sonarr's public API docs):

- `GET api/v3/system/status`, `qualityprofile`, `rootfolder`, `tag`, `POST tag`
- `GET api/v3/series`, `GET/PUT series/{id}` (`moveFiles=false`), `POST series`,
  `GET series/lookup?term=`, `GET languageprofile` (v3 only; absent in v4)
- `GET api/v3/episode?seriesId=&includeEpisodeFile=true`, `PUT episode/monitor`
- `GET api/v3/calendar`, `GET wanted/missing`, `GET wanted/cutoff`
- `GET api/v3/queue`, `DELETE queue/{id}` (`removeFromClient`, `blocklist` and
  `blacklist`, `skipRedownload`)
- `POST api/v3/command`, `GET command/{id}`
- `GET api/v3/release`, `POST release`

Radarr (v3 API, the same tolerance):

- `GET api/v3/system/status` (`api/system/status` only to recognise v0.2),
  and the shared `qualityprofile`, `rootfolder` and `tag`
- `GET api/v3/movie`, `GET/PUT movie/{id}`, `POST movie`,
  `GET movie/lookup?term=`, `DELETE movie/{id}` (`deleteFiles`,
  `addImportExclusion`; both only as the user chose, never on by default)
- `GET api/v3/calendar`, `GET credit?movieId=`
- `GET api/v3/queue`, `DELETE queue/{id}` (the same parameters as Sonarr)
- `POST api/v3/command`, `GET command/{id}`
- `GET api/v3/release`, `POST release`

The API key travels only in the `X-Api-Key` header, never in a URL.
Every write (PUT, POST, DELETE) refuses redirects (`refuseRedirectsKey`):
followed, a 301, 302 or 303 would turn it into a GET whose 200 reads as
success although nothing changed.
