# cinelle-native-libs

Build scripts and pinned configs for the LGPL native libraries shipped in Cinelle. None of Cinelle's own code lives here: just what you need to rebuild these libraries from upstream source, modify them if you want, and swap them into an installed copy of the app.

The binaries shipped in Cinelle come straight from this repo's GitHub Releases, along with SHA-256 checksums and detached debug symbols.

| Library | Directory | Release asset | Licence |
| --- | --- | --- | --- |
| `libffmpegJNI.so` (Media3 FFmpeg audio decoder) | [`ffmpeg/`](ffmpeg/README.md) | `media3-decoder-ffmpeg-<version>.aar` | FFmpeg: LGPL 2.1+ ([`COPYING.LGPLv2.1`](ffmpeg/COPYING.LGPLv2.1))<br>Media3 wrapper: Apache 2.0 ([`LICENSE.Apache-2.0`](ffmpeg/LICENSE.Apache-2.0)) |
| `libass.so`, `libasskt.so` (`ass-kt` from libass-android) | [`ass-kt/`](ass-kt/README.md) | `ass-kt-<version>.aar` | FriBidi: LGPL 2.1+; libass: ISC; FreeType: FTL; HarfBuzz: Old MIT; Fontconfig: MIT-style; Expat: MIT; libunibreak: zlib; libass-android & libass-cmake: MIT ([`ass-kt/licenses/`](ass-kt/licenses)) |

The build scripts and docs in this repo are MIT-licensed ([`LICENSE`](LICENSE)). The built libraries keep their own upstream licences above.

## Building locally

Both scripts target Linux x86_64 or WSL 2 (Ubuntu). They fetch the pinned upstream sources, verify SHA-256 checksums, install the required Android SDK/NDK packages into a local work directory, and build for `arm64-v8a`, `armeabi-v7a`, and `x86_64`.

Prerequisites on `PATH`: `bash`, `curl`, `git`, `unzip`, `make`, `sha256sum`, `python3`, and JDK 17+. (`ass-kt` also needs autotools; see [`ass-kt/README.md`](ass-kt/README.md).)

```sh
bash ffmpeg/build_ffmpeg.sh
bash ass-kt/build_ass_kt.sh
```

Outputs go to `out/ffmpeg/` and `out/ass-kt/` (git-ignored).

GitHub Actions workflows in `.github/workflows/` run the same scripts on `ubuntu-24.04` and publish releases:

```sh
gh workflow run ffmpeg.yml -f rebuild=1
gh workflow run ass-kt.yml -f rebuild=1
```

## Relinking into Cinelle

See [RELINK.md](RELINK.md) for how to replace `libffmpegJNI.so` or `libass.so` / `libasskt.so` inside a Google Play split-APK install and reinstall it via `adb`.

## Releases

Release tags follow `<library>-<versions>-<rebuild>`:

- `ffmpeg-<ffmpeg>-media3-<media3>-<rebuild>` (e.g. `ffmpeg-7.1.5-media3-1.11.1-1`)
- `ass-kt-<version>-<rebuild>` (e.g. `ass-kt-0.5.1-1`)

The rebuild counter starts at `1` for each version set and increments if the build script changes. Existing releases are never overwritten.

Each release includes:

- `<name>.aar`: AAR with stripped `.so` files in `jni/<abi>/` (linked with `.gnu_debuglink`)
- `<name>-symbols.zip`: matching `.so.dbg` files under `<abi>/<lib>.so.dbg`
- `*.sha256`: `sha256sum` files for the assets above

`ass-kt` releases also attach the pinned source tarballs (`<source>-<commit>.tar.xz` and `<name>-sources.sha256`) so builds don't depend on upstream repos staying reachable.
