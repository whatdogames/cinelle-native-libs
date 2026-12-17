# ass-kt

Builds the `ass-kt` AAR from [libass-android](https://github.com/peerless2012/libass-android) (`libass.so` and `libasskt.so`), used by Cinelle for ASS subtitle rendering.

`libass.so` statically links libass, FreeType, HarfBuzz, FriBidi, libunibreak, Fontconfig, and Expat. `libasskt.so` is the JNI wrapper loaded by the Kotlin bindings. The built AAR is a drop-in replacement for `io.github.peerless2012:ass-kt:0.5.1` on Maven Central.

| File | Description |
| --- | --- |
| [`build_ass_kt.sh`](build_ass_kt.sh) | Build script with pinned commits, hashes, and Gradle init script |
| [`licenses/`](licenses) | Upstream licence files (verified byte-for-byte during build) |
| [`../scripts/package.py`](../scripts/package.py) | Swaps stripped `.so` files into the AAR and builds the symbols zip |
| [`../.github/workflows/ass-kt.yml`](../.github/workflows/ass-kt.yml) | GitHub Actions build and release workflow |

## Building

Runs on Linux x86_64 or WSL 2 (Ubuntu). Needs `bash`, `curl`, `git`, `unzip`, `make`, `sha256sum`, `xz`, `python3`, JDK 17+, and the autotools packages required by `libass-cmake`:

```sh
sudo apt-get install autoconf automake libtool libtool-bin gperf gettext autopoint pkg-config zlib1g-dev
```

Run from the repo root:

```sh
bash ass-kt/build_ass_kt.sh
```

Or from PowerShell on Windows:

```powershell
wsl -d Ubuntu --cd "$PWD" -- bash ass-kt/build_ass_kt.sh
```

The script downloads Android SDK command-line tools, NDK r28b, CMake 3.22.1, platform `android-36`, and build-tools `35.0.0` into `~/cinelle-asskt` (override with `CINELLE_ASSKT_WORK`; keep it on the Linux filesystem, not `/mnt/c`). Expect ~5 GB in the work directory plus Gradle cache (`~/.gradle`). Logs go to `<work>/logs/`.

To build offline from a release's `.tar.xz` source archives instead of fetching from upstream git repos:

```sh
CINELLE_ASSKT_SOURCES=~/ass-kt-sources bash ass-kt/build_ass_kt.sh
```

### What the script does

1. Fetches each pinned commit (or unpacks from `CINELLE_ASSKT_SOURCES`), checks the git-archive tar SHA-256, unpacks it into the submodule layout, and saves `.tar.xz` copies to `out/ass-kt/sources/`.
2. Runs the `autogen.sh` / `buildconf.sh` steps from `libass-cmake`.
3. Runs `:lib_ass_kt:assembleRelease` via a Gradle init script (leaving upstream build files untouched) to filter ABIs, link with `-Wl,-z,max-page-size=16384`, and exclude unused `libc++_shared.so`.
4. Splits DWARF debug info out of the `RelWithDebInfo` binaries into `<lib>.so.dbg`, strips the shipped `.so` files, adds `.gnu_debuglink`, and repacks them into the AAR.
5. Verifies 16 KB `LOAD` alignment, build ID consistency, absence of `libc++_shared.so`, and checks that all exported dynamic symbols and `classes.jar` entries match `ass-kt:0.5.1` on Maven Central.
6. Writes `out/ass-kt/` (`ass-kt-0.5.1.aar`, `ass-kt-0.5.1-symbols.zip`, `symbols/`, `sources/`, and `build.txt`).

## Build configuration

| Setting | Value |
| --- | --- |
| libass-android | `v0.5.1` (`504f64a325059ab5188c4c9d0eddc99c9356a23a`), `:lib_ass_kt:assembleRelease` |
| Gradle / AGP / Kotlin | Gradle 8.14.2 (wrapper), AGP 8.13.1, Kotlin 2.2.0, compileSdk 36, minSdk 21, build-tools 35.0.0, CMake 3.22.1, OpenJDK 21 |
| Android NDK | r28b (`28.1.13356709`, Clang 19.0.0) |
| Linker flags | `-Wl,-z,max-page-size=16384` (on top of NDK defaults including `-Wl,--build-id=sha1`) |
| ABIs | `arm64-v8a`, `armeabi-v7a`, `x86_64` (`x86` omitted) |
| `libc++_shared.so` | Excluded (upstream sets `ANDROID_STL=c++_shared`, but neither `libass.so` nor `libasskt.so` has a `NEEDED` entry for it) |
| Command-line tools | `commandlinetools-linux-13114758_latest.zip` (`7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee`) |
| Reference AAR | `https://repo1.maven.org/maven2/io/github/peerless2012/ass-kt/0.5.1/ass-kt-0.5.1.aar` (`1051212faf98ef956e06992b002d43cfdc81b6c60dcd32662e8d3ff52d584d65`) |
| CI | [`.github/workflows/ass-kt.yml`](../.github/workflows/ass-kt.yml) on `ubuntu-24.04` |

### Pinned sources

| Source | Version | Upstream | Commit | Git archive tar SHA-256 |
| --- | --- | --- | --- | --- |
| libass-android | 0.5.1 | `github.com/peerless2012/libass-android` | `504f64a325059ab5188c4c9d0eddc99c9356a23a` | `f163d396c2f87ff6b080aeaf58a4b07da2dbf9cbfc0ed81cb196c99e7ad52870` |
| libass-cmake | `d3f00a43` | `github.com/peerless2012/libass-cmake` | `d3f00a43ca66e42a2c34de964b1a7dbbfa9dbc8b` | `6fb7bcf8533b3e1d0797ef5d4a145af52bcd7b7bcd7d5873cbf8e19473e8df0d` |
| libass | 0.17.4 | `github.com/libass/libass` | `bbb3c7f1570a4a021e52683f3fbdf74fe492ae84` | `b133a440a683575fe3f8da69a86d4a849eb922ed7e46007a4f298ae0f08449cd` |
| FriBidi | 1.0.16 (`v1.0.16`) | `github.com/fribidi/fribidi` | `68162babff4f39c4e2dc164a5e825af93bda9983` | `2492757505633916d35093253cc1c3540cfbfbb11a31b407f1e5d01c5e01f17d` |
| FreeType | 2.13.3 (`VER-2-13-3`) | `gitlab.freedesktop.org/freetype/freetype` | `42608f77f20749dd6ddc9e0536788eaad70ea4b5` | `591be37c957be58549530cebef121cd78e5cdf20a37b2d4b27d369803fd96c99` |
| HarfBuzz | 11.3.3 | `github.com/harfbuzz/harfbuzz` | `c3fcbffa651cea70400552f2a8bd695ad11023c1` | `097fd574bca464df15288a7b0c2a4360aedff8be421903daa788dc6d18819f81` |
| Fontconfig | 2.16.2 + 105 commits | `gitlab.freedesktop.org/fontconfig/fontconfig` | `daa175d234b8a362eedd4c18c33537cc2d19cd98` | `40d0ae2e38cdd9e35ef34c56ef1843db4b94648ed9b75bc740f29ce237096da7` |
| Expat | 2.7.1 (`R_2_7_1`) | `github.com/libexpat/libexpat` | `f9a3eeb3e09fbea04b1c451ffc422ab2f1e45744` | `c31e6e44f8dc295dbb415a4f57105978948fc2bb986602e1da9da1ca29d4e2a0` |
| libunibreak | 6.1 (`libunibreak_6_1`) | `github.com/adah1972/libunibreak` | `304585d8e2d63187507368d612c3d5fff1486368` | `7eb8f7594b701c185d375dfb9b86b1f3792397713105ff4913c33da818ee125a` |

FreeType's `subprojects/dlg` submodule isn't used by `libass-cmake` and isn't fetched.

The build matches Maven Central's `ass-kt:0.5.1` exports (1282 dynamic symbols in `libass.so`, 24 in `libasskt.so` per ABI) and `classes.jar` (10 classes). Its Maven POM has a single compile dependency: `org.jetbrains.kotlin:kotlin-stdlib:2.2.0`.

### Host build notes

Two small host-side workarounds are applied without modifying upstream sources:

- **Fontconfig `libtoolize` check:** Newer Debian/Ubuntu appends a distro suffix to `libtoolize --version` that Fontconfig's `autogen.sh` rejects. The script wraps `libtoolize` for `--version` only so it prints the plain GNU version.
- **`zlib.pc`:** FreeType writes `Requires.private: zlib` to `freetype2.pc`, which makes Fontconfig's `pkg-config` check fail unless host `zlib1g-dev` is installed. It only adds `-lz`, which resolves against NDK zlib at link time.

## Licences

| Source | Licence | Text |
| --- | --- | --- |
| libass-android (`AssKt.c`, `Ass.c`, Kotlin bindings) | MIT | [`libass-android-LICENSE`](licenses/libass-android-LICENSE) |
| libass-cmake | MIT | [`libass-cmake-LICENSE`](licenses/libass-cmake-LICENSE) |
| libass | ISC | [`libass-COPYING`](licenses/libass-COPYING) |
| FriBidi | LGPL 2.1 or later | [`fribidi-COPYING`](licenses/fribidi-COPYING) |
| FreeType | FreeType License (FTL) | [`freetype-LICENSE.TXT`](licenses/freetype-LICENSE.TXT), [`freetype-FTL.TXT`](licenses/freetype-FTL.TXT) |
| HarfBuzz | Old MIT | [`harfbuzz-COPYING`](licenses/harfbuzz-COPYING) |
| Fontconfig | MIT-style | [`fontconfig-COPYING`](licenses/fontconfig-COPYING) |
| Expat | MIT | [`expat-COPYING`](licenses/expat-COPYING) |
| libunibreak | zlib | [`unibreak-LICENCE`](licenses/unibreak-LICENCE) |

FriBidi is linked statically into `libass.so`, which Cinelle loads at runtime via `libasskt.so`. You can rebuild `libass.so` with a modified FriBidi (or any other component above) using this script and replace it using [RELINK.md](../RELINK.md).
