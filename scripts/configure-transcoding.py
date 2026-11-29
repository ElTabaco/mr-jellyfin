#!/usr/bin/env python3
"""Apply the verified AMD VA-API transcoding and trickplay settings to Jellyfin (idempotent).

The values come from the measurements in docs/hardware-compatibility.md. Only codecs that vainfo
AND real ffmpeg runs confirmed on the Radeon 780M are enabled for hardware decoding/encoding.
Encoding options: /System/Configuration/encoding. Trickplay options: TrickplayOptions in
/System/Configuration (server configuration). Each is read in full, updated and re-read.

Usage (from a LAN host; key never on argv):
    JELLYFIN_URL=http://<LB IP>:8096 JELLYFIN_API_KEY=... scripts/configure-transcoding.py [--dry-run]
    (--url <URL> instead of JELLYFIN_URL; one of the two is required, there is no default)
    or: scripts/configure-transcoding.py < keyfile   (key read from stdin when the env var is unset)
Rollback of HEVC/AV1 output: add --no-hevc-av1-encoding (sets AllowHevcEncoding and
AllowAv1Encoding to false; a later run without the flag turns them on again).
"""
import argparse
import json
import os
import sys
import urllib.request

SETTINGS = {
    "HardwareAccelerationType": "vaapi",
    "VaapiDevice": "/dev/dri/renderD128",
    # Verified hardware decode: H.264, HEVC 8/10-bit, VP9 (profile 0/2), AV1.
    # NOT supported by VCN 4.0 / radeonsi: MPEG-2, VC-1, VP8 -> software decode.
    "HardwareDecodingCodecs": ["h264", "hevc", "vp9", "av1"],
    "EnableDecodingColorDepth10Hevc": True,
    "EnableDecodingColorDepth10Vp9": True,
    "EnableDecodingColorDepth10HevcRext": False,
    "EnableDecodingColorDepth12HevcRext": False,
    "PreferSystemNativeHwDecoder": True,
    "EnableHardwareEncoding": True,
    # vainfo lists VAEntrypointEncSlice for H.264, HEVC Main/Main10 and AV1 Profile0, and
    # h264_vaapi / hevc_vaapi (8+10 bit) / av1_vaapi (8+10 bit) encodes ran without errors in the
    # Jellyfin pod (2026-11-28). Jellyfin only picks HEVC/AV1 output for clients whose device
    # profile declares that codec; all others keep getting H.264.
    "AllowHevcEncoding": True,
    "AllowAv1Encoding": True,
    # HDR10 -> SDR tone mapping (Vulkan/libplacebo, bt.2390): verified with a real HDR10 file
    # (Sol Levante, 4K HEVC Main10 PQ/BT.2020) 2026-11-11: 6.8x realtime to 1080p, 0 errors, visually
    # correct. The Phase 4 failure came from a generated file without full HDR tags. VPP (Intel) off.
    "EnableTonemapping": True,
    "EnableVppTonemapping": False,
    # Phase 7: /transcode is an emptyDir with a 30Gi limit (exceeding it evicts the pod). Delete
    # segments the client already fetched (kept 720 s for seeking back) and pause ffmpeg once it is
    # 180 s ahead, so software-decoded sources (VP8/MPEG-2/VC-1, up to 6 cores) do not run flat out.
    "EnableSegmentDeletion": True,
    "SegmentKeepSeconds": 720,
    "EnableThrottling": True,
    "ThrottleDelaySeconds": 180,
}

# Trickplay (seek preview thumbnails). EnableHwAcceleration: decode + scale on the GPU (VA-API),
# verified 2026-11-28 (VA-API decode -> scale_vaapi -> software mjpeg, 0 errors).
# EnableHwEncoding stays off: the radeonsi driver has no JPEG encode entrypoint (vainfo lists
# VAProfileJPEGBaseline only as VLD; mjpeg_vaapi fails "No usable encoding entrypoint") and Jellyfin
# uses mjpeg_vaapi only on the Intel iHD driver anyway (EncodingHelper.GetMjpegEncoder).
TRICKPLAY = {
    "EnableHwAcceleration": True,
    "EnableHwEncoding": False,
}

