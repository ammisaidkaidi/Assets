# Assets

Build toolchain and project assets for the KoniX / Wassalni work.

## Virtual disk image

A 10 GiB ext4 loopback image containing a complete Android build toolchain,
compressed with zstd to **1.33 GiB**.

**Download:** see the [Releases](../../releases) page — the archive is too large
for a Git repository (GitHub caps repository files at 100 MB).

| Field | Value |
|---|---|
| File | `vdisk.zst` |
| Compressed | 1,432,904,207 bytes (1.33 GiB) |
| Uncompressed | 10,737,418,240 bytes (10 GiB) |
| MD5 | `5673ef775607fbd2bc336880a84abef2` |
| SHA-256 | `5f6d248fc0bbe19b0b29a13a9531d5296a6461bdee7175816c0071b2b932fb7a` |

### What is inside

| Component | Version | Size |
|---|---|---|
| Eclipse Temurin JDK | 17.0.21.1+2 | 319 MB |
| Android platform | android-35 | 142 MB |
| Build-tools | 34.0.0, 35.0.0 | 298 MB |
| NDK | 27.3.13750724 (clang 18.0.4) | 2.0 GB |
| platform-tools | adb 37.0.3 | 22 MB |
| cmdline-tools | sdkmanager, apkanalyzer, lint, r8 | 159 MB |
| Gradle | 8.9 + AGP 8.7.3 dependency cache | 531 MB |
| android-home | debug.keystore, SDK licences | 3.7 MB |

All eight Android SDK licences are pre-accepted, so `sdkmanager` never prompts.
Gradle has 86 dependency groups pre-cached, so builds run offline.

**Not included:** the Android emulator, system images, any IDE, or git. This is a
build toolchain — it compiles, dexes, signs and inspects APKs, nothing more.

### Restore

```bash
# 1. verify
md5sum vdisk.zst        # 5673ef775607fbd2bc336880a84abef2

# 2. decompress — needs 10 GiB free, takes about 22 s
zstd -d vdisk.zst -o virtual-disk.img

# 3. mount
sudo mkdir -p /mnt/virtual-disk
sudo mount -o loop,rw,noatime,nodiratime /home/user/virtual-disk.img /mnt/virtual-disk

# 4. point your build at it
export JAVA_HOME=/mnt/virtual-disk/jdk-17
export ANDROID_HOME=/mnt/virtual-disk/android-sdk
export ANDROID_SDK_ROOT=$ANDROID_HOME
export GRADLE_USER_HOME=/mnt/virtual-disk/gradle
```

For the original layout (`/var/virtual-disk.img` mounted at `/mnt/virtual-disk`),
use `restore-virtual-disk.sh` in this repository.

### Swap

The image carries the toolchain only, not swap. `setup_android_build_env.sh`
creates a 4 GB `/swapfile` plus the fstab entries, and skips the image if one is
already present.

### Notes

- The image was sparse: the first gigabyte compresses 227×, the whole image 7.5×.
- Journaling is disabled on the ext4 filesystem.
- `ccache/` is allocated but empty — nothing was ever built natively.
- If `/tmp` is a small tmpfs, set `-Djava.io.tmpdir` to a larger directory when
  running Gradle, otherwise the JVM warns about `hsperfdata`.

## Licence

The image redistributes Apache-licensed and open-source toolchains — Temurin
(OpenJDK), the Android SDK and NDK, and Gradle. Each component remains under its
own licence; this repository only packages them.
