import csv
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET
from generate_epg import FIELDS, generate

class GeneratorTests(unittest.TestCase):
    def render(self, rows):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "schedule.csv"
            with path.open("w", encoding="utf-8", newline="") as source:
                writer = csv.DictWriter(source, fieldnames=FIELDS)
                writer.writeheader()
                writer.writerows(rows)
            return ET.fromstring(generate(path, date(2027, 1, 1)))

    def row(self, **changes):
        result = dict(date="2027-01-01", start="23:00", end_date="2027-01-02",
                      end="01:00", title_ta="சோதனை நிகழ்ச்சி", title_en="Test & event",
                      live="yes")
        result.update(changes)
        return result

    def test_empty(self):
        root = self.render([])
        self.assertEqual(root.find("channel").get("id"), "NDTVLANKA.lk")
        self.assertEqual(root.findall("programme"), [])

    def test_bilingual_overnight(self):
        root = self.render([self.row()])
        p = root.find("programme")
        self.assertEqual(p.get("start"), "20270101230000 +0530")
        self.assertEqual(p.get("stop"), "20270102010000 +0530")
        self.assertEqual(p.find("title[@lang='en']").text, "Test & event")
        self.assertEqual(p.find("title[@lang='ta']").text, "சோதனை நிகழ்ச்சி")
        self.assertEqual(p.get("channel"), "NDTVLANKA.lk")
        self.assertIn("Live", [e.text for e in p.findall("category")])

    def test_overlap(self):
        with self.assertRaisesRegex(ValueError, "Overlapping"):
            self.render([self.row(), self.row(start="23:30")])

    def test_missing_title(self):
        with self.assertRaisesRegex(ValueError, "both Tamil and English"):
            self.render([self.row(title_en="")])

    def test_missing_end_date(self):
        with self.assertRaisesRegex(ValueError, "end must be after start"):
            self.render([self.row(end_date="")])

    def test_expired(self):
        self.assertEqual(self.render([self.row(date="2026-12-20", end_date="2026-12-21")]).findall("programme"), [])

if __name__ == "__main__":
    unittest.main()
