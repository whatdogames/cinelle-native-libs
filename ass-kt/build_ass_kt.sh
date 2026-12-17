#!/usr/bin/env bash
# Build the ass-kt AAR (libass.so + libasskt.so) from libass-android on Linux x86_64 or WSL 2.
#
# Usage: bash ass-kt/build_ass_kt.sh
# Set CINELLE_ASSKT_SOURCES=<dir> to build from release .tar.xz archives instead of fetching git repos.
# Outputs go to out/ass-kt/ (AAR, detached .so.dbg symbols + zip, source tarballs, and build.txt).
# Work directory defaults to ~/cinelle-asskt (override with CINELLE_ASSKT_WORK;
# must live on the Linux filesystem, not /mnt/c). See ass-kt/README.md for prerequisites and details.
set -euo pipefail

VERSION="0.5.1"
# Pinned sources: name, repo URL, commit, SHA-256 of `git archive --format=tar --prefix=<name>/ <commit>`, target path.
SOURCES=(
    "libass-android https://github.com/peerless2012/libass-android.git 504f64a325059ab5188c4c9d0eddc99c9356a23a f163d396c2f87ff6b080aeaf58a4b07da2dbf9cbfc0ed81cb196c99e7ad52870 ."
    "libass-cmake https://github.com/peerless2012/libass-cmake.git d3f00a43ca66e42a2c34de964b1a7dbbfa9dbc8b 6fb7bcf8533b3e1d0797ef5d4a145af52bcd7b7bcd7d5873cbf8e19473e8df0d lib_ass/src/main/cpp/libass-cmake"
    "ass https://github.com/libass/libass.git bbb3c7f1570a4a021e52683f3fbdf74fe492ae84 b133a440a683575fe3f8da69a86d4a849eb922ed7e46007a4f298ae0f08449cd lib_ass/src/main/cpp/libass-cmake/src/ass"
    "expat https://github.com/libexpat/libexpat.git f9a3eeb3e09fbea04b1c451ffc422ab2f1e45744 c31e6e44f8dc295dbb415a4f57105978948fc2bb986602e1da9da1ca29d4e2a0 lib_ass/src/main/cpp/libass-cmake/src/expat"
    "fontconfig https://gitlab.freedesktop.org/fontconfig/fontconfig.git daa175d234b8a362eedd4c18c33537cc2d19cd98 40d0ae2e38cdd9e35ef34c56ef1843db4b94648ed9b75bc740f29ce237096da7 lib_ass/src/main/cpp/libass-cmake/src/fontconfig"
    "freetype https://gitlab.freedesktop.org/freetype/freetype.git 42608f77f20749dd6ddc9e0536788eaad70ea4b5 591be37c957be58549530cebef121cd78e5cdf20a37b2d4b27d369803fd96c99 lib_ass/src/main/cpp/libass-cmake/src/freetype"
    "fribidi https://github.com/fribidi/fribidi.git 68162babff4f39c4e2dc164a5e825af93bda9983 2492757505633916d35093253cc1c3540cfbfbb11a31b407f1e5d01c5e01f17d lib_ass/src/main/cpp/libass-cmake/src/fribidi"
    "harfbuzz https://github.com/harfbuzz/harfbuzz.git c3fcbffa651cea70400552f2a8bd695ad11023c1 097fd574bca464df15288a7b0c2a4360aedff8be421903daa788dc6d18819f81 lib_ass/src/main/cpp/libass-cmake/src/harfbuzz"
    "unibreak https://github.com/adah1972/libunibreak.git 304585d8e2d63187507368d612c3d5fff1486368 7eb8f7594b701c185d375dfb9b86b1f3792397713105ff4913c33da818ee125a lib_ass/src/main/cpp/libass-cmake/src/unibreak"
)
# Upstream licence files compared against ass-kt/licenses/.
LICENSES=(
    "libass-android-LICENSE LICENSE"
    "libass-cmake-LICENSE lib_ass/src/main/cpp/libass-cmake/LICENSE"
    "libass-COPYING lib_ass/src/main/cpp/libass-cmake/src/ass/COPYING"
    "expat-COPYING lib_ass/src/main/cpp/libass-cmake/src/expat/expat/COPYING"
    "fontconfig-COPYING lib_ass/src/main/cpp/libass-cmake/src/fontconfig/COPYING"
    "freetype-LICENSE.TXT lib_ass/src/main/cpp/libass-cmake/src/freetype/LICENSE.TXT"
    "freetype-FTL.TXT lib_ass/src/main/cpp/libass-cmake/src/freetype/docs/FTL.TXT"
    "fribidi-COPYING lib_ass/src/main/cpp/libass-cmake/src/fribidi/COPYING"
    "harfbuzz-COPYING lib_ass/src/main/cpp/libass-cmake/src/harfbuzz/COPYING"
    "unibreak-LICENCE lib_ass/src/main/cpp/libass-cmake/src/unibreak/LICENCE"
)
# Reference Maven Central AAR for exported symbol / class verification.
REFERENCE_URL="https://repo1.maven.org/maven2/io/github/peerless2012/ass-kt/${VERSION}/ass-kt-${VERSION}.aar"
REFERENCE_SHA256="1051212faf98ef956e06992b002d43cfdc81b6c60dcd32662e8d3ff52d584d65"
CMDLINE_TOOLS_ZIP="commandlinetools-linux-13114758_latest.zip"
CMDLINE_TOOLS_SHA256="7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee"
# SDK/NDK versions matching libass-android v0.5.1 (AGP 8.13.1).
NDK_VERSION="28.1.13356709"
CMAKE_VERSION="3.22.1"
PLATFORM="android-36"
BUILD_TOOLS="35.0.0"
ABIS=(armeabi-v7a arm64-v8a x86_64)
LIBRARIES=(libass.so libasskt.so)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="${ROOT}/out/ass-kt"
AAR_NAME="ass-kt-${VERSION}"
AAR_OUT="${OUTPUT}/${AAR_NAME}.aar"
SYMBOLS_DIR="${OUTPUT}/symbols"
SYMBOLS_ZIP="${OUTPUT}/${AAR_NAME}-symbols.zip"
SOURCES_OUT="${OUTPUT}/sources"
RECORD="${OUTPUT}/build.txt"
WORK="${CINELLE_ASSKT_WORK:-${HOME}/cinelle-asskt}"
DOWNLOADS="${WORK}/downloads"
ARCHIVES="${WORK}/archives"
GIT_DIR_ROOT="${WORK}/git"
SDK="${WORK}/android-sdk"
TREE="${WORK}/libass-android-${VERSION}"
LOGS="${WORK}/logs"

