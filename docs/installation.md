# Installation

Run cluster commands on mr0 (the only host with a working kubeconfig). Host changes need the
owner's approval per phase ([phase-log.md](phase-log.md)). Addresses, host names and the NFS export
directory `/nfsExportX/mr` below are placeholders: replace them in every command. The real values
live only in the external values file kept on mr0 (step 4).

## 1. NAS (Phase 2, done 2026-11-10)

Synology NAS `nasName` (<nas-ip>, DHCP), DSM 7.3.2. Library on the USB SSD
(500 GB, ext4), DSM share `usbmedia` = `/volumeUSBX/usbshare`:

```text
/volumeUSBX/usbshare/media/
  movies/          series/          documentaries/     home-videos/     music/     games/ (not a library)
  series/<Series Name (year)>/Season 01/<Series Name (year)> S01E01.mp4
```

- NFS service on, NFSv4 on, minor version 1 (4.2 is not offered by DSM 7.3).
- NFS permissions of share `usbmedia` (DSM: Control Panel > Shared Folder > usbmedia > NFS Permissions),
  set through the DSM WebAPI `SYNO.Core.FileServ.NFS.SharePrivilege` (same as the UI):
  `<mr2-ip>` and `<mr0-ip>`, read-only, "Map root to guest", privileged ports only,
  async, cross-mount. Resulting export:
  `/volumeUSBX/usbshare <mr2-ip>(ro,root_squash,secure,...) <mr0-ip>(ro,root_squash,secure,...)`.
- Files are owned by uid 1026 (nasUser) with mode 777/755 dirs: readable by the Jellyfin uid 1000.
- Recommended: DHCP reservation for <nas-ip> on the router. The chart uses the name
  `nasName.local` (router DNS), which follows the DHCP lease.

Check from mr2 (read-only test mount, removed afterwards):

```console
sudo mount -t nfs -o nfsvers=4.1,ro nasName.local:/volumeUSBX/usbshare/media /mnt/jf-test
ls /mnt/jf-test && sudo umount /mnt/jf-test
```

Adding media: copy files into the library folders on the NAS (SMB/File Station), using the
Jellyfin naming above; Jellyfin picks them up with its library scan.

## 2. Node directories on mr2 (Phase 2)

```console
sudo install -d -o 1000 -g 1000 -m 0750 /var/lib/mr-jellyfin /var/lib/mr-jellyfin/config /var/lib/mr-jellyfin/cache
```

## 3. Backup directory on mr0 (Phase 2)

```console
sudo install -d -m 0775 /nfsExportX/mr/jellyfin /nfsExportX/mr/jellyfin/backup
```

The mr0 export squashes all clients to UID 0 (`all_squash,anonuid=0`), so the backup job can write.

## 4. External values file (kept on mr0)

The environment values are not in Git ([README: Where real values live](../README.md#where-real-values-live)).
Create the file once on mr0, as user `mr`, from the template in the README (replace every placeholder):

```console
install -d -m 0750 /nfsExportX/mr/jellyfin/deploy
install -m 0640 /dev/null /nfsExportX/mr/jellyfin/deploy/values-production.yaml
${EDITOR:-vi} /nfsExportX/mr/jellyfin/deploy/values-production.yaml
```

- Plain YAML maps, comments allowed; no `---`, no tabs. Keys marked **external** in the README's
  Helm values table; `kubernetes/apply.sh` names any missing or empty key.
- The directory is inside `/nfsExportX/mr/jellyfin`, so mr0's monthly `backup.timer` archives it
  ([backup-recovery.md](backup-recovery.md#external-values-file)). The backup CronJob only touches
  `jellyfin/backup/`.

## 5. Validate

From a host with `helm`, `kubeconform` and PyYAML and a copy of the values file:

```console
PROD_VALUES=/path/to/values-production.yaml STRICT=1 scripts/validate.sh
```

Must pass: production values render (no `PENDING` values left), and `apply.sh --print` with them
passes the schema and valuesObject checks.

## 6. Deploy (Phase 3)

On mr0:

```console
git clone https://github.com/ElTabaco/mr-jellyfin.git && cd mr-jellyfin
export VALUES_FILE=/nfsExportX/mr/jellyfin/deploy/values-production.yaml   # required, no default
kubernetes/apply.sh --print   # check the generated Application (valuesObject = the values file)
kubernetes/apply.sh --diff    # changes against the live Application (first install: all new)
kubernetes/apply.sh           # server-side dry run, then apply
kubectl -n mr-do-jellyfin get pods -w
JELLYFIN_URL=http://192.168.x.x:8096 scripts/healthcheck.sh   # from a LAN host (not mr0/mr2)
```

`VALUES_FILE` is required (no default): `apply.sh` stops before anything runs when it is unset.
Never `kubectl apply -f kubernetes/application.yaml` directly (no values -> ComparisonError until
`apply.sh` runs again). Change a value later: edit the file on mr0, then, with `VALUES_FILE` set,
`kubernetes/apply.sh --diff` and `kubernetes/apply.sh`.

Then in the browser `http://192.168.x.x:8096`: run the setup wizard, create the admin account
(strong password, stored in the password manager), create libraries
`/media/movies` (Movies), `/media/series` (Shows), `/media/documentaries`, `/media/home-videos`.

After setup: create the API key Secret ([operations.md](operations.md#api-key-secret)).

## 7. GPU (Phase 4)

```console
export VALUES_FILE=/nfsExportX/mr/jellyfin/deploy/values-production.yaml   # as in step 6
kubernetes/apply.sh --gpu
kubectl get node mr2 -o jsonpath='{.status.allocatable}'   # devic.es/dri-render: "1"
```

`gpu.enabled: true` is the default in `values.yaml` (set in Phase 4). Verify inside the pod:

```console
kubectl -n mr-do-jellyfin exec deploy/mr-do-jellyfin -- /usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128
```

Then apply the verified Jellyfin transcoding settings (VA-API, hardware decode H.264/HEVC/VP9/AV1,
hardware encoding, no tone mapping) from a LAN host, key from stdin (`JELLYFIN_URL` is required,
there is no default address):

```console
python3 /opt/data/bin/hermes_secrets.py get JELLYFIN_API_KEY | JELLYFIN_URL=http://192.168.x.x:8096 scripts/configure-transcoding.py
```

Results and the codec matrix: [hardware-compatibility.md](hardware-compatibility.md).

Configure Dashboard > Playback > Transcoding with the verified codecs only
([hardware-compatibility.md](hardware-compatibility.md)).

## 8. Plugins (Phase 5)

Plugins come only from the official repository (`https://repo.jellyfin.org/files/plugin/manifest.json`,
checked for a 12.x `targetAbi`); install in Dashboard > Plugins > Catalog or through the API, then
restart the pod (`kubectl -n mr-do-jellyfin delete pod -l app=mr-do-jellyfin`). Plugin files live in
`/config/plugins` (persistent, included in the backup). Installed: Playback Reporting 19.0.0.0.
