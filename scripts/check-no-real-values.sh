#!/usr/bin/env bash
# CI guard: fail if real home-lab values appear in tracked files. The repository is public; real
# IPs, CIDRs, NAS host names and exports live only in the external values file kept on mr0 and in the
# Argo CD Application (README.md, "Where real values live"). Docs use placeholders (192.168.x.x,
# nasName.local, /volumeUSBX/..., /nfsExportX/mr/...).
#
# Usage: scripts/check-no-real-values.sh [repo-root]
# The word patterns use a character class (r[i]... ) so this file does not contain the strings
# it looks for. This script itself is excluded from the scan.
set -euo pipefail

ROOT="$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)"
SELF="scripts/check-no-real-values.sh"

PATTERNS=(
    '192\.168\.[0-9]+\.[0-9]+'   # any concrete 192.168.* address or CIDR (placeholders use x)
    'r[i]emerk'                  # NAS host name
    'volume[U]SB1'               # NAS export (Synology USB volume)
    'mr0[.]local'                # NFS server name of the backup share
    '/[s]rv/nfs[0-9]*(/|[^a-z0-9_-]|$)'  # NFS export directory of the backup share (placeholder /nfsExportX)
)

cd "$ROOT"
if git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    mapfile -d '' files < <(git ls-files -z)
else
    mapfile -d '' files < <(find . -type f -not -path './.git/*' -printf '%P\0')
fi

scan=()
for f in "${files[@]}"; do
    [ "$f" = "$SELF" ] && continue
    [ -f "$f" ] && scan+=("$f")
done

args=()
for p in "${PATTERNS[@]}"; do args+=(-e "$p"); done

echo "==> Scanning ${#scan[@]} tracked files for real home-lab values..."
if grep -nIiE "${args[@]}" -- "${scan[@]}"; then
    echo "FAIL: real home-lab values in tracked files (move them to the external values file)"
    exit 1
fi
echo "OK: no real home-lab values in tracked files"
