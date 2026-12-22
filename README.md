# mr-jellyfin

Self-hosted streaming platform for the mr home lab: one [Jellyfin](https://jellyfin.org) server on the
k3s cluster, deployed by Argo CD from this repository. LAN only.

| | |
|---|---|
| Argo CD application | `mr-do-jellyfin` (`kubernetes/application.yaml`) |
| Namespace | `mr-do-jellyfin` (created by Argo CD, Pod Security `restricted`) |
| Jellyfin | 12.4, image `docker.io/jellyfin/jellyfin:12.4.20261026-211555@sha256:fea863d0cd9ec445985d9c75fc6ed64e38a1d2766cf0c250a33d553f4fc1b771` |
| URL | `http://192.168.x.x` (port 80) or `http://192.168.x.x:8096` (MetalLB, LAN `192.168.x.x/24` only, plain HTTP) |
| Node | `mr2` (AMD Ryzen 7 7840HS, Radeon 780M iGPU, VCN 4.0) |
| Media | Synology NAS `nasName.local:/volumeUSBX/usbshare/media` (USB SSD, 458 GB) over NFSv4.1, read-only |
| State | node-local SSD on mr2: `/var/lib/mr-jellyfin/{config,cache}` |
| Backups | daily 03:15 Europe/Zurich to `controlNode.local:/nfsExportX/mr/jellyfin/backup`, 14 kept |
| Status | In production (Phase 7 acceptance passed 2026-11-11): VA-API, monitoring and alerts; see [docs/phase-log.md](docs/phase-log.md) |

Addresses, host names and NFS export paths in this README and `docs/` are placeholders (`192.168.x.x`,
`192.168.x.0/24`, `nasName.local`, `controlNode.local`, `/nfsExportX/mr`, `<mr2-ip>`, ...). The real
deployment values are not in this repository; see [Where real values live](#where-real-values-live).

## Where real values live

The repository is public. Environment values (IPs, CIDRs, node names, NAS host and export, backup
target, published URL) exist in exactly two places, never in Git:

| Copy | Location | Role |
|---|---|---|
| Values file (source of truth) | mr0 `/nfsExportX/mr/jellyfin/deploy/values-production.yaml` (NFS share, user `mr`) | edited by hand; read by `kubernetes/apply.sh` |
| Argo CD Application | `argocd/mr-do-jellyfin` `spec.source.helm.valuesObject` (cluster) | what Argo CD renders with, on top of `values.yaml` from Git |

- The values file is covered by mr0's monthly `backup.timer` (archive
  `/home/mr/backup/jellyfin/jellyfin-YYYY-MM-DD.tar.gz`); the Application object holds a second copy
  ([docs/backup-recovery.md](docs/backup-recovery.md#external-values-file)).
- Keys that belong in the file: column "Set in" = **external** in [Helm values](#helm-values).
  `kubernetes/apply.sh` refuses to run if one of them is missing or empty.
- File format: plain YAML maps (comments allowed), no `---` document markers, no tabs.
- `scripts/check-no-real-values.sh` (CI) fails if a concrete `192.168.*` address, a `.local` host name
  other than the placeholders, a numbered NAS USB volume or an NFS export directory appears in a
  tracked file.

Template (placeholders, replace every value):

```yaml
publishedServerUrl: "http://192.168.x.x:8096"
nodeSelector:
  kubernetes.io/hostname: mr2
service:
  loadBalancerIP: 192.168.x.x
  loadBalancerSourceRanges:
    - 192.168.x.0/24
networkPolicy:
  lanCidrs:
    - 192.168.x.0/24
persistence:
  config:
    node: mr2
  cache:
    node: mr2
  media:
    server: nasName.local
    path: /volumeUSBX/usbshare/media
  backup:
    server: controlNode.local
    path: /nfsExportX/mr/jellyfin/backup
```

Apply or change the values (on mr0, from a checkout of this repository):

```console
export VALUES_FILE=/nfsExportX/mr/jellyfin/deploy/values-production.yaml   # required, no default
kubernetes/apply.sh --print   # generated Application (valuesObject = the file), no cluster access
kubernetes/apply.sh --diff    # kubectl diff against the live Application
kubernetes/apply.sh           # kubectl apply --dry-run=server, then kubectl apply
VALUES_FILE=/other/file.yaml kubernetes/apply.sh --diff   # another values file
```

Do not `kubectl apply -f kubernetes/application.yaml` directly: without `valuesObject` the chart fails
its required values and Argo CD reports a ComparisonError until `apply.sh` is run again (nothing is
pruned meanwhile).

## Repository layout

```text
README.md                         this file (all ports, paths, values)
docs/
  architecture.md                 components, data flow, storage, network, security
  installation.md                 host preparation + first deployment (Phases 2-4)
  operations.md                   daily operation, upgrades, rollback, users, API keys
  troubleshooting.md              symptoms -> checks -> fixes
  backup-recovery.md              backup design, restore, disaster recovery, restore test
  hardware-compatibility.md       GPU / VA-API report (Phase 0 facts, Phase 4 measurements)
  plugins-and-sources.md          online sources: supported / candidate / not supported
  decisions.md                    design decisions and their reasons
  phase-log.md                    phases, approvals, open items
kubernetes/
  application.yaml                Argo CD Application template (helm.valuesObject injected by apply.sh)
  apply.sh                        builds + applies the Application from VALUES_FILE (run on mr0)
  chart/                          Helm chart mr-do-jellyfin
    Chart.yaml
    values.yaml                   defaults incl. non-sensitive mr home lab settings (documented below)
    ci/test-values.yaml           validation-only values (documentation domains/IPs), also apply.sh test input
    files/preflight.sh            init container: NFS + library checks, first-boot config seed
    files/backup.py               backup CronJob
    files/restore.py              restore pod (used by scripts/restore.sh)
    templates/                    Deployment, Service, PV/PVC, NetworkPolicy, CronJob, ConfigMap
  platform/gpu-device-plugin/     separate Argo CD app: generic-device-plugin (renderD128 on mr2)
monitoring/
  alerts.yaml                     Prometheus rules (staged for mr-do-observer, Phase 6)
  alerts.test.yaml                promtool unit tests
  README.md
plugins/README.md                 plugin policy and evaluation checklist
scripts/
  validate.sh                     static validation (lint, render, schemas, policy, rules, scripts, secrets)
  policy_check.py                 pinned images, Retain/keep storage, no privileged pods
  backup.sh                       run a backup now (pre-upgrade), wait for result
  restore.sh                      list / restore files backup / stage API archive
  healthcheck.sh                  HTTP + Kubernetes + Argo CD health
  check-no-secrets.sh             secret scan (CI)
  check-no-real-values.sh         real-value guard: no home-lab IPs, host names or exports (CI)
  configure-transcoding.py        apply the verified VA-API encoding + trickplay settings through the Jellyfin API
  configure-libraries.py          library trickplay options + maintenance task triggers through the Jellyfin API
  loadtest/                       four-viewer load test: media generator, synthetic clients, in-pod sampler, analysis
.github/workflows/                validate.yml, check-secrets.yml
```

## Network and ports

| Port | Protocol | Where | Purpose |
|---|---|---|---|
| 8096 | TCP/HTTP | Service `mr-do-jellyfin` (LoadBalancer `192.168.x.x`, pool `first-pool`) -> container `http` | Web UI, API, clients, `/health`, `/metrics` |
| 80 | TCP/HTTP | Service `mr-do-jellyfin` port `http-80` (`service.extraPorts`) -> container `http` (8096) | same as 8096, URL without port |
| 9594 | TCP/HTTP | exporter sidecar (only if `exporter.enabled`) | jellyfin_exporter metrics for Prometheus |
| 8080 | TCP/HTTP | generic-device-plugin pod (kube-system, mr2) | plugin health/metrics (not exposed) |

- `externalTrafficPolicy: Local`: client IP preserved (Jellyfin LAN detection), IP announced from mr2.
- `loadBalancerSourceRanges: 192.168.x.0/24` and a NetworkPolicy (LAN CIDR, `monitoring` namespace, backup job).
- No Ingress, no HTTPS, no port forwarding (decision: LAN only, plain HTTP; [docs/decisions.md](docs/decisions.md)).
- Not available behind a LoadBalancer: UDP 7359 client auto-discovery and DLNA (need host networking). Clients connect with `http://192.168.x.x` or `http://192.168.x.x:8096`.

## Storage

| Volume | Mount | Kind | Node / server path | Size | Access |
|---|---|---|---|---|---|
| `mr-do-jellyfin-pvc-config` | `/config` | local PV, Retain | mr2 `/var/lib/mr-jellyfin/config` | 20Gi | RWO |
| `mr-do-jellyfin-pvc-cache` | `/cache` | local PV, Retain | mr2 `/var/lib/mr-jellyfin/cache` | 50Gi | RWO |
| `mr-do-jellyfin-pvc-media` | `/media` | NFS PV, Retain | `nasName.local:/volumeUSBX/usbshare/media` | 458Gi | ROX, read-only |
| `mr-do-jellyfin-pvc-backup` | `/backup` (backup job only) | NFS PV, Retain | `controlNode.local:/nfsExportX/mr/jellyfin/backup` | 50Gi | RWX |
| `transcode` | `/transcode` | emptyDir | mr2 node disk | limit 30Gi | wiped on restart |
| `tmp` | `/tmp`, `/var/tmp` (subPath `var-tmp`) | emptyDir | mr2 node disk | limit 2Gi (shared) | wiped on restart |

Contents of `/config` (Jellyfin data dir, official image layout):
`config/` server settings (`system.xml`, `encoding.xml`, `network.xml`, ...),
`data/jellyfin.db` database, `data/backups/` Jellyfin backup archives, `plugins/` plugins,
`plugins/configurations/` plugin settings, `root/` library definitions, `metadata/` images/NFO cache,
`log/` server logs.

Library folders expected below the NFS export (checked by the preflight init container):
`movies/`, `series/`, `documentaries/`, `home-videos/`, `music/` -> in Jellyfin `/media/movies`,
`/media/series`, `/media/documentaries`, `/media/home-videos`, `/media/music`.

Every PV/PVC has `helm.sh/resource-policy: keep` and `argocd.argoproj.io/sync-options: Prune=false,Delete=false`;
every PV has `persistentVolumeReclaimPolicy: Retain`.

## Identity and permissions

| Item | Value |
|---|---|
| UID / GID (Jellyfin, preflight, backup, restore) | `1000` / `1000` |
| UID / GID (exporter sidecar) | `65534` / `65534` (image `USER`) |
| fsGroup | `1000` (`fsGroupChangePolicy: OnRootMismatch`) |
| Supplemental group with GPU | `992` = `render` on mr2 (owner group of `/dev/dri/renderD128`) |
| Owner of `/var/lib/mr-jellyfin/{config,cache}` on mr2 | `1000:1000`, mode `0750` (Phase 2) |
| NAS export | read access for the mapped NFS user is enough; mounted read-only |
| Container security | non-root, `allowPrivilegeEscalation: false`, all capabilities dropped, `seccomp: RuntimeDefault`, read-only root filesystem (all containers), no privileged, no hostPath |
| GPU access | extended resource `devic.es/dri-render: 1` from the device plugin (no privileged mode) |

## Images (all pinned by tag and digest)

| Image | Tag | Digest | Used by |
|---|---|---|---|
| `docker.io/jellyfin/jellyfin` | `12.4.20261026-211555` | `sha256:fea863d0cd9ec445985d9c75fc6ed64e38a1d2766cf0c250a33d553f4fc1b771` | Jellyfin, preflight init |
| `docker.io/library/python` | `3.14.10-slim-trixie` | `sha256:9aaa474097d094040649f2162a627c0049b408f52138d980916788d80f04802f` | backup CronJob, restore pod |
| `docker.io/rebelcore/jellyfin-exporter` | `v1.6.0` | `sha256:d1985ef9ad50b8924e74ee1dd12accd64936a65150375a8e190c2293b6e2678c` | exporter sidecar (Phase 6) |
| `docker.io/squat/generic-device-plugin` | `7626d56` (release 0.2.0) | `sha256:11fa77056eb09661c08ab9760778eec7fded67b0119fff2536b064b28d1211c1` | GPU device plugin (Phase 4) |

## Environment variables

| Container | Variable | Value | Source |
|---|---|---|---|
| jellyfin | `TZ` | `Europe/Zurich` | `timeZone` |
| jellyfin | `JELLYFIN_PublishedServerUrl` | `http://192.168.x.x:8096` | `publishedServerUrl` |
| jellyfin | `JELLYFIN_DATA_DIR`, `JELLYFIN_CONFIG_DIR`, `JELLYFIN_CACHE_DIR`, `JELLYFIN_LOG_DIR`, `JELLYFIN_FFMPEG` | `/config`, `/config/config`, `/cache`, `/config/log`, `/usr/lib/jellyfin-ffmpeg/ffmpeg` | image defaults (unchanged) |
| preflight | `LIBRARIES` | `movies series documentaries home-videos music` | `preflight.libraries` |
| preflight | `SEED_ENABLE_METRICS`, `SEED_TRANSCODE_PATH` | `true`, `true` | `preflight.seed*` |
| backup | `CONFIG_DIR`, `BACKUP_DIR`, `WORK_DIR` | `/config`, `/backup`, `/work` | fixed |
| backup | `KEEP`, `KEEP_LOCAL_API_ARCHIVES` | `14`, `3` | `backup.keep`, `backup.keepLocalApiArchives` |
| backup | `JELLYFIN_URL` | `http://mr-do-jellyfin.mr-do-jellyfin.svc.cluster.local:8096` | rendered |
| backup | `JELLYFIN_API_KEY` | Secret `mr-do-jellyfin-api-key` key `api-key` (optional) | created out of band |
| backup | `API_RETRIES`, `API_RETRY_SLEEP` | `3`, `120` (script defaults) | - |
| exporter | `JELLYFIN_ADDRESS`, `JELLYFIN_TOKEN` | `http://127.0.0.1:8096`, Secret `mr-do-jellyfin-api-key`/`api-key` | `exporter.*` |
| exporter | args `--collector.<name>` | `transcoding`, `tasks`, `storage` | `exporter.extraCollectors` |
| restore | `ARCHIVE`, `MODE` | archive file name, `files` or `stage-api` | `scripts/restore.sh` |

Secrets are never in Git. The only Secret is `mr-do-jellyfin-api-key` (Jellyfin admin API key), created in
Phase 3 with `kubectl create secret` ([docs/operations.md](docs/operations.md#api-key-secret)).

## Helm values

Defaults in `kubernetes/chart/values.yaml` (Git). Keys marked **external** are set only in the external
values file ([Where real values live](#where-real-values-live)); their production column shows
placeholders. All other keys run with the `values.yaml` default in production.

| Key | Default (`values.yaml`) | Set in | Production | Meaning |
|---|---|---|---|---|
| `fullnameOverride` | `""` | values.yaml | = default | resource name prefix (default: release name `mr-do-jellyfin`) |
| `image.repository` / `tag` / `digest` / `pullPolicy` | see Images | values.yaml | = default | Jellyfin image; `latest` and missing digest fail rendering |
| `timeZone` | `Europe/Zurich` | values.yaml | = default | TZ for Jellyfin and the backup schedule |
| `publishedServerUrl` | `""` | **external** | `http://192.168.x.x:8096` | URL in discovery replies (`JELLYFIN_PublishedServerUrl`) |
| `nodeSelector` | `{}` | **external** | `kubernetes.io/hostname: mr2` | pod placement |
| `tolerations` | `[]` | values.yaml | = default | pod tolerations |
| `securityContext.runAsUser` / `runAsGroup` / `fsGroup` | `1000` / `1000` / `1000` | values.yaml | = default | identity |
| `securityContext.supplementalGroups` | `[]` | values.yaml | = default | extra groups (render GID added when GPU on) |
| `securityContext.readOnlyRootFilesystem` | `true` | values.yaml | = default | Jellyfin container root fs read-only (verified 2026-11-11; writes only to volumes and `/var/tmp`) |
| `gpu.enabled` | `true` | values.yaml | = default | request the render node (Phase 4) |
| `gpu.resourceName` | `devic.es/dri-render` | values.yaml | = default | device plugin resource |
| `gpu.renderGroupId` | `992` | values.yaml | = default | render GID on the GPU node (mr2) |
| `gpu.vaapiDevice` | `/dev/dri/renderD128` | values.yaml | = default | VA-API device for the Jellyfin dashboard |
| `exporter.enabled` | `true` | values.yaml | = default | jellyfin_exporter sidecar (port `exporter.port` 9594, scrape annotation moves there) |
| `exporter.extraCollectors` | `[transcoding, tasks, storage]` | values.yaml | = default | `--collector.<name>` flags in addition to media, playing, system, users |
| `service.type` / `port` | `LoadBalancer` / `8096` | values.yaml | = default | Service |
| `service.extraPorts` | `[80]` | values.yaml | = default | additional Service ports -> container port 8096 (named `http-<port>`) |
| `service.loadBalancerIP` | `""` | **external** | `192.168.x.x` | MetalLB IP (annotation `metallb.io/loadBalancerIPs`) |
| `service.addressPool` | `first-pool` | values.yaml | = default | MetalLB pool (annotation `metallb.io/address-pool`) |
| `service.externalTrafficPolicy` | `Local` | values.yaml | = default | keep client IP |
| `service.loadBalancerSourceRanges` | `[]` | **external** | `[192.168.x.0/24]` | allowed client CIDRs |
| `service.annotations` | `{}` | values.yaml | = default | extra Service annotations |
| `networkPolicy.enabled` | `true` | values.yaml | = default | ingress policy |
| `networkPolicy.lanCidrs` | `[]` | **external** | `[192.168.x.0/24]` | clients allowed on 8096 |
| `networkPolicy.monitoringNamespace` | `monitoring` | values.yaml | = default | Prometheus namespace |
| `persistence.config.localPath` / `size` | `/var/lib/mr-jellyfin/config` / `20Gi` | values.yaml | = default | config + database volume |
| `persistence.config.node` | `""` | **external** | `mr2` | node that holds the config dir (required) |
| `persistence.cache.localPath` / `size` | `/var/lib/mr-jellyfin/cache` / `50Gi` | values.yaml | = default | cache volume |
| `persistence.cache.node` | `""` | **external** | `mr2` | node that holds the cache dir (required) |
| `persistence.media.server` / `path` | `""` / `""` | **external** | `nasName.local` / `/volumeUSBX/usbshare/media` | NAS NFS host name and export (required) |
| `persistence.media.size` / `readOnly` | `458Gi` / `true` | values.yaml | = default | media PV |
| `persistence.media.mountOptions` | `nfsvers=4.1, hard, timeo=600, retrans=3, noatime` | values.yaml | = default | NFS mount options |
| `persistence.backup.server` / `path` | `""` / `""` | **external** | `controlNode.local` / `/nfsExportX/mr/jellyfin/backup` | backup NFS target (required when `backup.enabled`) |
| `persistence.backup.size` / `mountOptions` | `50Gi` / `nfsvers=4.1, hard, timeo=600, retrans=3` | values.yaml | = default | backup PV |
| `persistence.transcode.sizeLimit` | `30Gi` | values.yaml | = default | `/transcode` emptyDir |
| `persistence.tmp.sizeLimit` | `2Gi` | values.yaml | = default | `/tmp` emptyDir |
| `preflight.enabled` | `true` | values.yaml | = default | init container |
| `preflight.libraries` | `movies, series, documentaries, home-videos, music` | values.yaml | = default | required folders below `/media` |
| `preflight.seedEnableMetrics` | `true` | values.yaml | = default | first boot: `system.xml` with `EnableMetrics=true` |
| `preflight.seedTranscodePath` | `true` | values.yaml | = default | first boot: `encoding.xml` with `TranscodingTempPath=/transcode` |
| `metrics.scrape` | `true` | values.yaml | = default | `prometheus.io/*` pod annotations (8096 `/metrics`, or 9594 with exporter) |
| `exporter.image.*` / `port` | see Images / `9594` | values.yaml | = default | exporter |
| `exporter.apiKeySecret` / `apiKeySecretKey` | `mr-do-jellyfin-api-key` / `api-key` | values.yaml | = default | exporter token Secret |
| `exporter.resources` | 10m/32Mi request, 100m/64Mi limit | values.yaml | = default | exporter resources |
| `backup.enabled` | `true` | values.yaml | = default | backup CronJob + backup PV/PVC |
| `backup.schedule` | `15 3 * * *` | values.yaml | = default | cron (in `timeZone`) |
| `backup.keep` | `14` | values.yaml | = default | archives kept per kind on the backup target |
| `backup.keepLocalApiArchives` | `3` | values.yaml | = default | API archives kept in `/config/data/backups` |
| `backup.image.*` | see Images | values.yaml | = default | backup / restore image |
| `backup.apiKeySecret` / `apiKeySecretKey` | `mr-do-jellyfin-api-key` / `api-key` | values.yaml | = default | optional API key for `POST /Backup/Create` |
| `backup.activeDeadlineSeconds` | `3600` | values.yaml | = default | job timeout |
| `backup.resources` | 50m/128Mi request, 1 CPU/512Mi limit | values.yaml | = default | job resources |
| `resources` | 1 CPU / 2Gi request, 6 CPU / 8Gi limit | values.yaml | = default | Jellyfin container; reviewed 2026-11-28 against measured usage and kept ([docs/hardware-compatibility.md](docs/hardware-compatibility.md#resources-review-2026-11-28)) |
| `probes.startup` | period 10s, failure 60, timeout 5s | values.yaml | = default | up to 10 min for start/migrations |
| `probes.liveness` | period 30s, failure 5, timeout 5s | values.yaml | = default | `/health` |
| `probes.readiness` | period 10s, failure 3, timeout 5s | values.yaml | = default | `/health` |
| `extraEnv` | `[]` | values.yaml | = default | extra env for Jellyfin |

Deployment strategy is `Recreate` with `replicas: 1` (SQLite database; never two instances).

## Jellyfin server settings (API, `scripts/configure-transcoding.py`)

Jellyfin keeps these in `/config/config/encoding.xml` and `system.xml`, not in the chart. The script
reads the full object, changes only the keys below, writes it back and re-reads it (`--dry-run`
prints the diff). Reasons and measurements: [docs/hardware-compatibility.md](docs/hardware-compatibility.md).

| Setting | Value | Changed |
|---|---|---|
| `HardwareAccelerationType` / `VaapiDevice` | `vaapi` / `/dev/dri/renderD128` | - |
| `HardwareDecodingCodecs` | `h264, hevc, vp9, av1` (10-bit HEVC + VP9 on, HEVC RExt off) | - |
| `PreferSystemNativeHwDecoder` | `true` | - |
| `EnableHardwareEncoding` | `true` | - |
| `AllowHevcEncoding` | `true` | 2026-11-28 (was `false`) |
| `AllowAv1Encoding` | `true` | 2026-11-28 (was `false`) |
| `EnableTonemapping` / `EnableVppTonemapping` | `true` / `false` | - |
| `EnableSegmentDeletion` / `SegmentKeepSeconds` | `true` / `720` | - |
| `EnableThrottling` / `ThrottleDelaySeconds` | `true` / `180` | - |
| `TrickplayOptions.EnableHwAcceleration` | `true` (VA-API decode + scale) | 2026-11-28 (was `false`) |
| `TrickplayOptions.EnableHwEncoding` | `false` (no VA-API JPEG encoder on radeonsi) | - |

Rollback of HEVC/AV1 output: `scripts/configure-transcoding.py --no-hevc-av1-encoding` sets both
`Allow*Encoding` keys to `false` (all clients get H.264); see
[docs/hardware-compatibility.md](docs/hardware-compatibility.md#jellyfin-settings-applied-by-scriptsconfigure-transcodingpy).

Other `TrickplayOptions` keys are Jellyfin defaults and not changed by any script (read
2026-11-29): `ProcessThreads` `1`, `ProcessPriority` `BelowNormal`, `ScanBehavior` `NonBlocking`,
`Interval` `10000` ms, `WidthResolutions` `[320]`, `TileWidth`/`TileHeight` `10`/`10`,
`JpegQuality` `90`, `Qscale` `4`, `EnableKeyFrameOnlyExtraction` `false`.

## Library options and task triggers (API, `scripts/configure-libraries.py`)

Same pattern: full objects are read, only the keys below change, the result is re-read and compared
(any other changed key fails the run), `--dry-run` prints the diff. Library options are posted to
`/Library/VirtualFolders/LibraryOptions` as the complete object; task triggers replace the task's
whole trigger list (`/ScheduledTasks/{id}/Triggers`). Times are server local time (`Europe/Zurich`).

| Library | `EnableTrickplayImageExtraction` | `ExtractTrickplayImagesDuringLibraryScan` | `SaveTrickplayWithMedia` | Changed |
|---|---|---|---|---|
| Movies | `true` | `false` | `false` | 2026-11-29 (was `false`) |
| Shows | `true` | `false` | `false` | 2026-11-29 (was `false`) |
| Documentaries | `true` | `false` | `false` | 2026-11-29 (was `false`) |
| Music | `false` | `false` | `false` | not managed (audio) |
| Home Videos | `false` | `false` | `false` | not managed (owner: unchanged) |

Trickplay images are generated by the scheduled task, not during library scans, and stored in
`/config` (media is read-only). Chapter image extraction stays off in all libraries.

| Scheduled task | Trigger | Managed | Changed |
|---|---|---|---|
| Generate Trickplay Images (`RefreshTrickplayImages`) | daily 03:00 | no (Jellyfin default) | - |
| Clean Activity Log (`CleanActivityLog`) | daily 04:00 (keeps `ActivityLogRetentionDays` = 30) | yes | 2026-11-29 (was no trigger) |
| User data cleanup task (`CleanupUserDataTask`) | weekly, Sunday 04:30 | yes | 2026-11-29 (was no trigger) |

Rollback: `scripts/configure-libraries.py --no-trickplay` (extraction off on the three libraries;
generated images stay until removed in the dashboard) and `--no-task-triggers` (empty trigger lists,
the state before).

## Validation

```console
scripts/validate.sh       # static checks, no cluster access (renders ci/test-values.yaml)
PROD_VALUES=/nfsExportX/mr/jellyfin/deploy/values-production.yaml STRICT=1 scripts/validate.sh
                          # also renders the production values (before deploying)
```

Without `PROD_VALUES` the production render is skipped (CI). Every run checks the Application that
`kubernetes/apply.sh --print` generates (kubeconform + its `valuesObject` renders identically to `-f`)
and runs the real-value guard.

Requires `helm`, `kubeconform`, Python with PyYAML; optional `promtool`, `shellcheck`, `yamllint`.
CI runs the same script (`.github/workflows/validate.yml`) with pinned, checksum-verified tools.

## Documentation

[Architecture](docs/architecture.md) - [Installation](docs/installation.md) - [Operations](docs/operations.md) -
[Troubleshooting](docs/troubleshooting.md) - [Backup and recovery](docs/backup-recovery.md) -
[Hardware compatibility](docs/hardware-compatibility.md) - [Plugins and sources](docs/plugins-and-sources.md) -
[Decisions](docs/decisions.md) - [Phase log](docs/phase-log.md)
