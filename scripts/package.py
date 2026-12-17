"""Helper to repack stripped .so files into an AAR and create deterministic symbol zips.

Usage:
  replace-libs AAR ENTRY=FILE...
    Replaces existing entries (e.g. jni/arm64-v8a/libffmpegJNI.so) in AAR in place,
    preserving all other entries, order, and metadata.
  zip OUT ENTRY=FILE...
    Writes a zip at OUT with sorted entries and a fixed timestamp for reproducible output.
"""
import sys
import zipfile
from pathlib import Path

# Minimum valid DOS timestamp for zip entries.
ZIP_TIME = (1980, 1, 1, 0, 0, 0)


def pairs(arguments: list[str]) -> dict[str, Path]:
    result = {}
    for argument in arguments:
        entry, separator, file = argument.partition("=")
        if not separator or not entry or not file:
            sys.exit(f"Not ENTRY=FILE: {argument}")
        if not Path(file).is_file():
            sys.exit(f"No file {file}")
        result[entry] = Path(file)
    if not result:
        sys.exit("No ENTRY=FILE")
    return result


def replace_libs(aar: Path, replacements: dict[str, Path]) -> None:
    temporary = aar.with_name(aar.name + ".part")
    with zipfile.ZipFile(aar) as source:
        names = set(source.namelist())
        missing = sorted(set(replacements) - names)
        if missing:
            sys.exit(f"{aar} has no {', '.join(missing)}")
        with zipfile.ZipFile(temporary, "w") as target:
            for info in source.infolist():
                replacement = replacements.get(info.filename)
                data = replacement.read_bytes() if replacement else source.read(info)
                target.writestr(info, data, compress_type=info.compress_type)
    temporary.replace(aar)


def write_zip(out: Path, files: dict[str, Path]) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out, "w") as archive:
        for entry in sorted(files):
            info = zipfile.ZipInfo(entry, ZIP_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            archive.writestr(info, files[entry].read_bytes())


def main(argv: list[str]) -> None:
    if len(argv) < 3 or argv[0] not in ("replace-libs", "zip"):
        sys.exit(__doc__)
    command, path, rest = argv[0], Path(argv[1]), argv[2:]
    if command == "replace-libs":
        replace_libs(path, pairs(rest))
    else:
        write_zip(path, pairs(rest))


if __name__ == "__main__":
    main(sys.argv[1:])
