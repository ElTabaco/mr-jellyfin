# Phase log

| Phase | Status | Date | Approval / result |
|---|---|---|---|
| 0 Discovery | done | 2026-11-10 | Report approved 2026-11-10 |
| 1 Repository | done | 2026-11-10 | PR #1 merged |
| 2 Storage | done | 2026-11-10 | Changes A1-A4, B-E approved 2026-11-10 ("approve all"); results below |
| 3 Deployment | done | 2026-11-10/11 | approved 2026-11-10; owner playback test OK 2026-11-11 |
| 4 AMD GPU | done | 2026-11-11 | approved 2026-11-11; PR #3, #4 merged |
| 5 Online sources / plugins | done | 2026-11-11 | approved 2026-11-11; PRs #5-#8 |
| 6 Monitoring / four-viewer test | done | 2026-11-11 | owner: autonomous work + self-merge for this session; PRs #9-#11, observer #32 |
| 7 Production acceptance | done | 2026-11-11 | autonomous (owner, this session); PR #12 |

## Owner decisions (2026-11-10)

1. Media storage: Synology NAS with a 500 GB USB device; NAS onboarding and tuning by Hermes
   (address and credentials provided on request, credentials via the secret store only).
2. mr0 backup exclude for media: approved (not needed while media stays on the NAS).
3. LoadBalancer IP `192.168.x.x`: approved.
4. Access: LAN only (no HTTPS/Ingress).
5. GPU device plugin (generic-device-plugin, mr2 only): approved.
6. Backups: like the other apps (mr0 NFS).
7. Alerts: CallMeBot.
8. Online sources: list Swiss TV and other sources -> [plugins-and-sources.md](plugins-and-sources.md);
   unlicensed sites (xStream / movie4k.to and similar) are not supported.
9. Client devices / test content: confirmed, details in Phase 6.
10. Jellyfin workload on mr2 (k3s node): approved.
11. Phase 2 (2026-11-10): NAS `nasName` <nas-ip>, user nasUser, library `/usbmedia/media`;
    approved: library folders, series reorganisation, NFS hardening, host directories, chart values,
    storage test.

## Phase 1 results

- Chart, Argo CD applications, scripts, monitoring rules, docs, CI workflows.
- `scripts/validate.sh`: PASSED (production values: one expected `PENDING(phase2)` for the NAS).
- Local functional tests of backup/restore scripts (synthetic SQLite data): passed.

## Phase 2 results (2026-11-10)

NAS (Synology DS220+, DSM 7.3.2-86009 Update 5):
- Onboarded for Hermes (SSH key for nasUser; DSM home dir mode 777 -> 755, required for key login).
- A1: created `media/series`, `media/documentaries`, `media/home-videos` (owner nasUser:users).
- A2: 79 episode files moved from `movies/anime` to `series/` with Jellyfin names:
  `Hellsing (2001)` 13, `Hellsing Ultimate (2006)` 10, `Drifters (2016)` 12,
  `One Piece (1999)` 44 (absolute numbers 811-854, file names kept). `movies/anime/Drifters/Drifter.mp4`
  (unknown content) left in place. Log + undo script on the NAS:
  `media/.hermes-reorg-20261110-201310.log`, `media/.hermes-reorg-20261110-201310-undo.sh`.
- A3: NFS rule `*` rw/no_root_squash/insecure replaced by `<mr2-ip>` + `<mr0-ip>`
  read-only, root squash, privileged ports (DSM WebAPI). No NFS client was connected before the change.
- A4: no static IP set in DSM: the name `nasName.local` comes from the router's DHCP/DNS, and a
  static DSM address could drop that record or collide with the DHCP pool. Router reservation:
  owner action (open item).

Hosts:
- B: mr2 `/var/lib/mr-jellyfin/{config,cache}` 1000:1000 0750 (850 GB free).
- C: mr0 `/srv/nfs4/homes/mr/jellyfin/backup` 0775.

Repository (D): `values-production.yaml` media `nasName.local:/volumeUSBX/usbshare/media`, 458Gi,
libraries + `music`. `STRICT=1 scripts/validate.sh`: PASSED (31 objects valid against k8s 1.37.2).

Storage test (E), temporary namespace `mr-do-jellyfin-storagetest`, chart-rendered PVs/PVCs, pod on mr2
as uid 1000 under Pod Security `restricted`:
- All 4 PVCs Bound to their static PVs within 3 s.
- Chart preflight: `/media is nfs4`, 5 library folders ok, `preflight: OK`.
- Mounts: media `nfs4 ro,vers=4.1,hard,timeo=600,retrans=3,noatime`; backup `nfs4 rw,vers=4.1`;
  config/cache ext4 on mr2 NVMe.