case "${WORK}" in
    /mnt/*) echo "Put the work folder on the Linux file system, not ${WORK}" >&2; exit 1 ;;
esac
for tool in curl git unzip make sha256sum xz python3 java autoconf automake libtool libtoolize gperf autopoint \
    msgfmt pkg-config; do
    command -v "${tool}" > /dev/null || { echo "${tool} is not on PATH" >&2; exit 1; }
done
pkg-config --exists zlib || { echo "pkg-config finds no zlib.pc (Ubuntu package zlib1g-dev)" >&2; exit 1; }
mkdir -p "${DOWNLOADS}" "${ARCHIVES}" "${LOGS}"
START=$(date +%s)

# Download $1 into DOWNLOADS if missing and verify SHA-256 against $2.
fetch() {
    local url="$1" sha256="$2" file="${DOWNLOADS}/${1##*/}"
    if [[ ! -f "${file}" ]]; then
        curl -sSfL -o "${file}.part" "${url}"
        mv "${file}.part" "${file}"
    fi
    echo "${sha256}  ${file}" | sha256sum --check --quiet || { echo "Wrong SHA-256: ${file}" >&2; exit 1; }
}

echo "== Android SDK packages in ${SDK}"
SDKMANAGER="${SDK}/cmdline-tools/latest/bin/sdkmanager"
if [[ ! -x "${SDKMANAGER}" ]]; then
    fetch "https://dl.google.com/android/repository/${CMDLINE_TOOLS_ZIP}" "${CMDLINE_TOOLS_SHA256}"
    rm -rf "${SDK}/cmdline-tools"
    mkdir -p "${SDK}/cmdline-tools"
    unzip -q "${DOWNLOADS}/${CMDLINE_TOOLS_ZIP}" -d "${SDK}/cmdline-tools"
    mv "${SDK}/cmdline-tools/cmdline-tools" "${SDK}/cmdline-tools/latest"
