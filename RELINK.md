# Relinking native libraries in Cinelle

This guide walks through replacing `libffmpegJNI.so` or `libass.so` (along with `libasskt.so`) in a Cinelle install on your own Android device, using libraries rebuilt from this repo.

Google Play delivers Cinelle as split APKs (a base APK plus per-ABI and density/language splits). Replacing a native library means pulling the splits, swapping the `.so` inside the ABI split, realigning and re-signing every split with your own key, and installing them together over `adb`.

## Things to know first

- **All splits must share one signature.** Sign every split APK with your own key (even the ones you didn't touch) and install them together with `adb install-multiple`. Installing a subset will fail.
- **Uninstall the Play Store copy first.** Android won't overwrite an app signed with a different key, so uninstalling clears local app data (you'll need to sign in to Plex again).
- **Sideloading via `adb` bypasses developer verification.** Re-signed builds count as unregistered under Android developer verification, which doesn't apply to `adb` installs.

## Requirements

Commands below assume Linux x86_64 or WSL 2 (Ubuntu):

- Build prerequisites from [README.md](README.md#building-locally)
- `adb` (Android SDK platform-tools; installed at `~/cinelle-ffmpeg/android-sdk/platform-tools` if you ran `build_ffmpeg.sh`)
- `zipalign` and `apksigner` (Android SDK build-tools 36.0.0; `~/cinelle-ffmpeg/android-sdk/build-tools/36.0.0`)
- `keytool` (from JDK), `zip`, `unzip`, `readelf`
- `bundletool` 1.18.3 (only if starting from an `.aab` instead of an existing install): `https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar` (`SHA-256: a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29`)

Enable USB or network debugging on the device, then set up a working directory:

```sh
SDK=~/cinelle-ffmpeg/android-sdk
export PATH="$SDK/platform-tools:$SDK/build-tools/36.0.0:$PATH"
PACKAGE=app.cinelle
mkdir -p ~/cinelle-relink && cd ~/cinelle-relink
```

**WSL 2 note:** WSL 2 can't access USB devices directly. Either connect over network debugging (`adb connect <ip>:<port>`, stopping Windows `adb` first with `adb kill-server` if it's running), or run the `adb` commands in steps 2, 6, and 7 from Windows PowerShell and copy the APKs between Windows and WSL.

## 1. Build the library

From this repo's root:

```sh
bash ffmpeg/build_ffmpeg.sh
bash ass-kt/build_ass_kt.sh
```

If you want to patch or update an upstream source, edit the script (update the pinned version/commit and SHA-256, or apply a `patch` after extraction) before running it.

Outputs:

- `out/ffmpeg/media3-decoder-ffmpeg-1.11.1.aar` (`jni/<abi>/libffmpegJNI.so`)
- `out/ass-kt/ass-kt-0.5.1.aar` (`jni/<abi>/libass.so` and `jni/<abi>/libasskt.so`)

When replacing `libass.so`, replace `libasskt.so` from the same AAR as well so both binaries stay in sync.

## 2. Pull the split APKs

Pull all splits from the installed app:

```sh
mkdir -p splits
for path in $(adb shell pm path "$PACKAGE" | sed 's/^package://' | tr -d '\r'); do
    adb pull "$path" "splits/$(basename "$path")"
done
ls splits
```

You should see `base.apk`, a `split_config.<abi>.apk` (e.g. `split_config.arm64_v8a.apk`), and possibly density/language splits.

