# FFmpeg extension

Builds the Media3 FFmpeg audio decoder extension (`media3-decoder-ffmpeg` AAR / `libffmpegJNI.so`), used by Cinelle to decode audio formats like TrueHD and DTS when a device has neither a platform decoder nor passthrough. Media3 doesn't publish prebuilt binaries for this module, so `build_ffmpeg.sh` compiles it from the Media3 source and the official FFmpeg release tarball.

| File | Description |
| --- | --- |
| [`build_ffmpeg.sh`](build_ffmpeg.sh) | Build script with pinned versions, hashes, and Gradle init script |
| [`COPYING.LGPLv2.1`](COPYING.LGPLv2.1) | FFmpeg licence (verified byte-for-byte against the tarball) |
| [`LICENSE.Apache-2.0`](LICENSE.Apache-2.0) | Media3 extension licence (from the pinned Media3 commit) |
| [`../scripts/package.py`](../scripts/package.py) | Swaps stripped `.so` files into the AAR and builds the symbols zip |
| [`../.github/workflows/ffmpeg.yml`](../.github/workflows/ffmpeg.yml) | GitHub Actions build and release workflow |

## Building

Runs on Linux x86_64 or WSL 2 (Ubuntu). Needs `bash`, `curl`, `git`, `unzip`, `make`, `sha256sum`, `python3`, and JDK 17+ on `PATH`.

From the repo root:

```sh
bash ffmpeg/build_ffmpeg.sh
```

Or from PowerShell on Windows:

```powershell
wsl -d Ubuntu --cd "$PWD" -- bash ffmpeg/build_ffmpeg.sh
```

The script installs Android SDK command-line tools, NDK r26b, CMake 3.22.1, platform `android-36`, and build-tools `36.0.0` into `~/cinelle-ffmpeg` (override with `CINELLE_FFMPEG_WORK`; keep it on the Linux filesystem, not `/mnt/c`). Expect ~6 GB in the work directory plus ~2 GB in `~/.gradle`. Logs go to `<work>/logs/`.

### What the script does