fi
PACKAGES=("ndk;${NDK_VERSION}" "cmake;${CMAKE_VERSION}" "platforms;${PLATFORM}" "build-tools;${BUILD_TOOLS}")
MISSING=()
for package in "${PACKAGES[@]}"; do
    [[ -d "${SDK}/${package//;//}" ]] || MISSING+=("${package}")
done
if (( ${#MISSING[@]} > 0 )); then
    yes | "${SDKMANAGER}" --sdk_root="${SDK}" --licenses > /dev/null || true
    "${SDKMANAGER}" --sdk_root="${SDK}" "${MISSING[@]}" > "${LOGS}/sdkmanager.log"
fi
NDK="${SDK}/ndk/${NDK_VERSION}"
LLVM="${NDK}/toolchains/llvm/prebuilt/linux-x86_64/bin"

echo "== Sources in ${TREE}"
# Fetch pinned commits (or unpack from CINELLE_ASSKT_SOURCES) and verify tar SHA-256s.
rm -rf "${TREE}" "${SOURCES_OUT}"
mkdir -p "${TREE}" "${SOURCES_OUT}"
for source in "${SOURCES[@]}"; do
    read -r name url commit sha256 folder <<< "${source}"
    archive="${ARCHIVES}/${name}-${commit}.tar"
    if [[ ! -f "${archive}" ]]; then
        if [[ -n "${CINELLE_ASSKT_SOURCES:-}" ]]; then
            xz -dc "${CINELLE_ASSKT_SOURCES}/${name}-${commit}.tar.xz" > "${archive}.part"
        else
            repository="${GIT_DIR_ROOT}/${name}"
            if [[ ! -d "${repository}" ]]; then
                git init -q "${repository}"
                git -C "${repository}" fetch -q --depth 1 "${url}" "${commit}"
            fi
            git -C "${repository}" archive --format=tar --prefix="${name}/" -o "${archive}.part" "${commit}"
        fi
        mv "${archive}.part" "${archive}"
    fi
    echo "${sha256}  ${archive}" | sha256sum --check --quiet || { echo "Wrong SHA-256: ${archive}" >&2; exit 1; }
    mkdir -p "${TREE}/${folder}"
    tar -xf "${archive}" -C "${TREE}/${folder}" --strip-components=1
    xz -T0 -6 -c "${archive}" > "${SOURCES_OUT}/${name}-${commit}.tar.xz"
    echo "${name} ${commit}"
done
# Verify bundled licence copies match upstream sources.
for license in "${LICENSES[@]}"; do
    read -r file path <<< "${license}"
    cmp -s "${TREE}/${path}" "${ROOT}/ass-kt/licenses/${file}" ||
        { echo "ass-kt/licenses/${file} differs from ${path} of the sources" >&2; exit 1; }
done
grep -q "^VERSION_NAME=${VERSION}$" "${TREE}/gradle.properties" ||
    { echo "The libass-android sources are not version ${VERSION}" >&2; exit 1; }

echo "== Autogen steps of the libass-cmake setup-libraries action"
CMAKE_SOURCES="${TREE}/lib_ass/src/main/cpp/libass-cmake/src"
# Strip distro suffixes (e.g. "2.5.4 Debian-2.5.4-9") from `libtoolize --version` for fontconfig's autogen.sh.
LIBTOOLIZE_VERSION="${WORK}/libtoolize-version"
cat > "${LIBTOOLIZE_VERSION}" << 'EOF'
#!/bin/sh
if [ "$1" = "--version" ]; then
    libtoolize --version | sed -n '1s/^\(libtoolize (GNU libtool) [0-9.]*\).*/\1/p'
else
    exec libtoolize "$@"
fi
EOF
chmod +x "${LIBTOOLIZE_VERSION}"
# Chain with && because errexit is suppressed left of ||.
{
    (cd "${CMAKE_SOURCES}/unibreak" && NOCONFIGURE=1 ./autogen.sh) &&
    (cd "${CMAKE_SOURCES}/fribidi" && NOCONFIGURE=1 ./autogen.sh) &&
    (cd "${CMAKE_SOURCES}/fontconfig" && LIBTOOLIZE="${LIBTOOLIZE_VERSION}" NOCONFIGURE=1 ./autogen.sh) &&
    (cd "${CMAKE_SOURCES}/ass" && ./autogen.sh) &&
    (cd "${CMAKE_SOURCES}/expat/expat" && ./buildconf.sh)
} > "${LOGS}/autogen.log" 2>&1 || { tail -n 40 "${LOGS}/autogen.log" >&2; exit 1; }

echo "== ass-kt AAR"
# Apply ABI filters, 16 KB page alignment, and libc++_shared.so exclusion via init script (upstream untouched).
INIT="${WORK}/cinelle-asskt.init.gradle"
LINKER_FLAGS="-Wl,-z,max-page-size=16384"
ABI_LIST="$(printf "'%s', " "${ABIS[@]}")"
ABI_LIST="${ABI_LIST%, }"
cat > "${INIT}" << EOF
allprojects {
    if (path == ':lib_ass' || path == ':lib_ass_kt') {
        pluginManager.withPlugin('com.android.library') {
            def android = extensions.getByName('android')
            android.defaultConfig.ndk.abiFilters.addAll([${ABI_LIST}])
            android.defaultConfig.externalNativeBuild.cmake.arguments.add('-DCMAKE_SHARED_LINKER_FLAGS=${LINKER_FLAGS}')
            android.packaging.jniLibs.excludes.add('**/libc++_shared.so')
        }
    }
}
EOF
# AGP errors if ANDROID_SDK_ROOT points to a different SDK (e.g. on GitHub runners).
(cd "${TREE}" && unset ANDROID_SDK_ROOT && ANDROID_HOME="${SDK}" ./gradlew --no-daemon --console=plain \
    --init-script "${INIT}" :lib_ass_kt:assembleRelease) > "${LOGS}/gradle.log" 2>&1 ||
    { tail -n 60 "${LOGS}/gradle.log" >&2; exit 1; }
MODULE="${TREE}/lib_ass_kt"
AAR="$(find "${MODULE}" -path '*outputs/aar/*release.aar' | head -n 1)"
[[ -n "${AAR}" ]] || { echo "No release AAR under ${MODULE}" >&2; exit 1; }

rm -rf "${OUTPUT:?}/${AAR_NAME}"* "${SYMBOLS_DIR}" "${RECORD}"
cp "${AAR}" "${AAR_OUT}"
LIBS="${WORK}/aar-libs"
rm -rf "${LIBS}"
unzip -q "${AAR_OUT}" 'jni/*' -d "${LIBS}"
EXPECTED_LIBS="$(for abi in "${ABIS[@]}"; do for library in "${LIBRARIES[@]}"; do echo "${abi}/${library}"; done; done |
    sort)"
ACTUAL_LIBS="$(cd "${LIBS}/jni" && find . -type f | sed 's|^\./||' | sort)"
[[ "${ACTUAL_LIBS}" == "${EXPECTED_LIBS}" ]] ||
    { echo "The AAR has these libraries, not ${LIBRARIES[*]} of ${ABIS[*]}:" >&2; echo "${ACTUAL_LIBS}" >&2; exit 1; }

echo "== Stripped libraries and debug info"
# Extract detached debug info from the RelWithDebInfo outputs before stripping.
build_id() {
    "${LLVM}/llvm-readelf" -n "$1" 2> /dev/null | awk '/Build ID:/ { print $3 }'
}
STRIPPED="${WORK}/stripped"
rm -rf "${STRIPPED}"
REPLACEMENTS=()
SYMBOL_FILES=()
BUILD_IDS=()
for abi in "${ABIS[@]}"; do
    for library in "${LIBRARIES[@]}"; do
        UNSTRIPPED="$(find "${MODULE}" -path "*merged_native_libs/release/*/lib/${abi}/${library}" | head -n 1)"
        [[ -n "${UNSTRIPPED}" ]] || { echo "No unstripped ${abi} ${library} under ${MODULE}" >&2; exit 1; }
        EXPECTED="$(build_id "${LIBS}/jni/${abi}/${library}")"
        [[ -n "${EXPECTED}" ]] || { echo "The ${abi} ${library} of the AAR has no GNU build ID" >&2; exit 1; }
        [[ "$(build_id "${UNSTRIPPED}")" == "${EXPECTED}" ]] ||
            { echo "${UNSTRIPPED} is not the link of the ${abi} ${library} in the AAR" >&2; exit 1; }
        # Split out detached DWARF symbols (matched by GNU build ID in Play Console) and link via .gnu_debuglink.
        mkdir -p "${SYMBOLS_DIR}/${abi}" "${STRIPPED}/${abi}"
        DEBUG="${SYMBOLS_DIR}/${abi}/${library}.dbg"
        STRIPPED_LIBRARY="${STRIPPED}/${abi}/${library}"
        "${LLVM}/llvm-objcopy" --only-keep-debug "${UNSTRIPPED}" "${DEBUG}"
        "${LLVM}/llvm-strip" --strip-unneeded -o "${STRIPPED_LIBRARY}" "${UNSTRIPPED}"
        "${LLVM}/llvm-objcopy" --add-gnu-debuglink="${DEBUG}" "${STRIPPED_LIBRARY}"
        # Sanity-check DWARF presence, stripped output, and matching build IDs.
        [[ "$("${LLVM}/llvm-readelf" -SW "${DEBUG}" 2> /dev/null)" == *" .debug_info "* ]] ||
            { echo "${DEBUG} has no .debug_info" >&2; exit 1; }
        SECTIONS="$("${LLVM}/llvm-readelf" -SW "${STRIPPED_LIBRARY}")"
        [[ "${SECTIONS}" != *" .debug_"* ]] ||
            { echo "The stripped ${abi} ${library} has debug sections" >&2; exit 1; }
        [[ "${SECTIONS}" == *" .gnu_debuglink "* ]] ||
            { echo "The stripped ${abi} ${library} has no .gnu_debuglink" >&2; exit 1; }
        [[ "$(build_id "${STRIPPED_LIBRARY}")" == "${EXPECTED}" && "$(build_id "${DEBUG}")" == "${EXPECTED}" ]] ||
            { echo "The build IDs of the ${abi} ${library} and its .so.dbg differ" >&2; exit 1; }
        echo "${abi} ${library}: build ID ${EXPECTED}; $(stat -c %s "${STRIPPED_LIBRARY}") bytes;" \
            "$(stat -c %s "${DEBUG}") bytes of debug info"
        REPLACEMENTS+=("jni/${abi}/${library}=${STRIPPED_LIBRARY}")
        SYMBOL_FILES+=("${abi}/${library}.dbg=${DEBUG}")
        BUILD_IDS+=("${abi} ${library} ${EXPECTED}")
    done
done
python3 -I "${ROOT}/scripts/package.py" replace-libs "${AAR_OUT}" "${REPLACEMENTS[@]}"
python3 -I "${ROOT}/scripts/package.py" zip "${SYMBOLS_ZIP}" "${SYMBOL_FILES[@]}"

echo "== Checks of the AAR"
fetch "${REFERENCE_URL}" "${REFERENCE_SHA256}"
REFERENCE="${WORK}/reference"
rm -rf "${LIBS}" "${REFERENCE}"
unzip -q "${AAR_OUT}" 'jni/*' classes.jar -d "${LIBS}"
unzip -q "${DOWNLOADS}/${REFERENCE_URL##*/}" 'jni/*' classes.jar -d "${REFERENCE}"
# Exported global/weak dynamic symbols (type + name).
exports() {
    "${LLVM}/llvm-readelf" --dyn-syms -W "$1" |
        awk 'NR > 3 && $7 != "UND" && ($5 == "GLOBAL" || $5 == "WEAK") { print $4, $8 }' | sort -u
}
for abi in "${ABIS[@]}"; do
    for library in "${LIBRARIES[@]}"; do
        file="${LIBS}/jni/${abi}/${library}"
        # Check 16 KB LOAD alignment, stripped output, and no libc++_shared.so dependency.
        ALIGNMENTS="$("${LLVM}/llvm-readelf" -lW "${file}" | awk '$1 == "LOAD" { print $NF }' | sort -u | tr '\n' ' ')"
        [[ -n "${ALIGNMENTS}" ]] || { echo "${abi} ${library} has no LOAD segment" >&2; exit 1; }
        for alignment in ${ALIGNMENTS}; do
            (( alignment >= 0x4000 )) || { echo "${abi} ${library} is not 16 KB aligned" >&2; exit 1; }
        done
        cmp -s "${file}" "${STRIPPED}/${abi}/${library}" ||
            { echo "${abi} ${library} of the AAR is not the stripped library" >&2; exit 1; }
        NEEDED="$("${LLVM}/llvm-readelf" -dW "${file}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | tr '\n' ' ')"
        [[ "${NEEDED}" != *"libc++_shared.so"* ]] || { echo "${abi} ${library} needs libc++_shared.so" >&2; exit 1; }
        # Compare exported dynamic symbols against Maven Central.
        if ! diff <(exports "${REFERENCE}/jni/${abi}/${library}") <(exports "${file}") > "${LOGS}/exports.diff"; then
            echo "The exported symbols of ${abi} ${library} differ from Maven Central (< Maven Central, > build):" >&2
            head -n 40 "${LOGS}/exports.diff" >&2
            exit 1
        fi
        echo "${abi} ${library}: LOAD alignment ${ALIGNMENTS}; needs ${NEEDED}; $(exports "${file}" | wc -l)" \
            "exported symbols, the same as Maven Central"
    done
