#!/usr/bin/env bash
# CI guard: fail if real home-lab values appear in tracked files. The repository is public; real
# IPs, CIDRs, host names and NAS exports live only in the external values file kept on mr0 and in the
# Argo CD Application (README.md, "Where real values live"). Docs use placeholders (192.168.x.x,
# nasName.local, controlNode.local, /volumeUSBX/..., /nfsExportX/mr/...).
#
# Usage: scripts/check-no-real-values.sh [repo-root]
# The rules describe the shape of a value, so this file names none of the real ones. A name without
# such a shape cannot be found here. This script itself is excluded from the scan.
set -euo pipefail

ROOT="$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)"
SELF="scripts/check-no-real-values.sh"

PATTERNS=(
    '192\.168\.[0-9]+\.[0-9]+'           # any concrete 192.168.* address or CIDR (placeholders use x)
    'volumeUSB[0-9]'                     # NAS export: numbered Synology USB volume (placeholder /volumeUSBX)
    '/[s]rv/nfs[0-9]*(/|[^a-z0-9_-]|$)'  # NFS export directory of the backup share (placeholder /nfsExportX)
)
# Host names in the .local domain; the allowed ones are listed in the case statement below.
HOST_NAME='[a-z0-9_-]+(\.[a-z0-9_-]+)*\.local\b'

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
found=0
if grep -HnIiE "${args[@]}" -- "${scan[@]}"; then found=1; fi
while IFS= read -r hit; do   # FILE:LINE:NAME
    name="${hit##*:}"
    case "${name,,}" in
        nasname.local | controlnode.local) ;;    # placeholders
        cluster.local | *.cluster.local) ;;      # service names of any Kubernetes cluster
        *) printf '%s\n' "$hit"; found=1 ;;
    esac
done < <(grep -HnoIiE -e "$HOST_NAME" -- "${scan[@]}" || true)

if [ "$found" -ne 0 ]; then
    echo "FAIL: real home-lab values in tracked files (move them to the external values file)"
    exit 1
fi
echo "OK: no real home-lab values in tracked files"
