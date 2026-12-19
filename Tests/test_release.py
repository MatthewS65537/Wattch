from pathlib import Path
import tempfile
import unittest

from scripts.release import appcast, SP, version


class FeedTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.archive = Path(directory.name) / "Wattch-0.1.0-universal.zip"
        self.archive.write_bytes(b"archive")
        self.previous = self.archive.with_suffix(".xml")
        appcast("0.1.0", 4, self.archive, "example", None).write(self.previous)

    def test_channels(self):
        preview = appcast("0.2.0-beta.1", 5, self.archive, "test", self.previous)
        items = preview.findall("channel/item")
        self.assertEqual([item.findtext(SP + "channel") for item in items], ["preview", None])
        self.assertEqual([item.findtext(SP + "version") for item in items], ["5", "4"])
        self.assertEqual(items[1].find("enclosure").get("url"),
                         "https://github.com/MatthewS65537/Wattch/releases/download/v0.1.0/Wattch-0.1.0-universal.zip")
        preview.write(self.previous)
        next_preview = appcast("0.2.0-beta.2", 6, self.archive, "test", self.previous)
        self.assertEqual([item.findtext(SP + "version") for item in next_preview.findall("channel/item")],
                         ["6", "5", "4"])
        stable = appcast("0.2.0", 6, self.archive, "test", self.previous)
        self.assertEqual(len(stable.findall("channel/item")), 1)

    def test_rollback(self):
        for label, build in [("0.1.0", 5), ("0.1.0-rc.10", 5), ("0.2.0", 4), ("0.2.0", 3)]:
            with self.assertRaises(SystemExit):
                appcast(label, build, self.archive, "test", self.previous)

    def test_version(self):
        for bad in ["v0.2.0", "0.2.0-beta.0", "01.2.0", "0.2.0-a", "1.2"]:
            with self.assertRaises(SystemExit):
                version(bad)
        self.assertLess(version("0.2.0-rc.2"), version("0.2.0-rc.10"))


if __name__ == "__main__":
    unittest.main()
