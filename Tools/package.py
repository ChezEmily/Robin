#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Audit and package the core source, Mac app and optional skin separately."""
from hashlib import sha256
from pathlib import Path, PurePosixPath
import os
import plistlib
import re
import stat
import sys
import tempfile
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
INDEX = "Tools/PublicFiles.txt"
VERSION = "1.1.0"
BUILD = "101"
COPYRIGHT = "Copyright © 2026 Chez Emily"
ARCHIVE = f"Robin-{VERSION}-Source.zip"
APP_ARCHIVE = f"Robin-{VERSION}-Mac-local.zip"
SKIN_ARCHIVE = "Robin-Christmas-1.0.0-Source.zip"
APP = "Robin Desktop.app"
EXECUTABLE = "Contents/MacOS/RobinDesktop"
STUDIO = "Resources/chez-emily-product.png"
ASSISTANT = "Build Robin.command"
GUIDE = "Start Here.html"
IMAGES = {f"Docs/Images/{view}-{lang}.png"
          for view in ("notes", "week", "skins", "calendars", "plain", "compact", "quick-entry",
                       "columns", "appearance", "connect", "library", "about") for lang in ("zh", "en")}
DOCS = {"BRAND.md", "README.en.md", "Docs/Skins.md"} | {
    f"Docs/{doc}.{lang}.md" for doc in ("Guide", "ReleaseNotes") for lang in ("zh-Hans", "en")
}
SKIN_SOURCE = {"LICENSE", "Docs/Skins.md", "Tools/ReleaseArt/Drawing.swift"} | {
    "Skins/Christmas/" + name for name in ("README.md", "main.swift", "Stickers.swift", "build.sh")
}
PERMITTED = re.compile(
    r"(?:\.gitignore|README\.md|NOTICE\.md|LICENSE|RELEASE\.md|build\.sh|verify\.sh|"
    r"(?:Sources|Tests)/[A-Za-z0-9]+\.swift|"
    r"Tools/ReleaseArt/(?:Backgrounds|Brand|Drawing|main)\.swift|"
    r"Tools/(?:PublicFiles\.txt|package\.py|distribute\.py|test_distribution\.py|render-art\.sh|check-app\.sh|check-release\.sh)|"
    r"Resources/(?:(?:en|zh-Hans)\.lproj/InfoPlist\.strings|Info\.plist|RobinDesktop\.entitlements))"
)
SENSITIVE = {
    "absolute home path": r"(?:[/]Users[/]|[/]home[/]|[A-Za-z]:\\Users\\)",
    "old identifier": r"Deadline[M]emo|Deadline[A]pp|[/]Memo[/]|[版]本基线|[开]发交接\.md",
    "credential": r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|\b(?:gh[pousr]_|github_pat_|sk-)[\w-]{18,}|AKIA[A-Z0-9]{16}",
    "recording or store dependency": r"itunes[.]apple|music[.]apple|mzstatic[.]com|(?<![*])[.]m4a\b|GetItOn[I]Tunes",
    "live meeting link": r"(?:zoom\.(?:us|com(?:\.cn)?)/j/|meeting\.tencent\.com/dm/)(?!0+\b|000|Example)[\w-]+",
    "live meeting secret": r"[?&](?:pwd|passcode)=(?!Example|000)[\w%-]+",
}
EMAIL = re.compile(r"[\w.+-]+@(?:[\w-]+\.)+[a-zA-Z]{2,}\b", re.ASCII)
SPDX = "SPDX-License-Identifier: GPL-3.0-only"


def require(ok, error):
    if not ok:
        raise SystemExit(error)


def read_regular(name):
    path = ROOT / name
    cursor = ROOT
    for part in PurePosixPath(name).parts:
        cursor = cursor / part
        require(not cursor.is_symlink(), f"Symbolic link blocked: {name}")
    require(path.is_file() and path.stat().st_nlink == 1, f"Expected a regular, unlinked file: {name}")
    data = path.read_bytes()
    require(data, f"Empty file: {name}")
    return data


def check_markers(name, data):
    markers = [str(ROOT), str(Path.home()), "/Us" + "ers/", "Deadline" + "Memo", "mzstatic" + ".com"]
    markers += os.environ.get("ROBIN_PRIVATE_MARKERS", "").splitlines()
    for marker in markers:
        if len(marker.strip()) >= 3:
            require(marker.encode() not in data, f"Embedded path or private marker in {name}")


