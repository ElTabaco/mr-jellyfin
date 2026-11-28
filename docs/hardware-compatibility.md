# Hardware compatibility report

Status: **Phase 4 measured (2026-11-11).** Hardware transcoding is configured only for codecs that
`vainfo` and real ffmpeg runs confirmed.

## Measured (Phase 0, 2026-11-10, read-only)

| Item | Value | Source |
|---|---|---|
| Node | mr2 (192.168.0.202), Ubuntu 24.04.5, kernel 7.0.0-42-generic | `kubectl get nodes -o wide` |
| CPU | AMD Ryzen 7 7840HS, 8 cores / 16 threads | `lscpu` |
| GPU | AMD Phoenix1 `[1002:15bf]` rev c2 (Radeon 780M, RDNA3) at `c5:00.0` | `lspci -nn` |
| Driver | `amdgpu` loaded | `lsmod` |
| Video engine | VCN 4.0 (`vcn_v4_0_0`), firmware "ENC: 1.19 DEC: 7", VCN fw `0x07113000` | `dmesg`, `amdgpu_firmware_info` |
| Devices | `/dev/dri/card0` root:video (44), `/dev/dri/renderD128` root:render (992), `/dev/kfd` root:render | `ls -l /dev/dri /dev/kfd` |
| Memory | UMA carve-out 512 MiB (`mem_info_vram_total`), GTT 16 GiB | sysfs |
| Load | `gpu_busy_percent` 0; no pod uses `/dev/dri`; no privileged pods; no device plugin; no CDI | sysfs, pod specs |
| cgroup | v2 | `stat -fc %T /sys/fs/cgroup` |
| Host tools | no `vainfo`, no `ffmpeg` on the host (not installed by design) | `command -v` |
| mr0 GPU | Intel Haswell HD 4600 `[8086:0412]` — not used | `lspci` |

## Measured (Phase 4, 2026-11-11)

Test: temporary namespace `mr-do-jellyfin-gputest` on mr2, pod with the production Jellyfin image
(jellyfin-ffmpeg 8.1.3, Mesa 26.0.8 radeonsi), uid 1000, supplemental group 992, no privileged mode,
`/dev/dri/renderD128` from the device plugin (`devic.es/dri-render: 1`). Sources generated in the pod
with software encoders (testsrc2 pattern; real content can compress differently). Scripts and logs:
Hermes scratch `gputest/`. Namespace removed after the test.

### vainfo (verbatim)

```text
vainfo: Driver version: Mesa Gallium driver 26.0.8 for AMD Radeon 780M Graphics (radeonsi, phoenix, ACO, DRM 3.64, 7.0.0-42-generic)
VAProfileH264ConstrainedBaseline: VAEntrypointVLD / VAEntrypointEncSlice
VAProfileH264Main               : VAEntrypointVLD / VAEntrypointEncSlice
VAProfileH264High               : VAEntrypointVLD / VAEntrypointEncSlice
VAProfileHEVCMain               : VAEntrypointVLD / VAEntrypointEncSlice
VAProfileHEVCMain10             : VAEntrypointVLD / VAEntrypointEncSlice
VAProfileJPEGBaseline           : VAEntrypointVLD
VAProfileVP9Profile0            : VAEntrypointVLD
VAProfileVP9Profile2            : VAEntrypointVLD
VAProfileAV1Profile0            : VAEntrypointVLD / VAEntrypointEncSlice
VAProfileNone                   : VAEntrypointVideoProc
```

### Codec matrix

