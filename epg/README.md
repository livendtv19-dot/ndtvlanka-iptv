# NDTV LANKA Electronic Program Guide

- [Public XMLTV feed](https://raw.githubusercontent.com/livendtv19-dot/ndtvlanka-iptv/main/epg/ndtvlanka.xml)
- Channel ID: `NDTVLANKA.lk`, identical to the M3U playlist.
- Schedule timezone: Asia/Colombo (UTC+05:30).
- Languages: Tamil and English.
- Status: automatic generation configured; the schedule is empty until confirmed programme entries are supplied.

## Update the schedule

Edit [schedule.csv](schedule.csv) with a UTF-8 capable spreadsheet editor or GitHub. Each dated entry is one programme, film or live event. Keep the column headers unchanged.

| Column | Meaning |
|---|---|
| date | Start date, YYYY-MM-DD |
| start | Local start time, HH:MM (24-hour) |
| end_date | End date, YYYY-MM-DD; blank uses start date. Supply explicitly for programmes ending after midnight. |
| end | Local end time, HH:MM (24-hour) |
| title_ta / title_en | Required Tamil and English titles |
| description_ta / description_en | Optional descriptions |
| category_ta / category_en | Optional categories |
| live | yes or no (blank is treated as no) |

Use CSV quoting for text containing commas or embedded newlines. Programme times cannot overlap. To replace a scheduled film with a special live event, adjust the affected rows to their confirmed revised times before committing. Do not invent unknown programme titles or times. The guide includes yesterday, today and the following 13 days in local time; a programme intersecting that window is included.

## Automation

The [Update NDTV LANKA EPG workflow](https://github.com/livendtv19-dot/ndtvlanka-iptv/actions/workflows/update-epg.yml) runs on schedule changes, relevant generator changes, daily at 00:30 Sri Lanka time (19:00 UTC), and manual dispatch. Scheduled start time may be delayed by GitHub. It tests the generator, validates the schedule, generates XMLTV and commits the feed only if changed. Bad schedules fail before publication, preserving the previously published XMLTV. Scheduled workflows may need re-enabling if GitHub disables them due to inactivity. Check GitHub Actions for errors.

## OBS Studio

This is schedule-driven EPG automation, not automatic scene or media detection. OBS does not provide programme titles, dates, descriptions or remaining duration to GitHub automatically. A separate local OBS integration can be designed once the broadcast workflow and programme metadata source are confirmed. Do not put OBS WebSocket passwords, access tokens or local network details in this public repository.

## Run locally

```sh
python3 -m unittest discover -s epg -p 'test_*.py'
python3 epg/generate_epg.py
```