def check_png(name, data):
    # Screenshots only allow pixel, resolution and standard color chunks. No
    # text, EXIF, timestamps, display-specific ICC profiles or trailing data.
    lengths = {b"IHDR": 13, b"sRGB": 1, b"gAMA": 4, b"cHRM": 32, b"pHYs": 9, b"IEND": 0}
    if name in (STUDIO, "Contents/" + STUDIO):
        # Keep the studio original and its C2PA provenance intact. No other
        # image, including a modified mark, may carry an extra metadata chunk.
        require(sha256(data).hexdigest() == "6ffd0130bfb4f5daeb49eada9d259a40c7c8f215b907c1ddf9e7ac0957a485fc",
                "Review the studio mark before replacing it")
        lengths[b"caBX"] = 21881
    require(data.startswith(b"\x89PNG\r\n\x1a\n"), f"Invalid PNG signature: {name}")
    pixels = zlib.decompressobj()
    seen = set()
    offset = 8
    while offset + 12 <= len(data):
        size = int.from_bytes(data[offset:offset + 4], "big")
        kind = data[offset + 4:offset + 8]
        end = offset + size + 12
        require(end <= len(data), f"Truncated PNG: {name}")
        require(zlib.crc32(data[offset + 4:end - 4]) == int.from_bytes(data[end - 4:end], "big"),
                f"PNG checksum mismatch: {name}")
        require(seen or kind == b"IHDR", f"Missing PNG header: {name}")
        if kind == b"IDAT":
            # Discard decoded pixels in bounded blocks. An extra payload after
            # the compressed stream cannot be hidden inside a valid IDAT CRC.
            block = data[offset + 8:end - 4]
            try:
                while block:
                    pixels.decompress(block, 1 << 20)
                    require(not pixels.unused_data, f"Extra PNG payload: {name}")
                    block = pixels.unconsumed_tail
            except zlib.error:
                raise SystemExit(f"Corrupt PNG image data: {name}") from None
        else:
            require(kind not in seen and lengths.get(kind) == size, f"Unexpected PNG chunk: {name}")
            require(b"IDAT" not in seen or kind == b"IEND", f"Unexpected PNG chunk order: {name}")
        if kind == b"IEND":
            require(end == len(data) and pixels.eof, f"Unexpected PNG end: {name}")
            return
        seen.add(kind)
        offset = end
    raise SystemExit(f"Incomplete PNG: {name}")


def read_file(name):
    data = read_regular(name)
    if name in IMAGES or name == STUDIO:
        check_markers(name, data)
        check_png(name, data)
        return data
    require(b"\0" not in data, f"Binary file: {name}")
    text = data.decode("utf-8")
    if name.endswith((".swift", ".sh", ".py", ".command")):
        require(any(SPDX in line for line in text.splitlines()[:2]), f"Missing SPDX header: {name}")
    if name == "LICENSE":
        require(sha256(data).hexdigest() == "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986",
                "Expected the unmodified GPL v3 text")
    for why, pattern in SENSITIVE.items():
        hit = re.search(pattern, text, re.IGNORECASE)
        if hit:
            raise SystemExit(f"{name}:{text.count(chr(10), 0, hit.start()) + 1}: {why}")
    for hit in EMAIL.finditer(text):
        addr = hit.group().lower()
        example = addr.endswith((".invalid", ".example"))
        require(example and name.startswith("Tests/"), f"{name}: unreviewed email-like string")
    for pattern in os.environ.get("ROBIN_PRIVATE_MARKERS", "").splitlines():
        if pattern.strip():
            require(pattern.casefold() not in text.casefold(), f"{name}: private marker")
    return data


def collect():
    names = read_file(INDEX).decode("utf-8").splitlines()
    require(names == sorted(set(names)), "PublicFiles.txt must be unique and sorted")
    require({"LICENSE", "NOTICE.md", "build.sh", "verify.sh", "README.md", INDEX} <= set(names),
            "Missing license, notice, manifest, README or scripts")
    extras = {ASSISTANT, GUIDE, STUDIO}
    require(extras <= set(names), "Missing introductory guide, build assistant or studio mark")
    require(DOCS | IMAGES <= set(names), "Missing bilingual documentation or screenshots")
    for name in names:
        require(name in extras or name in DOCS or name in IMAGES or PERMITTED.fullmatch(name), f"Disallowed path: {name}")
    for directory in ("Sources", "Tests", "Tools/ReleaseArt"):
        for path in (ROOT / directory).glob("*.swift"):
            require(str(path.relative_to(ROOT)) in names, "Review unlisted Swift files before packaging")
    files = {name: read_file(name) for name in names}
    info = plistlib.loads(files["Resources/Info.plist"])
    expected = {"CFBundleShortVersionString": VERSION, "CFBundleVersion": BUILD,
                "CFBundleIdentifier": "local.chezemily.robin", "CFBundleExecutable": Path(EXECUTABLE).name,
                "CFBundleName": APP[:-4], "CFBundleDisplayName": APP[:-4], "NSHumanReadableCopyright": COPYRIGHT}
    require(all(info.get(k) == v for k, v in expected.items()), "App metadata does not match the source release")
    require(COPYRIGHT.encode() in files["NOTICE.md"], "Missing studio copyright")
    page = files[GUIDE].decode()
    require(ARCHIVE in page and APP in page, "Rebuild the offline guide for this release")
    require(set(re.findall(r'<img [^>]*src="([^"]+)"', page)) == IMAGES | {STUDIO},
            "Offline guide must use the packaged images")
    for name in ("README.md", "README.en.md"):
        text = files[name].decode()
        require(all(label in text for label in (STUDIO, "Chez Emily", ASSISTANT, GUIDE, "BRAND.md", ARCHIVE, APP)),
                f"Missing branding or onboarding in {name}")
    for lang, suffix in (("zh", "zh-Hans"), ("en", "en")):
        guide = files[f"Docs/Guide.{suffix}.md"].decode()
        for image in IMAGES:
            if image.endswith("-" + lang + ".png"):
                require("](" + image[5:] + ")" in guide, "Guide missing screenshot: " + image)
    return files


