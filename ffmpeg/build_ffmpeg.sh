#!/usr/bin/env bash
# Build the Media3 FFmpeg audio decoder AAR (LGPL FFmpeg) on Linux x86_64 or WSL 2.
#
# Usage: bash ffmpeg/build_ffmpeg.sh
# Outputs go to out/ffmpeg/ (AAR, detached .so.dbg symbols + zip, and build.txt).
# Work directory defaults to ~/cinelle-ffmpeg (override with CINELLE_FFMPEG_WORK;
# must live on the Linux filesystem, not /mnt/c). See ffmpeg/README.md for details.
set -euo pipefail

FFMPEG_VERSION="7.1.5"
FFMPEG_SHA256="de668509caf9e35e3cd162473441fdb29538c6d96ed080292b3cf9e6fc5d558f"
MEDIA3_TAG="1.11.1"
MEDIA3_COMMIT="8c6678b657ede1e7883fc164ef73ed483c7796c3"
CMDLINE_TOOLS_ZIP="commandlinetools-linux-13114758_latest.zip"
CMDLINE_TOOLS_SHA256="7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee"
# NDK r26b per Media3's decoder_ffmpeg README.
NDK_VERSION="26.1.10909125"
CMAKE_VERSION="3.22.1"
PLATFORM="android-36"
BUILD_TOOLS="36.0.0"
# Media3 decoder_ffmpeg minSdk.
ANDROID_API=23
DECODERS=(ac3 eac3 truehd mlp dca flac alac)
ABIS=(armeabi-v7a arm64-v8a x86_64)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="${ROOT}/out/ffmpeg"
AAR_NAME="media3-decoder-ffmpeg-${MEDIA3_TAG}"
AAR_OUT="${OUTPUT}/${AAR_NAME}.aar"
SYMBOLS_DIR="${OUTPUT}/symbols"
SYMBOLS_ZIP="${OUTPUT}/${AAR_NAME}-symbols.zip"
RECORD="${OUTPUT}/build.txt"
WORK="${CINELLE_FFMPEG_WORK:-${HOME}/cinelle-ffmpeg}"
DOWNLOADS="${WORK}/downloads"
SDK="${WORK}/android-sdk"
MEDIA="${WORK}/media-${MEDIA3_TAG}"
MODULE="${MEDIA}/libraries/decoder_ffmpeg"
LOGS="${WORK}/logs"