- Media write attempt: `Read-only file system` (expected). Backup NFS write + delete: ok.
- Cache write 256 MiB with fsync: 327 MB/s. Media sequential read: 117 MB/s and 116 MB/s
  (1 GbE limit; NAS page cache not dropped).
- Inventory: movies 1, series 79, documentaries 0, home-videos 0, music 15,579 files.
- Recovery: pod deleted and recreated -> marker file from the first pod found on the local PV,
  NFS volumes mounted again, preflight OK.
- Cleanup: test namespace, 4 test PVs and the mr2 test directory removed; no test files left on NAS/mr0.
- Not tested: NFS access from a host outside the rule (the test host was unreachable); verified by
  the generated `/etc/exports` only. NAS outage during playback (Phase 6).

## Phase 3 results (2026-11-10/11)

Deployment (`kubectl apply -f kubernetes/application.yaml` on mr0, then Argo CD):
- Argo CD `mr-do-jellyfin` Synced/Healthy within 30 s; namespace with Pod Security `restricted`.
- Pod on mr2 as uid 1000, 0 restarts; 4 PVCs Bound; Service `192.168.x.x:8096` (MetalLB).
- Preflight: NFS media + 5 libraries ok; seeded `EnableMetrics=true`, `TranscodingTempPath=/transcode`.
- Jellyfin 12.4.0 started in 4.8 s, ffmpeg 8.1.3 (jellyfin-ffmpeg). No errors in the startup log
  (EF Core migration warnings on the fresh database only).
- LAN (from the Hermes host): `/health` 200, `/web/` 200, `/System/Info/Public`, `/metrics` ok.
- Probes work with the NetworkPolicy; a pod in another namespace is refused (NetworkPolicy works).
  The LB IP / ClusterIP is not reachable from the nodes themselves (by design, see troubleshooting).
- Prometheus `kubernetes-pods` job scrapes `<pod-ip>:8096/metrics`: up.

Setup (owner in the browser): wizard done, admin user `mr`, remote access off, UPnP off, metadata
country CH, API key `mr-do-jellyfin-automation` (Hermes store `JELLYFIN_API_KEY`, Kubernetes Secret
`mr-do-jellyfin-api-key`, created from stdin, 32 chars, not in Git).

Libraries (API, realtime monitoring off because NFS changes are not visible to inotify; scheduled
scan every 12 h): Movies `/media/movies`, Shows `/media/series`, Documentaries `/media/documentaries`,
Home Videos `/media/home-videos`, Music `/media/music`.

First full scan: 2 h 15 min (mostly music metadata). Result: 1 movie, 4 series, 79 episodes,
516 albums, 15,322 songs, 2,584 artists.
- Matched with TMDb/TVDb/IMDb ids, seasons and episode titles: Drifters (2016) 12/12,
  Hellsing (2001) 13/13, Hellsing Ultimate (2006) 10/10.
- One Piece (1999) matched (ids ok), but the 44 episodes (absolute numbers 811-854, no season folder)
  landed in "Season Unknown". 2026-11-11: moved to `Season 19` (TMDb numbering, S19E08-S19E51), then
  the whole series was deleted from the NAS on owner request (44 files, 6.0 GB; no recycle bin on the
  USB share). Log: `media/.hermes-onepiece-20261111-001550.log`.
- `movies/anime/Drifters/Drifter.mp4` ("Drifter (2011)", misdetected as "Drifters") deleted on owner
  request 2026-11-11; empty `movies/anime/` removed.
- Music: many files only have ID3v1 tags (warning "some fields may be truncated").

Playback (API test, Hellsing S01E01, h264 720x540 + aac in mp4):
- Direct Play supported; direct stream 52 MB at 28-29 MB/s.
- Remux HLS (stream copy) ok; forced software transcode (libx264, 640 px, 250 kbit/s): 25x realtime,
  0 ffmpeg errors. No GPU yet (Phase 4).
- Client playback (browser + Android TV): owner test 2026-11-11 - OK.