| Codec | HW decode | HW encode | Evidence |
|---|---|---|---|
| H.264 8-bit | yes | yes (`h264_vaapi`) | vainfo + ffmpeg |
| HEVC 8-bit | yes | yes (`hevc_vaapi`) | vainfo + ffmpeg |
| HEVC 10-bit (Main10) | yes | yes (`hevc_vaapi -profile:v main10`) | vainfo + ffmpeg |
| VP9 profile 0 | yes | no | vainfo + ffmpeg |
| VP9 profile 2 (10-bit) | vainfo only | no | not run |
| AV1 8/10-bit (Profile0) | yes | yes (`av1_vaapi`) | vainfo + ffmpeg (8-bit; 10-bit encode 2026-11-28) |
| MPEG-2 | **no** | no | not in vainfo; ffmpeg fell back to software (6.5 CPU cores) |
| VC-1, VP8 | **no** | no | not in vainfo |
| HDR10 -> SDR tone mapping | **yes** (Vulkan/libplacebo) | - | real HDR10 file, see below |

### Performance (single run each, `-benchmark`, CPU = (utime+stime)/rtime)

| Test | fps | CPU cores | `gpu_busy_percent` |
|---|---|---|---|
| decode H.264 1080p | 1268 | 0.39 | 0 % |
| decode HEVC 8-bit 1080p | 962 | 0.33 | <=1 % |
| decode HEVC 10-bit 2160p | 258 | 0.23 | <=1 % |
| decode AV1 1080p | 1089 | 0.25 | <=1 % |
| decode VP9 1080p | ~930 (300 frames in 0.32 s) | 0.3 | - |
| software decode HEVC 10-bit 2160p (reference) | 214 | 7.54 | - |
| H.264 1080p -> `h264_vaapi` 720p 3 Mbit/s | 490 | 0.27 | avg 8 %, max 12 % |
| H.264 1080p -> `hevc_vaapi` 1080p 4 Mbit/s | 437 | 0.24 | max 12 % |
| H.264 1080p -> `av1_vaapi` 1080p 3 Mbit/s | 453 | 0.24 | <=1 % |
| HEVC 10-bit 2160p -> `h264_vaapi` 1080p 8 Mbit/s | 156 | 0.26 | avg 13 %, max 18 % |
| HEVC 10-bit 2160p -> `hevc_vaapi` Main10 2160p | 109 | 0.15 | max 19 % |
| AV1 1080p -> `h264_vaapi` 720p | 462 | 0.23 | max 7 % |
| VP9 1080p -> `h264_vaapi` 720p | ~420 | 0.3 | - |
| software H.264 1080p -> `libx264` 720p veryfast (reference) | 465 | **7.87** | - |

Parallel: 4 x (H.264 1080p -> H.264 720p, 1800 frames each) + 1 x (HEVC 10-bit 2160p -> H.264
1080p, 900 frames) finished in 20.6 s wall, all exit 0: every 30 fps stream ran at about 2.9x
realtime while 5 ran at once (>= 87 fps per 1080p stream). This is an ffmpeg throughput result, not
a Jellyfin client test; the four-viewer test is Phase 6.

`gpu_busy_percent` reports the graphics engine, not the VCN video engine, so it under-reports video
load (AV1 encode shows 0-1 %). VCN utilisation needs per-process `drm-engine-*` counters
(`/proc/<pid>/fdinfo`) - Phase 6 monitoring.

### Tone mapping (HDR10 -> SDR)

Re-test 2026-11-11 with real HDR10 content: **works**.

- Test file: "Sol Levante" (Netflix Open Content, CC BY 4.0), HDR10 ProRes master converted to
  HEVC Main10 3840x2160 24 fps 25 Mbit/s, BT.2020 / SMPTE ST 2084 (PQ). Jellyfin detects
  `VideoRange=HDR`, `VideoRangeType=HDR10`. In the library: `movies/Sol Levante (2020)/`.
- Jellyfin pipeline on AMD: VA-API decode -> `hwmap=derive_device=drm` -> `libplacebo`
  (`tonemapping=bt.2390`, to BT.709) on Vulkan (RADV) -> `hwmap` back to VA-API -> `scale_vaapi` ->
  `h264_vaapi`. Everything on the GPU.
- 4K HDR10 -> 1080p SDR H.264 8 Mbit/s: 166 fps = 6.8x realtime, first segment 1.28 s, 0 errors
  (without tone mapping: 171 fps, so tone mapping costs ~3 %).
