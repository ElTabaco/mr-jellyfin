#!/bin/bash
# Register / update the mr-do-jellyfin Argo CD Application. Argo CD then reconciles the Helm chart
# in kubernetes/chart from Git (values.yaml). The environment values (IPs, CIDRs, node names, NAS
# host + exports, published URL) are NOT in Git: this script reads them from VALUES_FILE and embeds
# them as spec.source.helm.valuesObject. Run on mr0 (kubectl host); the script self-locates.
#
#   kubernetes/apply.sh            kubectl apply --dry-run=server, then kubectl apply
#   kubernetes/apply.sh --print    print the generated manifest(s), no cluster access
#   kubernetes/apply.sh --diff     kubectl diff against the live object(s), changes nothing
#   --gpu                          also the GPU device plugin Application (Phase 4), any mode
#
# Env:   VALUES_FILE  REQUIRED, no default: the external values file (README "Where real values live")
# Needs: bash, awk, sed, grep, kubectl (not for --print). No yq / PyYAML needed.
#
# VALUES_FILE rules: plain YAML block maps (comments allowed), no "---"/"..." document markers,
# no tabs, every top-level line is "key:". The REQUIRED_KEYS below must be set and non-empty.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VALUES_FILE="${VALUES_FILE:-}"
APP_TEMPLATE="$SCRIPT_DIR/application.yaml"
GPU_APP="$SCRIPT_DIR/platform/gpu-device-plugin/application.yaml"
MARKER='@@VALUES_OBJECT@@'

# Keys that must come from VALUES_FILE (dotted paths). Without them the chart either fails
# (node, NAS) or silently deploys something else (auto-assigned IP, NetworkPolicy without LAN).
REQUIRED_KEYS=(
    publishedServerUrl
    nodeSelector
    service.loadBalancerIP
    service.loadBalancerSourceRanges
    networkPolicy.lanCidrs
    persistence.config.node
    persistence.cache.node
    persistence.media.server
    persistence.media.path
    persistence.backup.server
    persistence.backup.path
)

usage() {
    sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 2
}
die() {
    echo "apply.sh: $*" >&2
    exit 1
}

MODE="apply"
GPU=0
for arg in "$@"; do
    case "$arg" in
        --print) MODE="print" ;;
        --diff) MODE="diff" ;;
        --gpu) GPU=1 ;;
        -h | --help) usage ;;
        *)
            echo "apply.sh: unknown argument: $arg" >&2
            usage
            ;;
    esac
done

# ── Validate VALUES_FILE ──
[ -n "$VALUES_FILE" ] || die "VALUES_FILE is required (no default; the file lives outside the repository - README \"Where real values live\")"
[ -f "$VALUES_FILE" ] || die "VALUES_FILE not found: $VALUES_FILE"
[ -s "$VALUES_FILE" ] || die "VALUES_FILE is empty: $VALUES_FILE"
VALUES="$(sed 's/\r$//' "$VALUES_FILE")"
content="$(printf '%s\n' "$VALUES" | grep -Ev '^[[:space:]]*(#|$)' || true)"
[ -n "$content" ] || die "VALUES_FILE has no values (only comments/blank lines): $VALUES_FILE"
if printf '%s\n' "$VALUES" | grep -nE '^(---|\.\.\.)([[:space:]]|$)' >&2; then
    die "VALUES_FILE must be a single YAML map: remove the document marker(s) above"
fi
if printf '%s\n' "$VALUES" | grep -n "$(printf '\t')" >&2; then
    die "VALUES_FILE contains tab characters (YAML indentation must be spaces)"
fi
if printf '%s\n' "$content" | grep -Ev '^( |-( |$)|[A-Za-z0-9_."'"'"'/-]+:( |$))' >&2; then
    die "VALUES_FILE: every top-level line must be a 'key:' map entry (offending lines above)"
fi
first_line="${content%%$'\n'*}"
printf '%s\n' "$first_line" | grep -qE '^[A-Za-z0-9_."'"'"'/-]+:( |$)' ||
    die "VALUES_FILE must start with a top-level 'key:' map entry (not a list or scalar)"