# The GET must return a full EncodingOptions object before anything is written: Jellyfin replaces
# the whole object on POST, so a partial body would reset every other encoding setting.
REQUIRED_ENCODING_KEYS = ("HardwareAccelerationType", "HardwareDecodingCodecs",
                          "EnableHardwareEncoding", "EncodingThreadCount")
# Compared as sets (order does not matter to Jellyfin); written in the order given in SETTINGS.
SET_VALUED = {"HardwareDecodingCodecs"}


def differs(key, current, wanted):
    if key in SET_VALUED and isinstance(current, list):
        return set(current) != set(wanted)
    return current != wanted


def check_encoding(enc):
    """Return an error message if enc is not a complete EncodingOptions object, else None."""
    if not isinstance(enc, dict) or not enc:
        return "GET /System/Configuration/encoding returned no object; nothing written"
    missing = [k for k in REQUIRED_ENCODING_KEYS if k not in enc]
    if missing:
        return f"encoding configuration incomplete (missing {missing}); nothing written"
    return None


def main():
    ap = argparse.ArgumentParser(
        description="Apply the verified AMD VA-API transcoding and trickplay settings.")
    ap.add_argument("--url", default=os.environ.get("JELLYFIN_URL", ""),
                    help="Jellyfin base URL (default: $JELLYFIN_URL; required)")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--no-hevc-av1-encoding", action="store_true",
                    help="rollback: set AllowHevcEncoding and AllowAv1Encoding to false")
    args = ap.parse_args()
    if not args.url:
        sys.exit("JELLYFIN_URL is not set: export JELLYFIN_URL=http://<LB IP>:8096 or pass --url")
    args.url = args.url.rstrip("/")
    settings = dict(SETTINGS)
    if args.no_hevc_av1_encoding:
        settings["AllowHevcEncoding"] = settings["AllowAv1Encoding"] = False
    key = os.environ.get("JELLYFIN_API_KEY") or sys.stdin.readline().strip()
    if not key:
        sys.exit("JELLYFIN_API_KEY not set and nothing on stdin")
    headers = {"Authorization": f'MediaBrowser Token="{key}"', "Content-Type": "application/json"}

    def call(method, path, body=None):
        req = urllib.request.Request(args.url + path, method=method, headers=headers,
                                     data=json.dumps(body).encode() if body is not None else None)
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return json.loads(raw) if raw else None

    enc = call("GET", "/System/Configuration/encoding")
    err = check_encoding(enc)
    if err:
        sys.exit(err)
    enc_changes = {k: (enc.get(k), v) for k, v in settings.items() if differs(k, enc.get(k), v)}
    for k, (old, new) in enc_changes.items():
        print(f"encoding.{k}: {old!r} -> {new!r}")
    srv = call("GET", "/System/Configuration")
    trick = srv.get("TrickplayOptions") if isinstance(srv, dict) else None
    if not isinstance(trick, dict) or not trick:
        # Never POST a partial object: Jellyfin would reset the missing trickplay keys to defaults.
        sys.exit("TrickplayOptions missing in /System/Configuration; nothing written")
    trick_changes = {k: (trick.get(k), v) for k, v in TRICKPLAY.items() if trick.get(k) != v}
    for k, (old, new) in trick_changes.items():
        print(f"TrickplayOptions.{k}: {old!r} -> {new!r}")
    pending = len(enc_changes) + len(trick_changes)
    if not pending:
        print("encoding and trickplay settings already as verified")
        return
    if args.dry_run:
        print(f"dry run, {pending} change(s) not written")
        return
    if enc_changes:
        enc.update(settings)
        call("POST", "/System/Configuration/encoding", enc)
    if trick_changes:
        trick.update(TRICKPLAY)
        srv["TrickplayOptions"] = trick
        call("POST", "/System/Configuration", srv)
    after_enc = call("GET", "/System/Configuration/encoding") or {}
    after_trick = (call("GET", "/System/Configuration") or {}).get("TrickplayOptions") or {}
    bad = [k for k, v in settings.items() if differs(k, after_enc.get(k), v)]
    bad += [f"TrickplayOptions.{k}" for k, v in TRICKPLAY.items() if after_trick.get(k) != v]
    if bad:
        sys.exit(f"not applied: {bad}")
    print(f"applied {pending} setting(s)")


if __name__ == "__main__":
    main()
