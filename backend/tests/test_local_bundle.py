"""Offline smoke tests for the Windows bundle and standalone report helper."""
import importlib.util
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from gemini_bridge import __version__
from gemini_bridge.service import server_instructions

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("local_web", ROOT / "tools/web/net.py")
net = importlib.util.module_from_spec(spec)
spec.loader.exec_module(net)


class LocalBundleTests(unittest.TestCase):
    def test_versions_and_instructions(self):
        for browser in ("chromium", "firefox"):
            path = ROOT / f"extension/manifest.{browser}.json"
            self.assertEqual(json.loads(path.read_text("utf8"))["version"], __version__)
        rules = server_instructions("win32")
        for tag in ("GB-Flow-1", "GB-Selective-1", "GB-Net-1"):
            self.assertIn(tag, rules)
        self.assertNotIn("C:\\Users\\", rules)

    def test_partial_report_and_no_overwrite(self):
        with TemporaryDirectory() as tmp:
            src, dst = Path(tmp) / "来源.md", Path(tmp) / "报告.md"
            src.write_text("# 标题\nBridge\n```\n# comment\n```", encoding="utf8")
            with patch.object(net, "summarize", side_effect=RuntimeError("offline")):
                result = net.report(src, keyword="bridge", ai=True, output=dst)
            self.assertEqual((result["headings"], result["matches"]), (1, 1))
            self.assertTrue(result["warnings"])
            self.assertIn("Bridge", dst.read_text("utf8"))
            with self.assertRaises(FileExistsError):
                net.report(src, output=dst)

    def test_markdown_repository(self):
        responses = [
            {"text": '{"default_branch":"main"}'},
            {"text": '{"sha":"abc","tree":[{"type":"blob","path":"docs/start.md"}]}'},
            {"text": "# Readme", "content_type": "text/plain"},
            {"text": "# Start"},
        ]
        with patch.object(net, "web", side_effect=responses):
            _, text, _, warnings = net.repository("org/demo", 1)
        self.assertFalse(warnings)
        self.assertIn("# Start", text)
        self.assertIn("# Readme", text)