1. Clones Media3 at the pinned commit, extracts the verified FFmpeg tarball, and compiles the static FFmpeg libraries using Media3's own `build_ffmpeg.sh` (confirming `FFMPEG_LICENSE` is LGPL 2.1+ and no GPL/nonfree flags are active).
2. Builds `:lib-decoder-ffmpeg:assembleRelease` via a Gradle init script (leaving Media3's build files untouched) to set NDK r26b, ABI filters, and `-Wl,-z,max-page-size=16384` (NDK r26b defaults to 4 KB, whereas Google Play requires 16 KB alignment on 64-bit libraries).
3. Splits DWARF debug info out of the `RelWithDebInfo` binaries into `libffmpegJNI.so.dbg`, strips the shipped `.so` files, adds `.gnu_debuglink`, and repacks them into the AAR.
4. Verifies 16 KB `LOAD` alignment, DWARF presence, and matching GNU build IDs, then writes `out/ffmpeg/` (`media3-decoder-ffmpeg-1.11.1.aar`, `media3-decoder-ffmpeg-1.11.1-symbols.zip`, `symbols/`, and `build.txt`).

## Build configuration

| Setting | Value |
| --- | --- |
| FFmpeg | `7.1.5` (`https://ffmpeg.org/releases/ffmpeg-7.1.5.tar.xz`) |
| FFmpeg SHA-256 | `de668509caf9e35e3cd162473441fdb29538c6d96ed080292b3cf9e6fc5d558f` (GPG-verified against FFmpeg release key `FCF9 86EA 15E6 E293 A564 4F10 B432 2F04 D676 58D8`) |
| FFmpeg licence | `LGPL version 2.1 or later` (no `--enable-gpl`, `--enable-nonfree`, or `--enable-version3`) |
| Decoders | `ac3 eac3 truehd mlp dca flac alac` (with `libswresample`) |
| Media3 | Tag `1.11.1` (`8c6678b657ede1e7883fc164ef73ed483c7796c3`), `:lib-decoder-ffmpeg:assembleRelease` |
| Gradle / AGP | Gradle 9.1.0 (wrapper), AGP 9.0.1, compileSdk 36, build-tools 36.0.0, CMake 3.22.1, OpenJDK 21 |
| Android NDK | r26b (`26.1.10909125`, Clang 17.0.2), API 23 |
| Linker flags | `-Wl,-z,max-page-size=16384` (on top of NDK defaults including `-Wl,--build-id=sha1`) |
| ABIs | `arm64-v8a`, `armeabi-v7a`, `x86_64` (`x86` is compiled by Media3's script but excluded from the AAR) |
| Command-line tools | `commandlinetools-linux-13114758_latest.zip` (`7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee`) |
| CI | [`.github/workflows/ffmpeg.yml`](../.github/workflows/ffmpeg.yml) on `ubuntu-24.04` |

*(During Gradle configuration, Media3 also pulls NDK `28.2.13676358` for `:lib-effect-ndk`; the FFmpeg module doesn't use it.)*

### FFmpeg configure flags

Passed directly by Media3's `libraries/decoder_ffmpeg/src/main/jni/build_ffmpeg.sh` (shown for `x86_64`):

```text
--libdir=android-libs/x86_64 --arch=x86_64 --cpu=x86-64
--cross-prefix=<NDK>/toolchains/llvm/prebuilt/linux-x86_64/bin/x86_64-linux-android23-
--nm=<NDK>/.../llvm-nm --ar=<NDK>/.../llvm-ar --ranlib=<NDK>/.../llvm-ranlib --strip=<NDK>/.../llvm-strip
--disable-asm --target-os=android --enable-static --disable-shared --disable-doc --disable-programs
--disable-everything --disable-avdevice --disable-avformat --disable-swscale --disable-postproc --disable-avfilter
--disable-symver --enable-swresample --extra-ldexeflags=-pie --disable-v4l2-m2m --disable-vulkan
--enable-decoder=ac3 --enable-decoder=eac3 --enable-decoder=truehd --enable-decoder=mlp --enable-decoder=dca
--enable-decoder=flac --enable-decoder=alac
```

The ARM ABIs use the same flags with assembly enabled, their respective compilers, and for `armeabi-v7a`: `--arch=arm --cpu=armv7-a --extra-cflags="-march=armv7-a -mfloat-abi=softfp" --extra-ldflags="-Wl,--fix-cortex-a8"` (and `--arch=aarch64 --cpu=armv8-a` for `arm64-v8a`).

## Why FFmpeg 7.1.5

Media3's README suggests FFmpeg 6.0, but:

- **FFmpeg 6.0 – 7.1.2:** Single-substream TrueHD (e.g. stereo TrueHD) fails to decode under Media3's JNI wrapper, which opens the decoder without an initial channel layout. `libavcodec/mlpdec.c` rejects packets with a channel count mismatch and Media3 skips every buffer silently. Fixed in FFmpeg 7.1.3 (FFmpeg issue #20764).
- **FFmpeg 8.x / 9.x:** Removed `libpostproc`, so Media3's unmodified `build_ffmpeg.sh` fails at configure with `Unknown option "--disable-postproc"`.
- **FFmpeg 7.1.5:** Latest 7.1.x release; builds cleanly with Media3's unmodified script and decodes TrueHD and DTS without skipped buffers.

## Licences

- **FFmpeg:** LGPL 2.1 or later ([`COPYING.LGPLv2.1`](COPYING.LGPLv2.1)), built from the unmodified upstream tarball with no GPL or nonfree components.
- **Media3 FFmpeg extension (`ffmpeg_jni.cc` and Java classes):** Apache License 2.0 ([`LICENSE.Apache-2.0`](LICENSE.Apache-2.0)).

FFmpeg is linked statically into `libffmpegJNI.so`, which only contains FFmpeg and the Apache-licensed Media3 JNI wrapper. Cinelle loads `libffmpegJNI.so` at runtime via Media3's Java classes. You can rebuild `libffmpegJNI.so` from modified FFmpeg sources with this script and swap it into Cinelle using [RELINK.md](../RELINK.md).
