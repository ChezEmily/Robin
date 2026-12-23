#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Offline tests for direct distribution. No keychain, signing or network access."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import uuid

import distribute as dist


class DistributionTests(unittest.TestCase):
    def setUp(self):
        quiet = redirect_stdout(StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.jobs = Path(temp.name) / "runs"
        jobs = patch.object(dist, "JOBS", self.jobs)
        jobs.start()
        self.addCleanup(jobs.stop)
        guard = patch.object(dist, "command", side_effect=AssertionError("Unexpected tool invocation"))
        self.command = guard.start()
        self.addCleanup(guard.stop)
        self.cfg = dist.metadata("org.publisher.robin", "1.0.0", "1", "AAAAAAAAAA")
        self.run_name = "signed-unittest"
        self.job = self.jobs / self.run_name
        self.job.mkdir(parents=True)
        for file in ("Source.zip", "Submission.zip"):
            (self.job / file).write_bytes(b"sample")
        value = dist.digest(self.job / "Source.zip")
        self.state = dict(config=self.cfg, phase="signed", payload=value, source=value)
        self.submission = str(uuid.uuid4())
        dist.write_state(self.job, self.state)

    def test_identifiers_and_versions(self):
        for key, bad in (("bundle", dist.LOCAL), ("bundle", dist.DEMO), ("bundle", "../outside"),
                         ("bundle", "com.example.product"), ("version", "1a"), ("build", "0"),
                         ("team", "123"), ("bundle", 'a.b."')):
            with self.assertRaises(SystemExit):
                dist.metadata(**dict(self.cfg, **{key: bad}))

    def source_app(self):
        app = self.job / "Robin Desktop.app"
        contents = app / "Contents"
        binary = contents / "MacOS/RobinDesktop"
        binary.parent.mkdir(parents=True)
        binary.write_bytes(b"sample")
        binary.chmod(0o755)
        (contents / "Info.plist").write_bytes((dist.ROOT / "Resources/Info.plist").read_bytes())
        for lang in ("en", "zh-Hans"):
            (contents / "Resources" / (lang + ".lproj")).mkdir(parents=True)
        self.command.side_effect = None
        self.command.return_value = plistlib.dumps({"NSCalendarsFullAccessUsageDescription": "sample"})
        return app

    def test_release_keeps_filename_but_not_source_identity(self):
        app = self.source_app()
        plist = app / "Contents/Info.plist"
        source = plistlib.loads(plist.read_bytes())
        self.assertEqual(source["CFBundleIdentifier"], "local.chezemily.robin")
        self.assertEqual(source["CFBundleExecutable"], "RobinDesktop")
        self.assertNotIn("RobinDistribution", source)
        with patch.object(Path, "rename", side_effect=AssertionError("Unnecessary rename")):
            self.assertEqual(dist.rename_bundle(app, self.cfg), app)
        signed = plistlib.loads(plist.read_bytes())
        self.assertEqual(signed["CFBundleIdentifier"], self.cfg["bundle"])
        self.assertTrue(signed["RobinDistribution"])
        self.assertEqual(signed["CFBundleExecutable"], source["CFBundleExecutable"])
        for lang, name in (("en", "Robin Desktop"), ("zh-Hans", "知更")):
            path = app / "Contents/Resources" / (lang + ".lproj") / "InfoPlist.strings"
            self.assertEqual(plistlib.loads(path.read_bytes())["CFBundleDisplayName"], name)
        with self.assertRaises(SystemExit):
            dist.rename_bundle(app, self.cfg)

    def test_rehearsal_changes_folder_and_identity(self):
        app = self.source_app()
        config = dict(bundle=dist.DEMO, version="0.0.0", build="1", team="")
        target = dist.rename_bundle(app, config)
        self.assertFalse(app.exists())
        self.assertEqual(target.name, "Robin Rehearsal.app")
        self.assertEqual((target / "Contents/MacOS/RobinDesktop").read_bytes(), b"sample")
        info = plistlib.loads((target / "Contents/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], dist.DEMO)
        self.assertEqual(info["CFBundleShortVersionString"], "0.0.0")
        self.assertTrue(info["RobinDistribution"])

    def test_refuse_wrong_or_linked_bundle_before_rewriting(self):
        app = self.source_app()
        plist = app / "Contents/Info.plist"
        original = plist.read_bytes()
        app.with_name("Robin Rehearsal.app").symlink_to(self.job / "outside")
        with self.assertRaises(SystemExit):
            dist.rename_bundle(app, dict(bundle=dist.DEMO, version="0.0.0", build="1", team=""))
        with self.assertRaises(SystemExit):
            dist.rename_bundle(app, dict(self.cfg, bundle=dist.LOCAL))
        self.assertEqual(plist.read_bytes(), original)
        for key, bad in (("CFBundleIdentifier", "org.other.app"), ("CFBundleExecutable", "Other"),
                         ("RobinDistribution", True)):
            value = plistlib.dumps(dict(plistlib.loads(original), **{key: bad}))
            plist.write_bytes(value)
            with self.assertRaises(SystemExit):
                dist.rename_bundle(app, self.cfg)
            self.assertEqual(plist.read_bytes(), value)
        self.command.assert_not_called()

    def test_rehearsal_cannot_submit(self):
        with self.assertRaises(SystemExit):
            dist.submit("rehearsal-sample", "test")
        dist.write_state(self.job, dict(self.state, config=dict(self.cfg, bundle=dist.DEMO)))
        with self.assertRaises(SystemExit):
            dist.submit(self.run_name, "test")
        self.command.assert_not_called()

    def test_submission_requires_explicit_action(self):
        argv = ["distribute.py", "submit", self.run_name, "--profile", "test"]
        with patch("sys.argv", argv), redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            dist.main()
        self.command.assert_not_called()

    def test_reject_changed_archives(self):
        for file in ("Source.zip", "Submission.zip"):
            (self.job / file).write_bytes(b"different")
            with self.assertRaises(SystemExit):
                dist.submit(self.run_name, "test")
            (self.job / file).write_bytes(b"sample")
        self.command.assert_not_called()

    def test_submission_receipt_and_no_duplicate_uploads(self):
        with patch.object(dist, "unpack"), patch.object(dist, "notary", return_value=json.dumps(
                {"id": self.submission}).encode()) as fake:
            dist.submit(self.run_name, "test")
            self.assertEqual(dist.load_signed(self.run_name)[1]["submission"], self.submission)
            with self.assertRaises(SystemExit):
                dist.submit(self.run_name, "test")
            fake.assert_called_once()

    def test_no_ticket_for_incomplete_or_wrong_upload(self):
        state = dict(self.state, submission=self.submission)
        info = dict(id=self.submission, status="Accepted")
        log = dict(jobId=self.submission, status="Accepted", sha256=state["payload"], issues=None)
        dist.accepted(info, log, state)
        for key, bad in (("status", "Invalid"), ("status", "In Progress"),
                         ("sha256", "0" * 64), ("jobId", str(uuid.uuid4())), ("issues", ["warning"])):
            with self.assertRaises(SystemExit):
                dist.accepted(info, dict(log, **{key: bad}), state)
        with self.assertRaises(SystemExit):
            dist.accepted(dict(info, id="other"), log, state)

    def test_in_progress_never_staples(self):
        dist.write_state(self.job, dict(self.state, phase="submitted", submission=self.submission))
        with patch.object(dist, "notary", return_value=b'{"status":"In Progress"}'), self.assertRaises(SystemExit):
            dist.finish(self.run_name, "test")
        self.command.assert_not_called()
        self.assertFalse((self.job / "Ready").exists())

    def test_distribution_after_approval_only(self):
        dist.write_state(self.job, dict(self.state, phase="submitted", submission=self.submission))
        response = dict(status="Accepted", id=self.submission)
        log = dict(status="Accepted", jobId=self.submission, sha256=self.state["payload"], issues=None)
        self.command.side_effect = None
        self.command.return_value = json.dumps(log).encode()
        def archive(_, target):
            target.write_bytes(b"stapled")
        with patch.object(dist, "notary", return_value=json.dumps(response)), patch.object(dist, "unpack"), \
             patch.object(dist, "archive", side_effect=archive), patch.object(dist, "isolated_launch"), \
             patch.object(dist, "check_ticket", side_effect=SystemExit("Gatekeeper rejected")):
            with self.assertRaises(SystemExit):
                dist.finish(self.run_name, "test")
            self.assertFalse((self.job / "Ready").exists())
            with patch.object(dist, "check_ticket") as check:
                dist.finish(self.run_name, "test")
                self.assertEqual(check.call_count, 2)
        self.assertEqual(dist.load_signed(self.run_name)[1]["phase"], "verified")
        self.assertTrue((self.job / "Ready/SHA256SUMS").is_file())


if __name__ == "__main__":
    unittest.main()