User accounts (2026-11-11, API): `schmutz`, `alexander`, `cose` - not admin, all libraries,
remote access off, no content deletion, no control of other sessions. Initial random passwords only in
the Hermes secret store (`JELLYFIN_PW_<NAME>`); users change them in the client (Settings > Profile).
`alexander`: max parental rating 12, unrated movies/shows/trailers/channel content blocked.
Verified: with the current library (ratings TV-MA, CH-16, R) `alexander` sees no movie or series,
`schmutz` sees all. User `liudmyla` was created by the owner in the dashboard.

Backup with API key: `BACKUP OK` - API archive `jellyfin-backup-20261111000536.zip` (8.7 MB,
67 entries, manifest server 12.4.0.0, sha256 ok) + files archive (26.6 MB, integrity ok).

## Phase 4 results (2026-11-11, part 1)

- GPU state before: `/dev/dri/renderD128` root:render(992), no process using `/dev/dri`, `gpu_busy_percent` 0.
- Device plugin app `mr-do-jellyfin-gpu-device-plugin` applied (`kubectl apply -f
  kubernetes/platform/gpu-device-plugin/application.yaml`). The DaemonSet pod failed with
  `StartError`: runc could not create `/dev/termination-log` because host `/dev` is mounted read-only
  over the container's `/dev`. Fix: `terminationMessagePath: /tmp/termination-log` (this PR). Verified
  with an identical test pod: plugin registered, node allocatable `devic.es/dri-render: 1`.
- vainfo + ffmpeg tests in a non-privileged pod with the production image: see
  [hardware-compatibility.md](hardware-compatibility.md). HW decode H.264/HEVC 8+10-bit/VP9/AV1, HW
  encode H.264/HEVC/AV1; no MPEG-2/VC-1/VP8; HDR tone mapping failed (no HDR content in the library).
  Software transcode 1080p->720p used 7.9 CPU cores, the VA-API transcode 0.27 cores.
- Test namespace removed.

## Phase 4 results (2026-11-11, part 2, after PR #3 merge)

- Argo CD synced both apps to `d4e7ae4` within 30 s: device plugin pod Running (0 restarts), node mr2
  allocatable/allocated `devic.es/dri-render` 1/1, Jellyfin restarted once with the render node.
- `scripts/configure-transcoding.py` applied VA-API settings (idempotent re-run: no change).
- Jellyfin transcodes use the GPU: H.264 source fully in hardware (31.6x, 0.36 CPU cores); VP8 source
  software decode + hardware encode (28x, 6 cores = pod limit). Details in
  [hardware-compatibility.md](hardware-compatibility.md).

## Phase 5 results (2026-11-11)

- Owner: NAS DHCP reservation on the router done (NAS still <nas-ip>, `nasName.local`).
- Owner choice: plugin Playback Reporting.
- Playback Reporting 19.0.0.0 (ABI 12.0) installed from the official repository; pod restarted
  (`kubectl delete pod`), plugin `Active`.
- The TV part of Phase 5 (and its later changes) was removed on 2026-11-28; see the last section.

## Phase 6 results (2026-11-11)

