"""Exercise the real archive verifier with plain, encoded and stale packages."""
import base64
import contextlib
import importlib.util
import io
from pathlib import Path
import tempfile
import unittest
import zipfile

SPEC = importlib.util.spec_from_file_location("verifier", Path(__file__).resolve().parent.parent / "verify_rbz.py")
VERIFIER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VERIFIER)


class PlainPackageTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="kc-plain-package-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        VERIFIER.ROOT = self.root
        VERIFIER.PACKAGE_DIR = self.root / "kitchen_crafter"
        VERIFIER.IMPL = {"kitchen_crafter/main.rb"}
        VERIFIER.PACKAGE_DIR.mkdir()
        (self.root / "kitchen_crafter.rb").write_bytes(b"module KitchenCrafter\nend\n")
        (VERIFIER.PACKAGE_DIR / "main.rb").write_bytes("# © 2026\r\nmodule KitchenCrafter\r\nend\r\n".encode())

    def archive(self, overrides=None, extras=None):
        path = self.root / "candidate.rbz"
        entries = {name: (self.root / name).read_bytes() for name in VERIFIER.expected_source_files()}
        entries.update(overrides or {})
        entries.update(extras or {})
        with zipfile.ZipFile(path, "w") as archive:
            for name, content in entries.items():
                info = zipfile.ZipInfo(name)
                info.external_attr = 0o100644 << 16
                archive.writestr(info, content)
        return path

    def verify(self, path, mode="release"):
        with contextlib.redirect_stdout(io.StringIO()):
            return VERIFIER.verify_archive(path, mode)

    def test_plain_release_preserves_utf8_and_crlf_bytes(self):
        self.assertEqual(0, self.verify(self.archive()))

    def test_base64_eval_loader_is_rejected_in_every_mode(self):
        payload = base64.b64encode((VERIFIER.PACKAGE_DIR / "main.rb").read_bytes())
        wrapper = b"require 'base64'\neval(::Base64.decode64(\"" + payload + b"\"),binding,__FILE__,1)\n"
        path = self.archive({"kitchen_crafter/main.rb": wrapper})
        self.assertEqual(1, self.verify(path))
        self.assertEqual(1, self.verify(path, "plain"))

    def test_wrapping_both_source_and_archive_cannot_bypass_gate(self):
        (VERIFIER.PACKAGE_DIR / "main.rb").write_bytes(b"eval('module KitchenCrafter; end')\n")
        self.assertEqual(1, self.verify(self.archive()))

    def test_stale_ruby_is_rejected(self):
        self.assertEqual(1, self.verify(self.archive({"kitchen_crafter/main.rb": b"# stale\n"})))

    def test_extra_root_is_rejected(self):
        self.assertEqual(1, self.verify(self.archive(extras={"LICENSE": b"stray"})))


if __name__ == "__main__":
    unittest.main()