def package(files, archive_name, prefix="Robin"):
    output = ROOT / "Build" / "Release"
    require(not output.is_symlink() and not output.parent.is_symlink(), "Refusing a linked output folder")
    output.mkdir(parents=True, exist_ok=True)
    # Reuse the audited bytes, never walk a directory again during export.
    entries = {}
    for name in sorted(files):
        executable = name == EXECUTABLE or name.endswith((".sh", ".py", ".command"))
        mode = stat.S_IFREG | (0o755 if executable else 0o644)
        entries[f"{prefix}/{name}"] = (mode, files[name])
    with tempfile.TemporaryDirectory(dir=output) as scratch:
        archive = Path(scratch) / archive_name
        with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for name, (mode, data) in entries.items():
                item = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                item.create_system = 3
                item.external_attr = mode << 16
                z.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        with zipfile.ZipFile(archive) as z:
            require(not z.comment and z.namelist() == list(entries), "ZIP list mismatch")
            for item in z.infolist():
                mode, data = entries[item.filename]
                require(not item.extra and not item.comment and item.external_attr >> 16 == mode,
                        "Unexpected ZIP metadata or permissions")
                require(z.read(item) == data, "ZIP data mismatch")
        checksum = archive.with_suffix(".zip.sha256")
        checksum.write_text(sha256(archive.read_bytes()).hexdigest() + "  " + archive_name + "\n", encoding="utf-8")
        archive.replace(output / archive_name)
        checksum.replace(output / checksum.name)
    print(f"PASS {len(files)} reviewed files, validated Build/Release/{archive_name} and SHA-256")


def audit_app():
    bundle = ROOT / "Build" / APP
    require(not bundle.parent.is_symlink() and not bundle.is_symlink() and bundle.is_dir(),
            "Missing app or linked build path")
    names = {Path(STUDIO).name, "AppIcon.icns", "LICENSE", "NOTICE.md", "BRAND.md", "en.lproj/InfoPlist.strings", "zh-Hans.lproj/InfoPlist.strings"}
    names.update(f"Robin{state}{suffix}.png" for state in ("Visible", "Hidden") for suffix in ("", "@2x"))
    names.update(f"WeekBackgrounds/{group}{index}.png" for group in "ABCDEF" for index in "12")
    expected = {"Contents/Info.plist", EXECUTABLE, "Contents/_CodeSignature/CodeResources"}
    expected.update(f"Contents/Resources/{name}" for name in names)
    directories = {str(parent) for name in expected for parent in PurePosixPath(name).parents}
    actual = set()
    for path in bundle.rglob("*"):
        require(not path.is_symlink(), "Unexpected symlink in bundle")
        name = path.relative_to(bundle).as_posix()
        if path.is_dir():
            require(name in directories, f"Unexpected bundle directory: {name}")
        else:
            actual.add(name)
    require(actual == expected, f"Unexpected app contents: {sorted(actual ^ expected)}")
    require((bundle / EXECUTABLE).stat().st_mode & stat.S_IXUSR, "Main binary is not executable")
    files = {}
    for name in sorted(expected):
        data = read_regular(f"Build/{APP}/{name}")
        check_markers(name, data)
        if name.endswith(".png"):
            check_png(name, data)
        files[name] = data
    declarations = {
        "Contents/Info.plist": "Resources/Info.plist",
        "Contents/Resources/LICENSE": "LICENSE",
        "Contents/Resources/NOTICE.md": "NOTICE.md",
        "Contents/Resources/BRAND.md": "BRAND.md",
        "Contents/" + STUDIO: STUDIO,
    }
    for locale in ("en", "zh-Hans"):
        path = f"Resources/{locale}.lproj/InfoPlist.strings"
        declarations["Contents/" + path] = path
    for target, source in declarations.items():
        require(files[target] == read_file(source), f"Mismatched bundle declaration: {source}")
    print(f"PASS {len(files)} expected bundle files, generated resources and license notices")
    return files


if __name__ == "__main__":
    args = sys.argv[1:]
    require(args in ([], ["--check"], ["--check-app"], ["--app-zip"], ["--skin-source"]),
            "Usage: python3 Tools/package.py [--check|--check-app|--app-zip|--skin-source]")
    if args == ["--skin-source"]:
        skin = {name: read_file(name) for name in sorted(SKIN_SOURCE)}
        require(COPYRIGHT.encode() in skin["Skins/Christmas/README.md"], "Missing skin copyright")
        package(skin, SKIN_ARCHIVE, "Robin-Christmas")
    elif args in (["--check-app"], ["--app-zip"]):
        app = audit_app()
        if args == ["--app-zip"]:
            package(app, APP_ARCHIVE, APP)
    else:
        source = collect()
        if args == ["--check"]:
            print(f"PASS {len(source)} source files, privacy rules and license check")
        else:
            package(source, ARCHIVE)