*(If you're starting from an `.aab` instead of an installed app, generate the splits with `bundletool`:)*

```sh
curl -fLO https://github.com/google/bundletool/releases/download/1.18.3/bundletool-all-1.18.3.jar
echo "a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29  bundletool-all-1.18.3.jar" | sha256sum -c

java -jar bundletool-all-1.18.3.jar build-apks --bundle=app.aab --output=app.apks --connected-device
unzip -q app.apks -d apks
mkdir -p splits && cp apks/splits/*.apk splits/
```

*(If `adb` is only on another host, run `java -jar bundletool-all-1.18.3.jar get-device-spec --output=device.json` on that host, copy `device.json` over, and pass `--device-spec=device.json` instead of `--connected-device`.)*

## 3. Locate the ABI split

Check which split contains the `.so` files:

```sh
for apk in splits/*.apk; do echo "$apk"; unzip -v "$apk" | grep '\.so$'; done
```

Point `SPLIT` and `ABI` at the matching split:

```sh
SPLIT=splits/split_config.arm64_v8a.apk
ABI=arm64-v8a
```

Notice the `.so` entries are `Stored` (uncompressed). Android loads them directly from the APK and expects 16 KB page alignment; steps 4 and 5 preserve both.

## 4. Swap in the rebuilt libraries

Point `REPO` at your clone of this repo, extract only the libraries you rebuilt, and pack them back uncompressed (`zip -0`):

```sh
REPO=~/cinelle-native-libs
rm -rf new && mkdir -p "new/lib/$ABI"
unzip -p "$REPO/out/ffmpeg/media3-decoder-ffmpeg-1.11.1.aar" "jni/$ABI/libffmpegJNI.so" > "new/lib/$ABI/libffmpegJNI.so"
unzip -p "$REPO/out/ass-kt/ass-kt-0.5.1.aar" "jni/$ABI/libass.so" > "new/lib/$ABI/libass.so"
unzip -p "$REPO/out/ass-kt/ass-kt-0.5.1.aar" "jni/$ABI/libasskt.so" > "new/lib/$ABI/libasskt.so"
(cd new && zip -0 -X "../$SPLIT" lib/"$ABI"/*.so)
unzip -v "$SPLIT" | grep '\.so$'
```

Confirm the updated `.so` files still show as `Stored` with their new sizes.

## 5. Align and sign every split

Generate a signing key (once):

```sh
keytool -genkeypair -keystore relink.keystore -alias relink -keyalg RSA -keysize 4096 -validity 10000 \
    -dname "CN=relink"
```

Align (16 KB for `.so` files) and sign every split:

```sh
mkdir -p signed
for apk in splits/*.apk; do
    name=$(basename "$apk")
    zipalign -f -P 16 4 "$apk" "signed/aligned-$name"
    apksigner sign --ks relink.keystore --ks-key-alias relink --lib-page-alignment 16384 \
        --out "signed/$name" "signed/aligned-$name"
    rm "signed/aligned-$name"
    zipalign -c -v -P 16 4 "signed/$name" | tail -n 1
    apksigner verify --print-certs "signed/$name" | grep 'certificate SHA-256'
done
```

Every split should print `Verification successful` and the same certificate SHA-256.

## 6. Reinstall

```sh
adb uninstall "$PACKAGE"
adb install-multiple signed/*.apk
```

## 7. Verify

Pull the installed split back and compare the GNU Build IDs against `out/<library>/build.txt`:

```sh
mkdir -p installed
for path in $(adb shell pm path "$PACKAGE" | sed 's/^package://' | tr -d '\r'); do
    adb pull "$path" "installed/$(basename "$path")"
done
for apk in installed/*.apk; do
    for lib in libffmpegJNI.so libass.so libasskt.so; do
        if unzip -l "$apk" "lib/$ABI/$lib" > /dev/null 2>&1; then
            unzip -p "$apk" "lib/$ABI/$lib" > "installed/$lib"
            echo "$lib $(readelf -n "installed/$lib" | grep 'Build ID')"
        fi
    done
done
```

Launch Cinelle and test an ASS subtitle track (for `libass.so`) or an audio track decoded by FFmpeg such as TrueHD without passthrough (for `libffmpegJNI.so`).

To go back to the store build later, run `adb uninstall "$PACKAGE"` and reinstall from Google Play.