- jellyfin_exporter sidecar enabled (PR #9) with transcoding/tasks/storage collectors (PR #10);
  Prometheus target up.
- mr-do-observer PR #32: Grafana dashboard "Jellyfin", 13 alert rules, contact point `callmebot`
  + `callmebot-relay`; every PromQL expression was run against the live Prometheus first. Grafana
  provisioning loaded 13 rules (10 normal at start). End-to-end alert test fired and resolved through
  CallMeBot (Telegram, HTTP 200). See [monitoring/README.md](../monitoring/README.md).
- CallMeBot recipient: first Christoph/Telegram (default), changed to Konstantin/WhatsApp on the
  owner's answer (2026-11-11); Secret update only.
- Four-viewer load test (synthetic clients, 300 s): 4K Direct Play + 1080p Direct Play + 2 x 1080p
  hardware transcodes, 0 stalls, 0 ffmpeg errors, startup 0.45-1.4 s, pod CPU max 0.86 cores, node
  max 0.71 of 16 cores, network out avg 40 Mbit/s. Details and limits:
  [hardware-compatibility.md](hardware-compatibility.md#capacity-phase-6-load-test-2026-11-11).
- Test media and the temporary library were removed afterwards (NAS folder, `/cache` files).

## Phase 7 results - production acceptance (2026-11-11)

| Check | Result |
|---|---|
| Health (`scripts/healthcheck.sh` from the LAN; `WITH_KUBECTL=1 SKIP_HTTP=1` on mr0) | HEALTHY / HEALTHY: deployment available, 4 PVCs Bound, 0 restarts, Argo CD Synced/Healthy |
| Argo CD | `mr-do-jellyfin`, `mr-do-jellyfin-gpu-device-plugin`, 4 x `mr-do-observer-*`: Synced/Healthy |
| Scheduled backup | CronJob ran unattended 03:15 (11 s): `jellyfin-files-20261111-031500.tar.gz` + API archive |
| Restore test with real data | newest archive restored into an isolated instance (temporary namespace, read-only backup mount, removed afterwards): checksum ok, `jellyfin.db` + `playback_reporting.db` restored, server started in 3.6 s; users (5, incl. parental limit), libraries (5), plugins (7), VA-API settings, item counts **identical to production** |
| Restart resilience | Jellyfin pod deleted: ready after 33 s, GPU re-allocated, users/libraries/plugins/settings back, Prometheus `jellyfin_up` 1, no alert (below the 5 min threshold) |
| Alerts | end-to-end fire + resolve through CallMeBot (Phase 6) |
| Capacity | four-viewer test passed (Phase 6) |
| Docs | every Helm value, env var, port, volume, image, UID in README |

Changes in Phase 7:

- Transcoding: `EnableSegmentDeletion` (keep 720 s) and `EnableThrottling` (180 s) on
  (`scripts/configure-transcoding.py`). Reason: `/transcode` is a 30Gi emptyDir - four long
  transcodes (2 h at 8 Mbit/s = 7 GB each) could exceed it and evict the pod; software-decoded
  sources ran at the 6-core limit. Measured: VP8 1080p transcode, client fetching only the first
  segment: ffmpeg stops at 111 segments (~330 s ahead), pod CPU then ~0.02 cores (before: 6 cores
  until the file was finished). H.264 and VP8 transcodes still deliver segments normally.
- Restore finding: the restored `encoding.xml` points to `/transcode`; an instance without that
  mount fails to start (`UnauthorizedAccessException '/transcode'`). The chart always mounts it; a
  manual DR instance needs it too ([backup-recovery.md](backup-recovery.md)).

## After acceptance (2026-11-11)

- Test media added to `movies/`: "Big Buck Bunny (2008)" (Blender Foundation, CC BY 3.0, versions
  2160p60 and 1080p30) and "Sol Levante (2020)" (Netflix Open Content, CC BY 4.0, HDR10; licence note
  next to the file). BBB: direct stream ~190 Mbit/s to a LAN host; 4K60 H.264 -> 1080p VA-API 3.6x,
  -> 720p 5.0x realtime.
- HDR10 -> SDR tone mapping verified with Sol Levante and enabled
  ([hardware-compatibility.md](hardware-compatibility.md#tone-mapping-hdr10---sdr)).
- Owner request to download purchased commercial anime (Solo Leveling, Hunter x Hunter): not done,
  only unlicensed download sources exist. Owner chose to skip.

## Owner decisions 2026-11-11 (evening)

- Alerts go to Konstantin via WhatsApp (CallMeBot), not Christoph.
- Media has **no copy and no backup** (not important, can be downloaded again): no NAS-side copy,
  no media in the mr0 backups or elsewhere. The Jellyfin configuration backup (mr0) stays.

Read-only root filesystem for the Jellyfin container (2026-11-11): the container's writable overlay
layer on mr2 after 14 h of use (transcodes incl. HDR tone mapping, scans, backups) contained
only runtime mount points and an empty `/var/tmp`. `/var/tmp` is now mounted from the tmp emptyDir and
`securityContext.readOnlyRootFilesystem` defaults to `true`. Pre-test: Jellyfin 12.4 started read-only
from the latest backup in an isolated namespace (startup 3.6 s, configuration identical).

Load-test progress reports (HTTP 400), root cause 2026-11-11: Jellyfin log
`ArgumentOutOfRangeException at Jellyfin.Plugin.PlaybackReporting.EventMonitorEntryPoint.SessionManager_PlaybackProgress`;
the plugin builds its key from `e.Users[0]`, which is empty for API-key sessions (no user). Not a
server or client problem: progress from a real browser session was processed normally.
`scripts/loadtest/loadtest.py` now sends only start/stop (sessions still visible in Jellyfin).

## TV removal and optimisation (2026-11-28, PR #18)

Live TV removed 2026-11-28 (PR #18), owner decision, no replacement: the 11-channel M3U tuner list,
the programme guide pod (grabber + sanitize + pin sidecars), their chart values/templates, the two
channel scripts and the related docs are gone. Earlier Git history keeps the old design.

- Chart: no extra Deployment, Service, ConfigMaps or NetworkPolicy any more; the Jellyfin pod has no
  channel-list volume. After the merge Argo CD (prune) deletes the old objects.
- Phase 2 (after the merge, through the Jellyfin API): remove the tuner and listings provider still
  registered in Jellyfin, then apply `scripts/configure-transcoding.py`.
- Follow-up outside this repository: the alert rule `jf-epg` in ElTabaco/mr-do-observer
  (`scripts/gen-jellyfin-monitoring.py`) has no target any more (no data = OK, so it does not fire);
  remove it there.

Optimisations (measured 2026-11-28 in the running pod, details in
[hardware-compatibility.md](hardware-compatibility.md#encoder-check-2026-11-28)):

- `AllowHevcEncoding` and `AllowAv1Encoding` on: vainfo lists encode entrypoints for H.264, HEVC
  Main/Main10 and AV1 Profile0; `h264_vaapi`, `hevc_vaapi` (8 + 10 bit) and `av1_vaapi` (8 + 10 bit)
  encodes ran with 0 errors. Clients that do not declare HEVC/AV1 keep getting H.264.
- Trickplay: `EnableHwAcceleration` on (VA-API decode + scale). `EnableHwEncoding` stays off: the
  radeonsi driver has no JPEG encoder (`mjpeg_vaapi`: "No usable encoding entrypoint"), and Jellyfin
  uses `mjpeg_vaapi` only with the Intel iHD driver.
- Resources reviewed and kept at 1 CPU / 2Gi request, 6 CPU / 8Gi limit
  ([hardware-compatibility.md](hardware-compatibility.md#resources-review-2026-11-28)).

## Values out of the repository (2026-11-29)

Owner decision: the repository stays public, and the real environment values are removed from the
current tree (no history rewrite; older commits keep them).

- `kubernetes/chart/values-production.yaml` deleted. Non-sensitive production settings are now
  `values.yaml` defaults (`gpu.enabled`, `service.extraPorts [80]`, `service.addressPool`,
  `persistence.media.size 458Gi`, `preflight.libraries` + `music`, `exporter.enabled` +
  `extraCollectors`).
- Sensitive keys (published URL, nodeSelector, LB IP, source ranges, LAN CIDRs, config/cache node,
  NAS server/export, backup server/path) live only in mr0
  `/srv/nfs4/homes/mr/jellyfin/deploy/values-production.yaml` (monthly per-app backup) and in the
  Argo CD Application as `spec.source.helm.valuesObject`.
- `kubernetes/application.yaml` references `values.yaml` only; `kubernetes/apply.sh` validates the
  values file (required keys, no `---`, no tabs) and injects it (`--print`, `--diff`, apply with a
  server-side dry run first).
- Proof: the production render (values.yaml + external file) is byte-identical to the render of
  `values.yaml` + `values-production.yaml` at eb82324. `scripts/validate.sh` renders production only
  with `PROD_VALUES`, always checks `apply.sh --print`, and runs the new real-value guard
  `scripts/check-no-real-values.sh` (also in CI).
- Scripts (`healthcheck.sh`, `configure-transcoding.py`, `loadtest/*.py`) have no LAN address
  defaults any more: `JELLYFIN_URL` / `PROMETHEUS_URL` are required.

## Library optimisations (2026-11-29)

New idempotent script `scripts/configure-libraries.py` (Jellyfin API only, no chart change):

- Trickplay (seek previews) on for Movies, Shows and Documentaries:
  `EnableTrickplayImageExtraction` `true`, `ExtractTrickplayImagesDuringLibraryScan` `false` (the
  nightly "Generate Trickplay Images" task at 03:00 creates them, scans stay fast),
  `SaveTrickplayWithMedia` `false` (media is read-only). Music and Home Videos unchanged.
  `TrickplayOptions` were already conservative (1 thread, `BelowNormal`, VA-API decode on,
  hardware JPEG encode off) and were not changed.
- Triggers for maintenance tasks that had none: Clean Activity Log daily 04:00, User data cleanup
  weekly Sunday 04:30.
- Applied live: dry run 5 changes, run "applied 5 setting(s)", dry run again "already as
  configured". Re-GET `/Library/VirtualFolders` vs the snapshot taken before: only
  `EnableTrickplayImageExtraction` changed, on exactly the three libraries. Clean Activity Log run
  once by hand: Completed.

## Open items

- None.
