# NDTV LANKA OBS-to-EPG integration: local diagnostic

The first phase detects the actual OBS programme scene and a single active VLC Video Source. It reads media state, VLC title metadata, duration and playback cursor. It logs only to the local OBS Script Log and does not change scenes, sources, media, streaming, recording, or the public EPG.

## Windows setup

1. Download `ndtvlanka_epg_probe.lua` from this folder; keep the .lua extension.
2. In OBS, use Tools > Scripts and the + button, then choose the downloaded file.
3. Leave Exact VLC source name blank if only one VLC source is active, or enter its actual name. Keep the default 5-second interval.
4. On a test scene or during an appropriate non-disruptive check, use Capture current programme details and read the Script Log.
5. Capture a log for a playing film and a live scene. Do not change the on-air scene solely to test. Do not share passwords, private filenames or confidential details.

## Interpretation

- Title detected: VLC supplies title metadata. Check it against the actual movie or programme.
- Title metadata missing or metadata API unavailable: no reliable title can be inferred from a playlist alone. Use an approved local title catalogue or operator input; do not guess.
- Multiple active VLC sources: specify the exact intended source.
- No matching active VLC source: may be a live scene; identify the exact scene name and its bilingual event title.
- DurationMs and CursorMs are measured values from OBS, not a guaranteed broadcast end time. Pauses, loops, transitions, breaks and live overruns can change the actual end time.

This diagnostic is a pilot, not an EPG publisher. GitHub's existing schedule-based EPG continues independently. Real-time publishing will be added after the OBS version, actual scene/source names, VLC metadata quality, bilingual title mapping, and locally authenticated publishing method are verified. No OBS WebSocket server, public network exposure, credentials or token is needed for this diagnostic.

References: [OBS scripting](https://docs.obsproject.com/scripting), [OBS Source API](https://docs.obsproject.com/reference-sources), [OBS VLC source implementation](https://github.com/obsproject/obs-studio/blob/master/plugins/vlc-video/vlc-video-source.c).