done
# Compare class list in classes.jar against Maven Central.
classes() {
    unzip -Z1 "$1" | grep '\.class$' | sort
}
diff <(classes "${REFERENCE}/classes.jar") <(classes "${LIBS}/classes.jar") ||
    { echo "The classes differ from Maven Central (< Maven Central, > build)" >&2; exit 1; }
echo "classes.jar: $(classes "${LIBS}/classes.jar" | wc -l) classes, the same as Maven Central"

{
    echo "ass-kt ${VERSION}, from libass-android ${VERSION}"
    echo "Android NDK ${NDK_VERSION}, CMake ${CMAKE_VERSION}, ${PLATFORM}, build-tools ${BUILD_TOOLS}"
    echo "Linker flags: ${LINKER_FLAGS}"
    echo
    echo "Sources: name, commit, SHA-256 of the git archive tar:"
    for source in "${SOURCES[@]}"; do
        read -r name url commit sha256 folder <<< "${source}"
        echo "${name} ${commit} ${sha256}"
    done
    echo
    echo "GNU build IDs:"
    printf '%s\n' "${BUILD_IDS[@]}"
    echo
    echo "SHA-256:"
    (cd "${OUTPUT}" && sha256sum "${AAR_NAME}.aar" "${AAR_NAME}-symbols.zip" symbols/*/*.so.dbg sources/*.tar.xz)
} > "${RECORD}"
cat "${RECORD}"
echo "Done in $(( ($(date +%s) - START) / 60 )) min $(( ($(date +%s) - START) % 60 )) s. Logs are in ${LOGS}."
