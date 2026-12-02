#!/usr/bin/env bash
# ============================================================================
#  restore-virtual-disk.sh — bring back the 10 GiB build image
#
#  Run this whenever /var/virtual-disk.img is missing (sandbox reset, fresh
#  machine, etc). It downloads the compressed image from the GitHub release,
#  verifies it, decompresses it, and mounts it at /mnt/virtual-disk.
#
#  Usage:
#      bash restore-virtual-disk.sh                # full restore
#      bash restore-virtual-disk.sh --verify-only  # check the archive, no 10 GiB
#      bash restore-virtual-disk.sh --keep-archive # leave vdisk.zst on disk
#
#  Requires: curl, zstd, sha256sum.
#  The release is public, so no token is needed. If you hit a rate limit,
#  export GITHUB_TOKEN with any personal access token.
# ============================================================================
set -euo pipefail

VERSION="${VERSION:-v1.2}"
REPO="ammisaidkaidi/Assets"
ASSET="vdisk.zst"
URL="https://github.com/$REPO/releases/download/$VERSION/$ASSET"

EXPECT_SIZE=1753066023
EXPECT_SHA256=9841f77c6666733bf06c8aa5460e95b68dd654b6601dc0369f66bd944c87a004
RAW_SIZE=10737418240      # 10 GiB decompressed

IMG=/var/virtual-disk.img
MNT=/mnt/virtual-disk
WORK="${WORK:-/home/user/.restore-work}"
ZST="$WORK/$ASSET"

say() { printf '\n=== %s\n' "$*" >&2; }
die() { printf '\n!!! %s\n' "$*" >&2; exit 1; }

mkdir -p "$WORK"

# ---------------------------------------------------------------------------
# 1. Resumable download. GitHub's asset CDN honours Range, so a dropped
#    connection costs only the bytes not yet fetched.
# ---------------------------------------------------------------------------
download() {
    local have attempt=0 total
    have=$(stat -c %s "$ZST" 2>/dev/null || echo 0)

    if [ "$have" = "$EXPECT_SIZE" ]; then
        say "already downloaded ($have bytes) — skipping"
        return 0
    fi

    # A truncated file from an older version would silently corrupt the
    # resume, so throw away anything that is not a partial of THIS size.
    if [ "$have" -gt "$EXPECT_SIZE" ]; then
        say "existing file is larger than expected — starting over"
        rm -f "$ZST"; have=0
    fi

    say "downloading $EXPECT_SIZE bytes from $VERSION (resuming at $have)"
    while :; do
        have=$(stat -c %s "$ZST" 2>/dev/null || echo 0)
        [ "$have" -ge "$EXPECT_SIZE" ] && break
        attempt=$((attempt+1))
        [ $attempt -gt 40 ] && die "gave up after 40 attempts ($have bytes)"

        local auth=()
        [ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")

        curl -sS -L --http1.1 -m 3600 \
             --retry 3 --retry-delay 5 --retry-all-errors \
             -r "$have-" "${auth[@]}" \
             -H 'User-Agent: restore-virtual-disk' \
             "$URL" >> "$ZST" || true
        sleep 3
    done

    total=$(stat -c %s "$ZST")
    [ "$total" = "$EXPECT_SIZE" ] || die "size mismatch: have $total want $EXPECT_SIZE"
}

# ---------------------------------------------------------------------------
# 2. Verify. sha256 is what GitHub itself reports for the asset, so a match
#    proves the bytes on disk are the bytes that were published.
# ---------------------------------------------------------------------------
verify() {
    local want="${1:-}"
    say "verifying sha256"
    echo "$EXPECT_SHA256  $ZST" | sha256sum -c - || die "sha256 mismatch — delete $ZST and re-run"
    say "verifying archive integrity"
    zstd -t "$ZST" 2>&1 | tail -1 || die "archive is corrupt"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
if mountpoint -q "$MNT" && [ -e "$IMG" ]; then
    say "$IMG exists and $MNT is mounted — nothing to restore"
    exit 0
fi

VERIFY_ONLY=0; KEEP=0
for a in "$@"; do
    case "$a" in
        --verify-only) VERIFY_ONLY=1 ;;
        --keep-archive) KEEP=1 ;;
        *) die "unknown option: $a" ;;
    esac
done

download
verify

if [ "$VERIFY_ONLY" = 1 ]; then
    say "archive verified — stopping (--verify-only)"
    exit 0
fi

FREE=$(df --output=avail -B1 "$(dirname "$IMG")" | tail -1)
[ "$FREE" -gt "$RAW_SIZE" ] || die "need 10 GiB free in $(dirname "$IMG"), have $(numfmt --to=iec "$FREE")"

say "decompressing to $IMG"
zstd -d -f "$ZST" -o "$IMG.tmp"
mv "$IMG.tmp" "$IMG"
chown root:root "$IMG" 2>/dev/null || true
chmod 600 "$IMG"

say "mounting at $MNT"
mkdir -p "$MNT"
mount -o loop,rw,noatime,nodiratime "$IMG" "$MNT"
ls "$MNT"

[ "$KEEP" = 1 ] || rm -f "$ZST"

say "done. Next:"
echo "    source $MNT/android-env.sh" >&2
echo "    cat $MNT/readme.md" >&2
echo
echo "swap is separate — run setup_android_build_env.sh if /swapfile is missing" >&2
swapon --show 2>/dev/null || true
