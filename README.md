# Assets

Build toolchain and project assets for the KoniX / Wassalni work.

## Virtual disk image

A 10 GiB ext4 loopback image containing a complete Android build toolchain and
obfuscation suite, compressed with zstd to **1.63 GiB**.

**Download:** see the [Releases](../../releases) page — the archive is too large
for a Git repository (GitHub caps repository files at 100 MB).

| Field | Value |
|---|---|
| File | `vdisk.zst` |
| Version | **v1.3** (current) |
| Compressed | 1,753,295,215 bytes (1.63 GiB) |
| Uncompressed | 10,737,418,240 bytes (10 GiB) |
| MD5 | `bd90d3626e699b75b3cffff53e4904b5` |
| SHA-256 | `aa626dadc4cc5ca6ddcdfdf22f97367d77d0ab8fdb45cb5c0e6d80caa4152b88` |
| Direct link | https://github.com/ammisaidkaidi/Assets/releases/download/v1.3/vdisk.zst |

Older versions are listed in [`CHECKSUMS.txt`](CHECKSUMS.txt) and remain
downloadable from their own release tags.

### Restoring it

```bash
bash restore-virtual-disk.sh
```

Downloads the archive, checks the SHA-256, decompresses to
`/var/virtual-disk.img`, and mounts it **read-write** at `/mnt/virtual-disk`.
Resumable, and `--verify-only` checks the archive without needing 10 GiB of
free space.

Read-write is required, not cosmetic. Gradle takes lock files under
`GRADLE_USER_HOME/native/` and extracts `libnative-platform.so` on every start;
if that path is unwritable it fails with `Could not initialize native services`.
Everything else runs fine read-only, so this only shows up once you try to
build. The same failure appears if you hand-mark `gradle/native/` immutable —
see below.

### Inside the image

- `readme.md` — what is installed and what each tool is for
- `knowledge.md` — handoff notes for another agent: the traps, the fixes, and
  a pipeline that is known to work end to end
- `android-env.sh` — source this first; it adapts to any mount point

### Immutable toolchain

The toolchain directories are marked with the ext4 immutable attribute. A
misdirected `rm -rf` cannot remove them, even as root:

```
$ sudo rm -rf /mnt/virtual-disk/jdk-17
rm: cannot remove '.../java.security.sasl.jmod': Operation not permitted
```

Protected: `jdk-17/`, `android-sdk/`, `obfuscation-tools/`,
`gradle/wrapper/dists/`, plus `android-env.sh`, `readme.md`, `knowledge.md` and
all four wrappers. The list is `/.immutable-manifest.txt` inside the image.

**Not** protected, on purpose: `gradle/native/`, `gradle/daemon/`,
`gradle/caches/`, `gradle/workers/` and the image's `tmp/`. Gradle writes there
every run and fails hard if they are immutable.

This guards against accidents, not privilege — `sudo chattr -R -i <path>` still
unlocks anything. The flags live in the ext4 inode, so they survive repacking
and remounting. `restore-virtual-disk.sh` re-checks them after mounting and
re-applies any that were lost.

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

**Obfuscation and reverse engineering** (added in v1.1 and v1.2):

| Tool | Version | Acts on | Wrapper |
|---|---|---|---|
| R8 | 8.9.27 | DEX at build time | `$R8_JAR` |
| ProGuard | 7.10.0 | JAR of .class | `proguard.sh` |
| dProtect | 1.0.0 | JAR of .class | `dprotect-apk` |
| Obfuscapk (21 techniques) | master | APK | `obfuscate-apk` |
| BlackObfuscator | 2.2 | DEX | `black-obfuscate` |
| DexCfgObfuscator | 0.1.2 | DEX directory | `dexcfg-obfuscate` |
| Obfuscator-LLVM | llvm-4.0 | native C/C++ | source only, unbuilt |
| apktool | 3.0.3 | APK | `apktool` |
| jadx | 1.5.7 | APK / DEX | `jadx` |
| dex2jar | 2.4 | APK → JAR | `d2j-*` |
| BundleDecompiler | 0.0.2 | Android App Bundle | — |

All eight Android SDK licences are pre-accepted, so `sdkmanager` never prompts.
Gradle has 86 dependency groups pre-cached, so builds run offline.

Each obfuscation wrapper reports what it did and re-signs where needed; the
image's `/readme.md` and `obfuscation-tools/README.md` document the syntax
quirks of each upstream tool.

**Not included:** the Android emulator, system images, any IDE, or git. This is a
build toolchain — it compiles, dexes, obfuscates, signs and inspects APKs,
nothing more.

### Restore

```bash
# 1. verify
sha256sum vdisk.zst     # 9841f77c6666733bf06c8aa5460e95b68dd654b6601dc0369f66bd944c87a004

# 2. decompress — needs 10 GiB free, takes about 20 s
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