case "${WORK}" in
    /mnt/*) echo "Put the work folder on the Linux file system, not ${WORK}" >&2; exit 1 ;;
esac
for tool in curl git unzip make sha256sum python3 java; do
    command -v "${tool}" > /dev/null || { echo "${tool} is not on PATH" >&2; exit 1; }
done
mkdir -p "${DOWNLOADS}" "${LOGS}"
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

echo "== Media3 ${MEDIA3_TAG} in ${MEDIA}"
if [[ ! -d "${MEDIA}/.git" ]]; then
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "${MEDIA3_TAG}" \
        https://github.com/androidx/media.git "${MEDIA}"
fi
ACTUAL_COMMIT="$(git -C "${MEDIA}" rev-parse HEAD)"
if [[ "${ACTUAL_COMMIT}" != "${MEDIA3_COMMIT}" ]]; then
    echo "Media3 is at ${ACTUAL_COMMIT}, not ${MEDIA3_COMMIT}" >&2
    exit 1
fi

echo "== FFmpeg ${FFMPEG_VERSION} static libraries"
fetch "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" "${FFMPEG_SHA256}"
FFMPEG_SRC="${MODULE}/src/main/jni/ffmpeg"
rm -rf "${FFMPEG_SRC}"
mkdir -p "${FFMPEG_SRC}"
tar -xJf "${DOWNLOADS}/ffmpeg-${FFMPEG_VERSION}.tar.xz" -C "${FFMPEG_SRC}" --strip-components=1
# Media3's script builds all 4 ABIs; Gradle filters to ABIS below.
(cd "${MODULE}/src/main/jni" && ./build_ffmpeg.sh "${MODULE}/src/main" "${NDK}" linux-x86_64 "${ANDROID_API}" \
    "${DECODERS[@]}") > "${LOGS}/ffmpeg.log" 2>&1 || { tail -n 40 "${LOGS}/ffmpeg.log" >&2; exit 1; }
grep -E "^License:" "${LOGS}/ffmpeg.log" | sort -u || true
# config.h reflects the last ABI built (x86_64).
grep -h "FFMPEG_CONFIGURATION" "${FFMPEG_SRC}/config.h"
LICENSE_DEFINE="$(grep -h "FFMPEG_LICENSE" "${FFMPEG_SRC}/config.h")"
echo "${LICENSE_DEFINE}"
[[ "${LICENSE_DEFINE}" == *'"LGPL version 2.1 or later"'* ]] || { echo "FFmpeg is not LGPL" >&2; exit 1; }
# Verify COPYING.LGPLv2.1 matches the tarball.
cmp -s "${FFMPEG_SRC}/COPYING.LGPLv2.1" "${ROOT}/ffmpeg/COPYING.LGPLv2.1" ||
    { echo "ffmpeg/COPYING.LGPLv2.1 differs from the one of FFmpeg ${FFMPEG_VERSION}" >&2; exit 1; }

echo "== Extension AAR"
# Apply NDK version, ABI filters, and 16 KB page alignment via init script so Media3 stays unmodified.
# NDK r26b defaults to 4 KB pages; Play requires 16 KB on 64-bit ABIs. NDK defaults keep -Wl,--build-id=sha1.
INIT="${WORK}/cinelle-ffmpeg.init.gradle"
LINKER_FLAGS="-Wl,-z,max-page-size=16384"
ABI_LIST="$(printf "'%s', " "${ABIS[@]}")"
ABI_LIST="${ABI_LIST%, }"
cat > "${INIT}" << EOF
allprojects {
    if (path == ':lib-decoder-ffmpeg') {
        pluginManager.withPlugin('com.android.library') {
            def android = extensions.getByName('android')
            android.ndkVersion = '${NDK_VERSION}'
            android.defaultConfig.ndk.abiFilters.addAll([${ABI_LIST}])
            android.defaultConfig.externalNativeBuild.cmake.arguments.add('-DCMAKE_SHARED_LINKER_FLAGS=${LINKER_FLAGS}')
        }
    }
}
EOF
# AGP errors if ANDROID_SDK_ROOT points to a different SDK (e.g. on GitHub runners).
(cd "${MEDIA}" && unset ANDROID_SDK_ROOT && ANDROID_HOME="${SDK}" ./gradlew --no-daemon --console=plain --init-script "${INIT}" \
    :lib-decoder-ffmpeg:assembleRelease) > "${LOGS}/gradle.log" 2>&1 || { tail -n 40 "${LOGS}/gradle.log" >&2; exit 1; }
AAR="$(find "${MODULE}" -path '*outputs/aar/*release.aar' | head -n 1)"
[[ -n "${AAR}" ]] || { echo "No release AAR under ${MODULE}" >&2; exit 1; }

rm -rf "${OUTPUT}"
mkdir -p "${OUTPUT}"
cp "${AAR}" "${AAR_OUT}"
LIBS="${WORK}/aar-libs"
rm -rf "${LIBS}"
unzip -q "${AAR_OUT}" 'jni/*' -d "${LIBS}"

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
    UNSTRIPPED="$(find "${MODULE}" -path "*merged_native_libs/release/*/lib/${abi}/libffmpegJNI.so" | head -n 1)"
    [[ -n "${UNSTRIPPED}" ]] || { echo "No unstripped ${abi} libffmpegJNI.so under ${MODULE}" >&2; exit 1; }
    EXPECTED="$(build_id "${LIBS}/jni/${abi}/libffmpegJNI.so")"
    [[ -n "${EXPECTED}" ]] || { echo "The ${abi} libffmpegJNI.so of the AAR has no GNU build ID" >&2; exit 1; }
    [[ "$(build_id "${UNSTRIPPED}")" == "${EXPECTED}" ]] ||
        { echo "${UNSTRIPPED} is not the link of the ${abi} libffmpegJNI.so in the AAR" >&2; exit 1; }
    # Split out detached DWARF symbols (matched by GNU build ID in Play Console) and link via .gnu_debuglink.
    mkdir -p "${SYMBOLS_DIR}/${abi}" "${STRIPPED}/${abi}"
    DEBUG="${SYMBOLS_DIR}/${abi}/libffmpegJNI.so.dbg"
    LIBRARY="${STRIPPED}/${abi}/libffmpegJNI.so"
    "${LLVM}/llvm-objcopy" --only-keep-debug "${UNSTRIPPED}" "${DEBUG}"
    "${LLVM}/llvm-strip" --strip-unneeded -o "${LIBRARY}" "${UNSTRIPPED}"
    "${LLVM}/llvm-objcopy" --add-gnu-debuglink="${DEBUG}" "${LIBRARY}"
    # Sanity-check DWARF presence, stripped output, and matching build IDs.
    [[ "$("${LLVM}/llvm-readelf" -SW "${DEBUG}" 2> /dev/null)" == *" .debug_info "* ]] ||
        { echo "${DEBUG} has no .debug_info" >&2; exit 1; }
    SECTIONS="$("${LLVM}/llvm-readelf" -SW "${LIBRARY}")"
    [[ "${SECTIONS}" != *" .debug_"* ]] || { echo "The stripped ${abi} library has debug sections" >&2; exit 1; }
    [[ "${SECTIONS}" == *" .gnu_debuglink "* ]] || { echo "The stripped ${abi} library has no .gnu_debuglink" >&2; exit 1; }
    [[ "$(build_id "${LIBRARY}")" == "${EXPECTED}" && "$(build_id "${DEBUG}")" == "${EXPECTED}" ]] ||
        { echo "The build IDs of the ${abi} library and its .so.dbg differ" >&2; exit 1; }
    echo "${abi}: build ID ${EXPECTED}; $(stat -c %s "${LIBRARY}") bytes; $(stat -c %s "${DEBUG}") bytes of debug info"
    REPLACEMENTS+=("jni/${abi}/libffmpegJNI.so=${LIBRARY}")
    SYMBOL_FILES+=("${abi}/libffmpegJNI.so.dbg=${DEBUG}")
    BUILD_IDS+=("${abi} ${EXPECTED}")