# Dotted paths of all map keys that are set (non-empty scalar/flow value or nested children),
# one per line. Block maps and block lists; flow values ({...}/[...]) count unless empty.
set_keys="$(printf '%s\n' "$VALUES" | awk -v sq="'" '
    BEGIN {
        keyre = "^[A-Za-z0-9_.\"" sq "/-]+:( |$)"
        emptyre = "^(\\{\\}|\\[\\]|\"\"|" sq sq "|~|null|Null|NULL)$"
    }
    function path(i, p) { p = key[1]; for (i = 2; i <= depth; i++) p = p "." key[i]; return p }
    /^[ ]*(#|$)/ { next }
    {
        match($0, /^ */); ind = RLENGTH; line = substr($0, ind + 1)
        if (line ~ /^-( |$)/) {                   # list item: the parent key has content
            if (pending != "") { print pending; pending = "" }
            next
        }
        if (!match(line, keyre)) next
        k = substr(line, 1, RLENGTH); sub(/:[ ]?$/, "", k); gsub("[\"" sq "]", "", k)
        v = substr(line, RLENGTH + 1); sub(/[ ]+#.*$/, "", v); gsub(/^[ ]+|[ ]+$/, "", v)
        if (pending != "" && ind > pind) print pending
        pending = ""
        while (depth > 0 && ind <= indent[depth]) depth--
        depth++; key[depth] = k; indent[depth] = ind
        if (v == "") { pending = path(); pind = ind }
        else if (v !~ emptyre) print path()
    }
')"
missing=()
for k in "${REQUIRED_KEYS[@]}"; do
    printf '%s\n' "$set_keys" | grep -qxF "$k" || missing+=("$k")
done
[ "${#missing[@]}" -eq 0 ] || die "VALUES_FILE $VALUES_FILE lacks required non-empty key(s): ${missing[*]}"

# ── Build the manifest: the marker line becomes "valuesObject:" + VALUES_FILE indented below it ──
grep -q "$MARKER" "$APP_TEMPLATE" || die "marker $MARKER not found in $APP_TEMPLATE"
manifest() {
    printf '%s\n' "$VALUES" | awk -v marker="$MARKER" -v tmpl="$APP_TEMPLATE" '
        { vals[++n] = $0 }
        END {
            while ((getline line < tmpl) > 0) {
                if (index(line, marker)) {
                    match(line, /^ */); pad = substr(line, 1, RLENGTH)
                    print pad "valuesObject:"
                    for (i = 1; i <= n; i++) print (vals[i] == "" ? "" : pad "  " vals[i])
                } else print line
            }
        }'
    if [ "$GPU" = "1" ]; then
        echo "---"
        cat "$GPU_APP"
    fi
}

case "$MODE" in
    print)
        manifest
        exit 0
        ;;
    diff)
        rc=0
        manifest | kubectl diff -f - || rc=$?
        # kubectl diff: 0 = no differences, 1 = differences shown, >1 = error
        [ "$rc" -le 1 ] || die "kubectl diff failed (exit $rc)"
        [ "$rc" -eq 1 ] || echo "apply.sh: no differences"
        exit 0
        ;;
esac

manifest | kubectl apply --dry-run=server -f - > /dev/null || die "server-side dry run failed, nothing applied"
manifest | kubectl apply -f -

# ── Verification (non-fatal) ──
echo ""
echo "=== ArgoCD Applications ==="
kubectl get applications -n argocd | grep -E 'NAME|mr-do-jellyfin' || true

echo ""
echo "=== Pods ==="
kubectl get pods -n mr-do-jellyfin -o wide || true

echo ""
echo "=== Service ==="
kubectl get svc -n mr-do-jellyfin || true

echo ""
echo "=== PVC / PV ==="
kubectl get pvc -n mr-do-jellyfin || true
kubectl get pv | grep -E 'NAME|mr-do-jellyfin' || true
