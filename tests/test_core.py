import contextlib
import io
import struct
import tempfile
import unittest
from pathlib import Path

from vb_patch import cli, core


def make_image(flags=0, size=4096, release=b"avbtool 1.2.0"):
    buf = bytearray(size)
    buf[:4] = b"AVB0"
    struct.pack_into(">II", buf, 4, 1, 0)
    struct.pack_into(">QQI", buf, 12, 0, 0, 1)
    struct.pack_into(">Q", buf, 112, 7)
    struct.pack_into(">I", buf, core.FLAGS_OFFSET, flags)
    buf[core.RELEASE_OFFSET:core.RELEASE_OFFSET + len(release)] = release
    return bytes(buf)


class CoreTests(unittest.TestCase):
    def test_parse(self):
        h = core.parse_header(make_image())
        self.assertEqual(h.libavb, "1.0")
        self.assertEqual(h.algorithm, "SHA256_RSA2048")
        self.assertEqual(h.rollback_index, 7)
        self.assertEqual(h.flags, 0)
        self.assertEqual(h.release, "avbtool 1.2.0")

    def test_disable_both_changes_only_flags(self):
        src = make_image()
        out = core.disable(src)
        self.assertEqual(core.parse_header(out).flags, 3)
        diff = [i for i, (a, b) in enumerate(zip(src, out)) if a != b]
        self.assertEqual(diff, [core.FLAGS_OFFSET + 3])
        self.assertEqual(len(src), len(out))

    def test_modes(self):
        self.assertEqual(core.parse_header(core.disable(make_image(), "verity")).flags, 1)
        self.assertEqual(core.parse_header(core.disable(make_image(), "verification")).flags, 2)

    def test_disable_keeps_existing_bits(self):
        out = core.disable(make_image(flags=1), "verification")
        self.assertEqual(core.parse_header(out).flags, 3)

    def test_restore_roundtrip(self):
        src = make_image()
        self.assertEqual(core.restore(core.disable(src)), src)

    def test_restore_single_bit(self):
        out = core.restore(make_image(flags=3), "verity")
        self.assertEqual(core.parse_header(out).flags, 2)

    def test_bad_magic(self):
        with self.assertRaises(core.VbmetaError):
            core.parse_header(bytes(4096))

    def test_too_small(self):
        with self.assertRaises(core.VbmetaError):
            core.parse_header(b"AVB0")

    def test_truncated(self):
        img = bytearray(make_image(size=512))
        struct.pack_into(">QQ", img, 12, 4096, 4096)
        with self.assertRaises(core.VbmetaError):
            core.parse_header(bytes(img))


class CliTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.img = self.dir / "vbmeta.img"
        self.img.write_bytes(make_image())

    def tearDown(self):
        self.tmp.cleanup()

    def run_cli(self, *argv):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
            rc = cli.main(list(argv))
        return rc, buf.getvalue()

    def test_patch_default_output(self):
        rc, _ = self.run_cli("patch", str(self.img))
        self.assertEqual(rc, 0)
        out = self.dir / "vbmeta_patched.img"
        self.assertEqual(core.parse_header(out.read_bytes()).flags, 3)
        self.assertEqual(core.parse_header(self.img.read_bytes()).flags, 0)

    def test_shorthand(self):
        rc, _ = self.run_cli(str(self.img))
        self.assertEqual(rc, 0)
        self.assertTrue((self.dir / "vbmeta_patched.img").exists())

    def test_in_place_makes_backup(self):
        original = self.img.read_bytes()
        rc, _ = self.run_cli("patch", "-i", str(self.img))
        self.assertEqual(rc, 0)
        self.assertEqual((self.dir / "vbmeta.img.bak").read_bytes(), original)
        self.assertEqual(core.parse_header(self.img.read_bytes()).flags, 3)

    def test_restore(self):
        self.run_cli("patch", "-i", str(self.img))
        rc, _ = self.run_cli("restore", "-i", str(self.img))
        self.assertEqual(rc, 0)
        self.assertEqual(core.parse_header(self.img.read_bytes()).flags, 0)

    def test_info(self):
        rc, out = self.run_cli("info", str(self.img))
        self.assertEqual(rc, 0)
        self.assertIn("0x00000000", out)

    def test_missing_file(self):
        rc, out = self.run_cli("info", str(self.dir / "nope.img"))
        self.assertEqual(rc, 1)
        self.assertIn("not found", out)

    def test_not_vbmeta(self):
        bad = self.dir / "bad.img"
        bad.write_bytes(bytes(4096))
        rc, out = self.run_cli("patch", str(bad))
        self.assertEqual(rc, 1)
        self.assertIn("AVB0", out)


if __name__ == "__main__":
    unittest.main()