done
python3 -I "${ROOT}/scripts/package.py" replace-libs "${AAR_OUT}" "${REPLACEMENTS[@]}"
python3 -I "${ROOT}/scripts/package.py" zip "${SYMBOLS_ZIP}" "${SYMBOL_FILES[@]}"

echo "Native libraries:"
unzip -l "${AAR_OUT}" | grep -o 'jni/.*\.so'
# Verify 16 KB LOAD alignment and stripped binaries inside the final AAR.
rm -rf "${LIBS}"
unzip -q "${AAR_OUT}" 'jni/*' -d "${LIBS}"
for library in "${LIBS}"/jni/*/*.so; do
    ALIGNMENTS="$("${LLVM}/llvm-readelf" -lW "${library}" | awk '$1 == "LOAD" { print $NF }' | sort -u | tr '\n' ' ')"
    echo "${library#"${LIBS}/"}: LOAD alignment ${ALIGNMENTS}"
    [[ -n "${ALIGNMENTS}" ]] || { echo "${library#"${LIBS}/"} has no LOAD segment" >&2; exit 1; }
    for alignment in ${ALIGNMENTS}; do
        (( alignment >= 0x4000 )) || { echo "${library#"${LIBS}/"} is not 16 KB aligned" >&2; exit 1; }
    done
    abi="$(basename "$(dirname "${library}")")"
    cmp -s "${library}" "${STRIPPED}/${abi}/libffmpegJNI.so" ||
        { echo "${library#"${LIBS}/"} is not the stripped library" >&2; exit 1; }
done

{
    echo "FFmpeg ${FFMPEG_VERSION}, SHA-256 ${FFMPEG_SHA256}"
    echo "Media3 ${MEDIA3_TAG}, commit ${MEDIA3_COMMIT}"
    echo "Android NDK ${NDK_VERSION}, CMake ${CMAKE_VERSION}, ${PLATFORM}, build-tools ${BUILD_TOOLS}, API ${ANDROID_API}"
    echo "Decoders: ${DECODERS[*]}"
    echo "${LICENSE_DEFINE}"
    echo
    echo "GNU build IDs of libffmpegJNI.so:"
    printf '%s\n' "${BUILD_IDS[@]}"
    echo
    echo "SHA-256:"
    (cd "${OUTPUT}" && sha256sum "${AAR_NAME}.aar" "${AAR_NAME}-symbols.zip" symbols/*/libffmpegJNI.so.dbg)
} > "${RECORD}"
cat "${RECORD}"
echo "Done in $(( ($(date +%s) - START) / 60 )) min $(( ($(date +%s) - START) % 60 )) s. Logs are in ${LOGS}."
