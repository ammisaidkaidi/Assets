#!/usr/bin/env bash
# ============================================================================
#  restore-virtual-disk.sh — bring back the 10 GiB build image
#
#  Run this whenever /var/virtual-disk.img is missing (sandbox reset, fresh
#  machine, etc). It downloads the compressed image from the GitHub release,
#  verifies it, decompresses it, and mounts it READ-WRITE at /mnt/virtual-disk.
#
#  Read-write is mandatory for Gradle: it extracts a native library into
#  GRADLE_USER_HOME on startup and dies on a read-only mount.
#
#  The image's toolchain is marked immutable (chattr +i), so it survives a
#  stray rm -rf. This script verifies those flags after mounting and restores
#  them if anything dropped them.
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

VERSION="${VERSION:-v1.3}"
REPO="ammisaidkaidi/Assets"
ASSET="vdisk.zst"
URL="https://github.com/$REPO/releases/download/$VERSION/$ASSET"

EXPECT_SIZE=1753450681
EXPECT_SHA256=0bbf9201dd2e4da85dd828ec17c1feb2ba0e72c689f535c78d2586f30c6b164d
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

say "mounting read-write at $MNT"
mkdir -p "$MNT"
# rw is required, not cosmetic: Gradle extracts libnative-platform.so into
# GRADLE_USER_HOME on every start and fails outright on a read-only mount.
mount -o loop,rw,noatime,nodiratime "$IMG" "$MNT"
ls "$MNT"

# The toolchain carries the ext4 immutable attribute, which lives in the
# inode and therefore survives this restore. Verify it is still in force and
# re-assert it if a step upstream dropped the flags (e.g. a copy that did not
# preserve xattrs).
MANIFEST="$MNT/.immutable-manifest.txt"
if [ -f "$MANIFEST" ]; then
    say "checking immutability of the toolchain"

    # The manifest stores paths RELATIVE to the image root, so it works from
    # any mount point. (An absolute-path manifest silently matches nothing
    # when the image is mounted somewhere else.)
    missing=0
    while IFS= read -r p; do
        case "$p" in \#*|'') continue ;; esac
        [ -e "$MNT/$p" ] || continue
        if ! lsattr -d "$MNT/$p" 2>/dev/null | grep -q '^....i'; then
            echo "  unmarked: $p" >&2
            missing=$((missing+1))
        fi
    done < "$MANIFEST"

    if [ "$missing" -gt 0 ]; then
        say "re-applying immutable flags to $missing path(s)"
        while IFS= read -r p; do
            case "$p" in \#*|'') continue ;; esac
            [ -e "$MNT/$p" ] || continue
            chattr -R +i "$MNT/$p" 2>/dev/null || true
        done < "$MANIFEST"
    else
        say "immutability intact - a stray rm -rf cannot remove the toolchain"
    fi

    # Guard against a manifest that wrongly covers Gradle's mutable state.
    # Three distinct failures were hit while building this, all caused by
    # marking a path Gradle writes to:
    #   gradle/native|daemon|caches|workers|.tmp -> "Could not initialize
    #       native services" (lock files under native/**)
    #   gradle-8.9-bin/ (holds *.zip.lck)        -> wrapper FileNotFoundException
    # Clear them unconditionally; they must stay writable, then re-mark only
    # the extracted distribution inside.
    for d in "$MNT/gradle/native" "$MNT/gradle/daemon" \
             "$MNT/gradle/caches" "$MNT/gradle/workers" "$MNT/gradle/.tmp"; do
        if [ -e "$d" ]; then chattr -R -i "$d" 2>/dev/null || true; fi
    done
    for d in "$MNT"/gradle/wrapper/dists/gradle-*-bin/* ; do
        [ -d "$d" ] || continue
        chattr -i "$d" 2>/dev/null || true
        for inner in "$d"/gradle-*/ ; do
            [ -d "$inner" ] && chattr -R +i "$inner" 2>/dev/null || true
        done
    done
fi

[ "$KEEP" = 1 ] || rm -f "$ZST"

say "done. Next:"
echo "    source $MNT/android-env.sh" >&2
echo "    cat $MNT/readme.md" >&2
echo "    cat $MNT/knowledge.md    # handoff notes: traps, fixes, proven pipeline" >&2
echo >&2
echo "The toolchain is immutable (chattr +i). To modify it deliberately:" >&2
echo "    sudo chattr -R -i $MNT/obfuscation-tools   # unlock" >&2
echo "    ...edit..." >&2
echo "    sudo chattr -R +i $MNT/obfuscation-tools   # re-lock, or it stays open" >&2
echo
echo "swap is separate — run setup_android_build_env.sh if /swapfile is missing" >&2
swapon --show 2>/dev/null || true
