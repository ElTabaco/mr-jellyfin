# Online sources and plugins

Status: Phase 5 (2026-11-11): plugins evaluated, Playback Reporting installed. TV channels are not
part of this deployment (removed 2026-11-28, [phase-log.md](phase-log.md)); this page covers
plugins and on-demand / local sources only.

## Phase 5 results

### Plugins (official repository, checked 2026-11-11 against Jellyfin 12.4.0)

36 plugins in the manifest; 32 have a version with `targetAbi` 12.0-12.4 (AniSearch, Bookshelf, Folio:
10.x only, not installable). Bundled and active: TMDb, OMDb, MusicBrainz, AudioDB, ListenBrainz,
Studio Images (12.4.0.0).

| Plugin | Version / ABI | Decision |
|---|---|---|
| Playback Reporting | 19.0.0.0 / 12.0.0.0 | **installed** (owner choice): playback statistics, used in Phase 6 |
| Fanart, Open Subtitles, AniList | 15 / 25 / 15, ABI 12.x | offered, not chosen (Open Subtitles needs an opensubtitles.com account) |
| TheTVDB, TVmaze, AniDB, Kitsu | ABI 12.x | not needed: TMDb matches the library |
| TVHeadend, NextPVR | ABI 12.x | not used: TV backends, no TV in this deployment |
| DLNA | 14.0.0.0 / 12.1.0.0 | not usable: SSDP discovery needs multicast on the LAN, the pod is on the cluster network |
| LDAP, Webhook, Session Cleaner, Transcode Killer, Reports, Trakt, Simkl, books/music extras | ABI 12.x | not needed now |

No channel plugin for a remote catalogue exists in the official repository; no custom plugin is
needed.

## Three different things

| Term | Meaning | In Jellyfin |
|---|---|---|
| Catalogue entry | metadata about a title (name, poster, description) | library item, metadata provider plugin |
| Playable stream | a URL the server/client can play (HLS, MPEG-TS, ...) | channel plugin, `.strm` file |
| Local media file | a file on storage Jellyfin can read | library on the NAS (`/media/...`) |

A source can provide one, two or all three. A catalogue without a legal stream is not playable.

## Jellyfin extension points (verified against Jellyfin 12.4 sources / official repository)

- Plugins are .NET assemblies built against the `Jellyfin.Controller` / `Jellyfin.Model` packages
  (12.4.0 published on NuGet) with a `targetAbi`. Jellyfin 12.0 changed the database and some
  APIs; plugins must declare a 12.x ABI. The official plugin template still targets 10.11
  (checked 2026-11-10), so a custom plugin needs its SDK references updated.
- Official repository `https://repo.jellyfin.org/files/plugin/manifest.json`: 36 plugins, most with
  a 12.x ABI.
- Channel plugins (`IChannel`): browsable remote catalogues with playable items.
- `.strm` files: a text file with a stream URL inside a normal library.
- Kodi add-ons (Python) and Kodi repositories **cannot** be installed in Jellyfin. Different
  runtime, different plugin API.

## Other public / free sources

| Source | Kind | Status | Notes |
|---|---|---|---|
| German public broadcasters (ARD/ZDF Mediathek) | on-demand | **candidate, verify** | Public offering; check terms for third-party playback or personal-use downloads to local files. |
| Your own recordings, home videos, purchased DRM-free files | local file | **supported** | Normal libraries on the NAS. |

## Not supported

| Source | Reason |
|---|---|
| Kodi xStream add-on and sites like movie4k.to, kinox, s.to, bs.to and similar | They distribute copyrighted films and series without a licence. This project only integrates content you are authorized to stream; no scrapers, plugins or `.strm` links for these sites. Also technically incompatible (Kodi Python add-ons). |
| Netflix, Disney+, Prime Video, Apple TV+, Sky/blue+ and similar subscription services | DRM (Widevine/PlayReady/FairPlay), no third-party playback API, terms forbid it. Use their own apps on the TV. |
| YouTube | Terms forbid third-party download/stream extraction. |
| Arbitrary websites | Each source is checked individually; no generic scraping. |

## Phase 5 procedure per source

1. You confirm the source and your entitlement (subscription/customer/free public offering).
2. Check terms of use and DRM; record the result here.
3. Technical test: stream format, geo-restriction, authentication, stability (24 h).
4. Configure (official plugin / `.strm`), credentials only in a Kubernetes Secret, never in Git.
5. Availability monitoring (Phase 6) and catalogue refresh schedule.
6. A custom plugin only if no built-in mechanism fits; it lives in a separate repository with its
   own CI and `targetAbi` 12.x, and is installed from a local plugin repository manifest.