- Visual check (same frame, ~60 s): without tone mapping the SDR output is washed out (grey blacks,
  low contrast, pale colours); with tone mapping blacks, contrast and saturation are correct.
- The Phase 4 failures (`VK_ERROR_INVALID_DRM_FORMAT_MODIFIER_PLANE_LAYOUT_EXT`; `tonemap_vaapi`
  "Failed to configure output pad") came from a generated test file without complete HDR colour
  tags, not from the hardware.
- Dolby Vision profile 5 (no HDR10 base layer) is not tested (no content).

## Jellyfin settings (applied by `scripts/configure-transcoding.py`)

| Setting | Value | Reason |
|---|---|---|
| Hardware acceleration | VA-API, `/dev/dri/renderD128` | verified above |
| Hardware decoding | H.264, HEVC, VP9, AV1; 10-bit HEVC + VP9 on | verified above; MPEG-2/VC-1/VP8 decode in software |
| Hardware encoding | on | verified |
| Allow HEVC / AV1 encoding | **on** (2026-11-28) | encode verified in the Jellyfin pod ([encoder check](#encoder-check-2026-11-28)); Jellyfin uses HEVC/AV1 output only for clients that declare the codec, all others get H.264 |
| Tone mapping | **on** (bt.2390, Vulkan/libplacebo) | verified with real HDR10 content (2026-11-11) |
| Segment deletion | on, keep 720 s (Phase 7) | `/transcode` emptyDir limit 30Gi; exceeding it evicts the pod |
| Throttling | on, 180 s ahead (Phase 7) | software-decoded sources no longer run at the 6-core limit until the end of the file; measured: pause at ~330 s ahead, pod CPU ~0.02 cores |
| Trickplay hardware acceleration (`TrickplayOptions.EnableHwAcceleration`) | **on** (2026-11-28) | thumbnails decoded and scaled with VA-API |
| Trickplay hardware encoding (`TrickplayOptions.EnableHwEncoding`) | off | no VA-API JPEG encoder on radeonsi ([encoder check](#encoder-check-2026-11-28)) |

Rollback of HEVC/AV1 encoding (for example if a client shows artefacts or fails to play HEVC/AV1
transcodes): run `scripts/configure-transcoding.py --no-hevc-av1-encoding` (add `--dry-run` first to
see the diff). It sets `AllowHevcEncoding` and `AllowAv1Encoding` to `false` and leaves every other
setting as verified; all clients then get H.264. A later run without the flag turns both on again.
Same switch in the web UI: Dashboard -> Playback -> Transcoding, "Allow encoding in HEVC format" /
"Allow encoding in AV1 format".

## Verified in Jellyfin (2026-11-11, after `gpu.enabled: true`)

- Pod: uid 1000, groups 1000 + 992, `privileged: false`, `allowPrivilegeEscalation: false`, all
  capabilities dropped, limit `devic.es/dri-render: 1`; `/dev/dri` contains only `renderD128`.
  vainfo in the Jellyfin container: same 17 lines as above.
- `scripts/configure-transcoding.py`: applied 2 settings (`HardwareAccelerationType` none -> vaapi,
  `HardwareDecodingCodecs` [h264, vc1] -> [h264, hevc, vp9, av1]); second run: no change.
- Forced transcodes through the Jellyfin API (H.264, 960 px, 1.5 Mbit/s), from the `FFmpeg.Transcode-*`
  logs:

| Source (library) | Pipeline | Speed | Pod CPU while encoding | ffmpeg errors |
|---|---|---|---|---|
| H.264 1280x720 | `-hwaccel vaapi` -> `scale_vaapi` -> `h264_vaapi` | 817 fps, 31.6x | 0.36 cores | 0 |
| VP8 1920x1080 | software decode -> `h264_vaapi` | 723 fps, 28x | **6.0 cores (the pod limit)** | 0 |

CPU is measured from the pod cgroup (`cpu.stat`) over 12 s while ffmpeg encodes ahead at full speed
(throttling off); idle pod: 0.01 cores. At realtime playback the cost is a fraction of this, but a
VP8 (or MPEG-2/VC-1) transcode runs at the 6-core limit until it has encoded ahead. Phase 6 measures
this with real clients and decides on transcode throttling.

## Capacity (Phase 6 load test, 2026-11-11)

**Measured: four simultaneous viewers - one 4K Direct Play, one 1080p Direct Play, two 1080p ->
720p hardware transcodes - for 300 s with 0 stalls and 0 ffmpeg errors.** This is the maximum
tested so far; higher counts were not tested.

Conditions (exactly what was measured, raw result: [loadtest-2026-11-11.json](loadtest-2026-11-11.json)):

- Synthetic clients (`scripts/loadtest/loadtest.py`) on one LAN host (the Hermes host), not real TV
  apps: no client decoding, no Wi-Fi. Each viewer had its own DeviceId and kept a 30 s buffer like a
  player; a stall = playback position overtaking the buffer.
- Media: synthetic test pattern + noise, encoded with VA-API CBR (`scripts/loadtest/gen-media.sh`),
  10 min each: 4K HEVC Main10 25.2 Mbit/s (mkv), 3 x 1080p25 H.264 High 8.2 Mbit/s (mp4), on the
  NAS (NFS) in a temporary library (removed after the test).
- Transcodes: H.264 720p 3 Mbit/s over HLS (forced by bitrate), Jellyfin pipeline
  `-hwaccel vaapi` -> `scale_vaapi` -> `h264_vaapi`, transcode throttling off (default).
- Server samples every 2 s inside the pod (`scripts/loadtest/sampler.sh`: cgroup CPU, amdgpu
  `fdinfo` engine counters of the ffmpeg processes) + Prometheus (node CPU, pod network).

| Viewer | Startup (request -> playable) | Stalls | Delivered |
|---|---|---|---|
| 4K Direct Play (25.2 Mbit/s source) | 0.6 s | 0 | 27.6 Mbit/s avg |
| 1080p Direct Play (8.2 Mbit/s) | 0.45 s | 0 | 9.0 Mbit/s avg |
| 1080p -> 720p transcode #1 | 1.04 s (first segment 0.82 s, later max 0.33 s) | 0 | 3.5 Mbit/s |
| 1080p -> 720p transcode #2 | 1.39 s (first segment 1.22 s, later max 0.49 s) | 0 | 3.5 Mbit/s |

| Server metric (test window) | avg | p95 | max |
|---|---|---|---|
| Jellyfin pod CPU (cores) | 0.16 | 0.62 | 0.86 |
| mr2 node CPU (cores of 16) | 0.31 | 0.70 | 0.71 |
| Jellyfin container memory, working set | - | - | 661 MiB |
| mr2 node memory, working set | 2.7 GiB | 2.9 GiB | 2.9 GiB |
| Pod network out | 39.9 Mbit/s | 41.2 Mbit/s | 55.4 Mbit/s |
| VCN video engine (`drm-engine-enc`, sum of both ffmpeg) while encoding | 0.99 | 1.00 | 1.00 |
| Shader engine (`drm-engine-compute`, scaling) while encoding | 0.13 | 0.13 | 0.13 |
| `gpu_busy_percent` (graphics only) | 2.5 % | 13 % | 13 % |

Each transcode ran at 10x realtime (255 fps, 1080p -> 720p) with both at once, so ffmpeg finished
the 10-minute files in about a minute and then stopped; the VCN engine was saturated only during
that encode-ahead burst. Implication (estimate, not measured): two concurrent 1080p transcodes use
about 20 % of the VCN capacity at realtime speed; the 1 GbE links (NAS -> mr2, mr2 -> clients) and
Wi-Fi of the clients are the more likely limits for many 4K Direct Play streams (25 Mbit/s each).

Known gaps of this test: no real client devices (owner test on browser/Android TV passed in Phase 3),
no HDR/tone mapping, no software-decoded sources (VP8/MPEG-2/VC-1 use up to 6 CPU cores, Phase 4),
playback progress reports from the synthetic clients returned HTTP 400 (start/stop worked; streaming
unaffected). Cause, found later: the clients authenticate with the server API key (no user), and the
Playback Reporting plugin 19.0 indexes `e.Users[0]` in its progress handler; the tool no longer sends
progress reports. Real clients log in as a user and are not affected (verified in the server log).

## Encoder check (2026-11-28)

Run read-only in the running Jellyfin container (`kubectl exec`, jellyfin-ffmpeg, output to
`-f null`, nothing written). vainfo: Mesa Gallium 26.0.8, radeonsi, phoenix; encode entrypoints
(`VAEntrypointEncSlice`) for H.264 Constrained Baseline/Main/High, HEVC Main, HEVC Main10 and AV1
Profile0. JPEG Baseline has only `VAEntrypointVLD` (decode).

| Test (testsrc2 1920x1080, 5 s, `hwupload`) | Result |
|---|---|
| `h264_vaapi` | OK, 0 errors |
| `hevc_vaapi` 8-bit / Main10 (`p010le`) | OK / OK |
| `av1_vaapi` 8-bit / 10-bit (`p010le`) | OK / OK |
| `mjpeg_vaapi` (trickplay hardware encoding) | **fails**: `No usable encoding entrypoint found for profile VAProfileJPEGBaseline` |
| VA-API decode -> `scale_vaapi` 320 px -> `hwdownload` -> software `mjpeg` (trickplay with hardware acceleration) | OK |

AV1 encoding is therefore supported by this GPU (VCN 4.0) and enabled. Jellyfin 12.4 picks
`mjpeg_vaapi` for trickplay only with the Intel iHD driver (`EncodingHelper.GetMjpegEncoder`), so
`EnableHwEncoding` would have no effect here and stays off.

## Resources review (2026-11-28)

Jellyfin container, measured from its cgroup (v2) over the pod lifetime (started 2026-11-11 21:35 UTC,
about 16.9 days) plus the Phase 4/6 measurements above:

| Metric | Value |
|---|---|
| CPU used over the lifetime | 13 343 CPU-seconds = **0.009 cores average** |
| CPU throttling at the 6-core limit | 371 of 3 876 801 periods (0.01 %), 60 s in total (the software-decode tests) |
| CPU peak, four viewers incl. two hardware transcodes (Phase 6) | 0.62 cores p95, **0.86 cores max** |
| CPU peak, software-decoded source (VP8 -> `h264_vaapi`, Phase 4) | **6.0 cores = the limit** (encode-ahead; throttling now caps it) |
| Memory now (`kubectl top` / anon) | 651 MiB / 240 MiB |
| Memory working set, four viewers (Phase 6) | **661 MiB max** |
| `memory.peak` | 8 GiB = the limit, almost all page cache (inactive file 7.07 GiB); 39 111 reclaims at the limit, **0 OOM kills** |

Decision: **kept** at 1 CPU / 2Gi request, 6 CPU / 8Gi limit.

- CPU request 1 core covers the measured four-viewer peak (0.86), so a normal evening keeps its CPU
  share when mr2 is busy.
- CPU limit 6 stays: a software-decoded transcode uses it fully while it encodes ahead; lowering it
  would slow those transcodes down.
- Memory: the working set peak measured so far is 661 MiB, but HDR tone mapping (Vulkan) and
  software-decoded transcodes were not part of that measurement, and the 7-day Prometheus
  working-set peak was not queried. A lower request would gain nothing (mr2 has 14 % of its memory
  requested) and would make the pod an earlier eviction candidate. The 8Gi limit holds page cache of
  the media reads; anon memory stays far below it.
