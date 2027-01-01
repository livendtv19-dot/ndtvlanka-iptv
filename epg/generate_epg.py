"""Generate NDTV LANKA XMLTV from confirmed, dated local schedule rows."""
import argparse
import csv
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo
import xml.etree.ElementTree as ET

BASE = Path(__file__).resolve().parent
TZ = ZoneInfo("Asia/Colombo")
CHANNEL = "NDTVLANKA.lk"
FIELDS = ("date", "start", "end_date", "end", "title_ta", "title_en",
          "description_ta", "description_en", "category_ta", "category_en", "live")

def local_time(day, clock):
    return datetime.strptime(f"{day} {clock}", "%Y-%m-%d %H:%M").replace(tzinfo=TZ)

def read_schedule(path):
    rows = []
    with path.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.DictReader(source)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("CSV header does not match the documented schedule fields")
        for n, raw in enumerate(reader, 2):
            try:
                if None in raw or any(value is None for value in raw.values()):
                    raise ValueError("wrong number of columns")
                row = {key: value.strip() for key, value in raw.items()}
                start = local_time(row["date"], row["start"])
                stop = local_time(row["end_date"] or row["date"], row["end"])
                if stop <= start:
                    raise ValueError("end must be after start; specify end_date for overnight programmes")
                if not row["title_ta"] or not row["title_en"]:
                    raise ValueError("both Tamil and English titles are required")
                if row["live"].lower() not in ("", "yes", "no"):
                    raise ValueError("live must be yes, no or blank")
                if any(ord(c) < 32 and c not in "\t\n\r" for v in row.values() for c in v):
                    raise ValueError("invalid control character in text")
                rows.append((start, stop, row))
            except ValueError as exc:
                raise ValueError(f"Schedule row {n}: {exc}") from exc
    rows.sort(key=lambda item: item[0])
    for previous, current in zip(rows, rows[1:]):
        if current[0] < previous[1]:
            raise ValueError(f"Overlapping programmes at {current[0].isoformat()}; correct schedule before publishing")
    return rows

def generate(schedule, today):
    tv = ET.Element("tv", {
        "source-info-name": "NDTV LANKA Television",
        "source-info-url": "https://www.ndtvlanka.lk/",
        "generator-info-name": "NDTV LANKA EPG",
    })
    channel = ET.SubElement(tv, "channel", {"id": CHANNEL})
    ET.SubElement(channel, "display-name", {"lang": "en"}).text = "NDTV LANKA"
    ET.SubElement(channel, "icon", {"src": "https://www.ndtvlanka.lk/wp-content/uploads/2026/10/NDTVLANKA-LOGO-PNG-1.png"})
    ET.SubElement(channel, "url").text = "https://www.ndtvlanka.lk/"
    minimum = local_time(today - timedelta(days=1), "00:00")
    maximum = local_time(today + timedelta(days=14), "00:00")
    for start, stop, row in read_schedule(schedule):
        if stop <= minimum or start >= maximum:
            continue
        programme = ET.SubElement(tv, "programme", {
            "start": start.strftime("%Y%m%d%H%M%S %z"),
            "stop": stop.strftime("%Y%m%d%H%M%S %z"),
            "channel": CHANNEL,
        })
        for element, field in (("title", "title"), ("desc", "description"), ("category", "category")):
            for language in ("ta", "en"):
                value = row[f"{field}_{language}"]
                if value:
                    ET.SubElement(programme, element, {"lang": language}).text = value
        if row["live"].lower() == "yes":
            ET.SubElement(programme, "category", {"lang": "ta"}).text = "நேரடி ஒளிபரப்பு"
            ET.SubElement(programme, "category", {"lang": "en"}).text = "Live"
    ET.indent(tv, space="  ")
    return ET.tostring(tv, encoding="utf-8", xml_declaration=True) + b"\n"

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--schedule", type=Path, default=BASE / "schedule.csv")
    parser.add_argument("--output", type=Path, default=BASE / "ndtvlanka.xml")
    parser.add_argument("--today", type=date.fromisoformat, default=datetime.now(TZ).date())
    args = parser.parse_args()
    payload = generate(args.schedule, args.today)
    ET.fromstring(payload)
    temporary = args.output.with_suffix(args.output.suffix + ".tmp")
    temporary.write_bytes(payload)
    temporary.replace(args.output)
    print(f"Published {len(ET.fromstring(payload).findall('programme'))} programmes to {args.output}")

if __name__ == "__main__":
    main()
