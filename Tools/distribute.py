#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Direct Mac distribution. Rehearsal never submits or uses a signing identity."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
import zipfile

import package

ROOT = package.ROOT
JOBS = ROOT / "Build" / "Distribution"
DEMO = "org.example.robin.rehearsal"
LOCAL = "local.chezemily.robin"
BINARY = "RobinDesktop"
RIGHTS = "Resources/RobinDesktop.entitlements"
ENTITLEMENT = "com.apple.security.personal-information.calendars"
TOOLS = ("codesign", "security", "xcrun", "ditto", "swiftc", "plutil", "syspolicy_check", "spctl")
ENV = dict(os.environ, PATH="/usr/bin:/bin:/usr/sbin:/sbin", LC_ALL="C")
ENV.pop("CODESIGN_ALLOCATE", None)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def command(*args, cwd=ROOT, env=ENV, capture=False):
    return subprocess.run(args, cwd=cwd, env=env, check=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def identity_list():
    raw = command("security", "find-identity", "-v", "-p", "codesigning", capture=True).decode()
    return re.findall(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"Developer ID Application: .+ \(([A-Z0-9]{10})\)"', raw, re.M)


def tools():
    for name in TOOLS:
        require(shutil.which(name, path=ENV["PATH"]), "Unavailable tool: " + name)
    for name in ("notarytool", "stapler"):
        command("xcrun", "--find", name, capture=True)
    require(plistlib.loads(package.read_file(RIGHTS)) == {ENTITLEMENT: True},
            "Review the calendar entitlement before signing.")


def metadata(bundle, version, build, team):
    require(re.fullmatch(r"[a-zA-Z][A-Za-z0-9-]*(?:\.[a-zA-Z][A-Za-z0-9-]*){2,}", bundle)
            and len(bundle) <= 150 and not bundle.lower().startswith(("local.", "com.example.", "org.example.", "net.example.", "com.apple."))
            and not bundle.lower().endswith((".development", ".rehearsal", ".dev")),
            "Use a distinct reverse-DNS bundle identifier controlled by the publisher.")
    require(re.fullmatch(r"[1-9][0-9]{0,3}\.[0-9]{1,2}\.[0-9]{1,2}", version)
            and re.fullmatch(r"[1-9][0-9]{0,3}", build), "Expected X.Y.Z version and a positive build number.")
    require(re.fullmatch("[A-Z0-9]{10}", team), "A ten-character Team ID is required.")
    return dict(bundle=bundle, version=version, build=build, team=team)


def rename_bundle(app, config):
    demo = config["bundle"] == DEMO
    if not demo:
        metadata(**config)
    en, zh = ("Robin Rehearsal", "知更演练版") if demo else ("Robin Desktop", "知更")
    target = app.with_name(en + ".app")
    require(app.name == package.APP and app.is_dir() and not app.is_symlink()
            and (target == app or not (target.exists() or target.is_symlink())),
            "Expected a clean source build and an unused destination.")
    contents = app / "Contents"
    plist = contents / "Info.plist"
    binary = contents / "MacOS" / BINARY
    require(not any(p.is_symlink() for p in app.rglob("*"))
            and binary.is_file() and os.access(binary, os.X_OK), "Missing executable or linked bundle content.")
    info = plistlib.loads(plist.read_bytes())
    require(info.get("CFBundleIdentifier") == LOCAL and info.get("CFBundleExecutable") == BINARY
            and "RobinDistribution" not in info, "Expected the unmodified source-build identity.")
    info.update(CFBundleIdentifier=config["bundle"],
                CFBundleName=en, CFBundleDisplayName=en, RobinDistribution=True,
                CFBundleShortVersionString=config["version"], CFBundleVersion=config["build"])
    plist.write_bytes(plistlib.dumps(info))
    for lang, name in (("zh-Hans", zh), ("en", en)):
        path = contents / "Resources" / (lang + ".lproj") / "InfoPlist.strings"
        strings = plistlib.loads(command("plutil", "-convert", "xml1", "-o", "-", path, capture=True))
        require(strings.get("NSCalendarsFullAccessUsageDescription"), "Missing calendar disclosure.")
        strings.update(CFBundleName=name, CFBundleDisplayName=name)
        path.write_bytes(plistlib.dumps(strings, fmt=plistlib.FMT_BINARY))
    # The release and source builds share their filename, never their identity.
    return app if target == app else app.rename(target)


def check_signature(app, config):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    bundle, team = config["bundle"], config["team"]
    require(info.get("RobinDistribution") is True and info["CFBundleIdentifier"] == bundle
            and info["CFBundleExecutable"] == BINARY and info["CFBundleVersion"] == config["build"]
            and info["CFBundleShortVersionString"] == config["version"], "Unexpected bundle metadata.")
    command("codesign", "--verify", "--strict", app)
    details = subprocess.run(["codesign", "-dvvv", app], env=ENV, capture_output=True,
                             text=True, check=True).stderr
    require(re.search(r"flags=.*\bruntime\b", details), "Missing Hardened Runtime.")
    rights = plistlib.loads(command("codesign", "-d", "--entitlements", "-", "--xml", app, capture=True))
    require(rights == {ENTITLEMENT: True}, "Unexpected entitlements.")
    if bundle == DEMO:
        require("Signature=adhoc" in details and not team, "Rehearsal must be ad hoc.")
        return
    metadata(bundle, config["version"], config["build"], team)
    require("Signature=adhoc" not in details and "\nTimestamp=" in details
            and "Authority=Developer ID Application:" in details
            and "\nTeamIdentifier=" + team + "\n" in details, "Missing Developer ID, Team ID or secure timestamp.")
    requirement = ('anchor apple generic and identifier "' + bundle +
                   '" and certificate leaf[subject.OU] = "' + team +
                   '" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists')
    command("codesign", "--verify", "--strict", "-R", requirement, app)


def isolated_launch(app):
    with tempfile.TemporaryDirectory(prefix="RobinCheck.") as tmp:
        home = Path(tmp) / "home"
        home.mkdir()
        env = dict(ENV, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=tmp + "/")
        token = str(uuid.uuid4())
        for phase in ("write", "read"):
            command(app / "Contents/MacOS" / BINARY, "--isolated-check", phase, token, env=env)


def archive(app, target):
    require(not target.exists(), "Archive already exists.")
    command("ditto", "-c", "-k", "--keepParent", "--norsrc", "--noextattr", "--noqtn", app, target)
    with zipfile.ZipFile(target) as z:
        files = {app.name + "/" + p.relative_to(app).as_posix(): p for p in app.rglob("*") if p.is_file()}
        payload = [i.filename for i in z.infolist() if not i.is_dir()]
        require(len(payload) == len(files) and set(payload) == set(files), "Unexpected archive contents.")
        for name, path in files.items():
            require(not path.is_symlink() and z.read(name) == path.read_bytes(), "Archive changed a signed file.")


def unpack(archive_file, parent, config):
    command("ditto", "-x", "-k", archive_file, parent)
    apps = list(parent.glob("*.app"))
    require(len(apps) == 1 and not apps[0].is_symlink(), "Expected one app.")
    check_signature(apps[0], config)
    return apps[0]


def write_state(job, state):
    temp = job / "state.tmp"
    temp.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    temp.replace(job / "state.json")


def prepare(config, identity=None):
    """Compile only reviewed bytes. Never reuse an installed app or a prior build."""
    tools()
    files = package.collect()
    demo = config["bundle"] == DEMO
    require(demo == (identity is None), "Signing mode mismatch.")
    require(not JOBS.is_symlink() and not JOBS.parent.is_symlink(), "Linked build directory.")
    JOBS.mkdir(parents=True, exist_ok=True)
    job = Path(tempfile.mkdtemp(prefix="rehearsal-" if demo else "signed-", dir=JOBS))
    print("Run:", job.name, flush=True)
    with tempfile.TemporaryDirectory(dir=job) as working:
        clean = Path(working)
        for name, data in files.items():
            target = clean / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            if target.suffix in (".py", ".sh", ".command"):
                target.chmod(0o755)
        command("python3", "Tools/package.py", cwd=clean)
        source = job / "Source.zip"
        shutil.move(clean / "Build/Release" / package.ARCHIVE, source)
        command("./build.sh", cwd=clean)
        command("python3", "Tools/package.py", "--check-app", cwd=clean)
        app = rename_bundle(clean / "Build" / package.APP, config)
        command("codesign", "--force", "--sign", identity or "-", "--options", "runtime",
                "--timestamp=none" if demo else "--timestamp",
                "--entitlements", clean / RIGHTS, app)
        check_signature(app, config)
        zipped = job / ("Rehearsal.zip" if demo else "Submission.zip")
        archive(app, zipped)
        isolated_launch(unpack(zipped, clean / "roundtrip", config))
        state = dict(config=config, source=digest(source), payload=digest(zipped),
                     phase="rehearsal" if demo else "signed")
        write_state(job, state)
    if demo:
        print("PASS isolated rehearsal only. No Developer ID, submission, ticket or public artifact.")
    else:
        print("Signed and checked locally. No Apple notarization submission yet.")


def load_signed(name):
    require(re.fullmatch(r"signed-[a-z0-9_]+", name), "Expected a signed run name.")
    job = JOBS / name
    require(job.is_dir() and not any(p.is_symlink() for p in (JOBS.parent, JOBS, job, job / "state.json",
                                                            job / "Submission.zip", job / "Source.zip")),
            "Invalid signed run directory.")
    state = json.loads((job / "state.json").read_text())
    metadata(**state["config"])
    require(digest(job / "Submission.zip") == state["payload"] and digest(job / "Source.zip") == state["source"],
            "The source or submitted ZIP changed. Stop and investigate.")
    return job, state


def notary(action, profile, *args):
    require(profile.strip() and not profile.startswith("-"), "Supply a Keychain profile name.")
    return command("xcrun", "notarytool", action, *args, "--keychain-profile", profile,
                   "--output-format", "json", capture=True)


def submit(name, profile):
    job, state = load_signed(name)
    require(state["phase"] == "signed", "Already attempted. Check notarytool history before doing anything else.")
    require(profile.strip() and not profile.startswith("-"), "Invalid Keychain profile name.")
    with tempfile.TemporaryDirectory(dir=job) as tmp:
        unpack(job / "Submission.zip", Path(tmp), state["config"])
    state["phase"] = "submitting"
    write_state(job, state)
    reply = notary("submit", profile, job / "Submission.zip", "--no-wait")
    (job / "submit.json").write_bytes(reply)
    state.update(phase="submitted", submission=str(uuid.UUID(json.loads(reply)["id"])))
    write_state(job, state)
    print("Submitted to Apple. Run finish with the same run name and profile.")


def check_ticket(app, config):
    check_signature(app, config)
    command("xcrun", "stapler", "validate", app)
    command("syspolicy_check", "distribution", app)
    command("spctl", "--assess", "--type", "execute", "--verbose=2", app)


def accepted(info, log, state):
    require(info.get("status") == "Accepted" and log.get("status") == "Accepted"
            and str(info.get("id")).lower() == state["submission"]
            and str(log.get("jobId")).lower() == state["submission"]
            and str(log.get("sha256")).lower() == state["payload"], "Not an accepted ticket for this exact ZIP.")
    require(not log.get("issues"), "Review Apple log warnings before distribution.")


def finish(name, profile, recover=None):
    job, state = load_signed(name)
    if recover:
        require(state["phase"] == "submitting", "Only recover an interrupted submission.")
        state.update(phase="submitted", submission=str(uuid.UUID(recover)))
    require(state["phase"] == "submitted", "No pending Apple submission for this run.")
    submission = state["submission"]
    info = json.loads(notary("info", profile, submission))
    if info.get("status") == "In Progress":
        raise SystemExit("Apple is processing this submission. Run finish again later. Do not resubmit.")
    log = command("xcrun", "notarytool", "log", submission, "--keychain-profile", profile, capture=True)
    (job / "notary-log.json").write_bytes(log)
    accepted(info, json.loads(log), state)
    config = state["config"]
    require(not (job / "Ready").exists(), "Output already exists.")
    with tempfile.TemporaryDirectory(dir=job) as tmp:
        work = Path(tmp)
        app = unpack(job / "Submission.zip", work / "incoming", config)
        command("xcrun", "stapler", "staple", app)
        check_ticket(app, config)
        out = work / "Ready"
        out.mkdir()
        prefix = "Robin-" + config["version"] + "-" + config["build"]
        target = out / (prefix + "-arm64.zip")
        archive(app, target)
        extracted = unpack(target, work / "check", config)
        check_ticket(extracted, config)
        isolated_launch(extracted)
        source = out / (prefix + "-Source.zip")
        shutil.copyfile(job / "Source.zip", source)
        (out / "SHA256SUMS").write_text("".join(digest(p) + "  " + p.name + "\n" for p in (target, source)))
        out.rename(job / "Ready")
    state["phase"] = "verified"
    write_state(job, state)
    print("Verified locally. No publication or repository changes.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("preflight")
    sub.add_parser("rehearse")
    sign = sub.add_parser("sign")
    for flag in ("bundle", "version", "build", "team"):
        sign.add_argument("--" + flag, required=True)
    sign.add_argument("--identity", help="SHA-1 certificate identifier if several identities match")
    upload = sub.add_parser("submit", allow_abbrev=False)
    upload.add_argument("--send-to-apple", required=True, action="store_true")
    complete = sub.add_parser("finish")
    complete.add_argument("--recover-id", help="Use an existing submission after an interrupted upload")
    for stage in (upload, complete):
        stage.add_argument("run")
        stage.add_argument("--profile", required=True, help="Name of an existing notarytool Keychain profile")
    args = parser.parse_args()
    if args.action == "preflight":
        tools()
        identities = identity_list()
        print("Direct distribution tools available. Valid Developer ID Application identities:", len(identities))
        require(identities, "Blocked: no valid Developer ID Application identity with a private key.")
    elif args.action == "rehearse":
        prepare(dict(bundle=DEMO, version="0.0.0", build="1", team=""))
    elif args.action == "sign":
        config = metadata(args.bundle, args.version, args.build, args.team)
        matches = [key for key, team in identity_list() if team == args.team
                   and (not args.identity or args.identity.upper() == key.upper())]
        require(len(matches) == 1, "Expected exactly one valid Developer ID Application identity for this team.")
        prepare(config, matches[0])
    elif args.action == "submit":
        submit(args.run, args.profile)
    else:
        finish(args.run, args.profile, args.recover_id)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"{Path(error.cmd[0]).name} exited with {error.returncode}. No further stages performed.")
