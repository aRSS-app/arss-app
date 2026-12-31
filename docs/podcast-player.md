# aRSS player: a native companion app

Status: slices one to three are built, in [player/](../player). Written 27 December 2026.

The same aim as aRSS, reclaiming content from the algorithm, applied to audio and video, with creators seeing engagement and getting rewarded.

## Shape

- Native iPhone app (Swift and SwiftUI), standalone, so it works without an aRSS server
- The two share open formats rather than depending on each other
- Audio first; call it "media" in the data model and log so video can follow
- Car playback through the standard Now Playing screen, so no CarPlay entitlement is needed

## Player features

- OPML import of subscriptions, feed parsing, downloads
- Queue with per-show priority, play order and keep limit; older episodes are marked expired, not played
- Chapters (next and previous jump chapters) and transcripts where the feed provides them
- Minimalist design: big type, bold colour, a colour per show taken from its artwork. The cover fills the top half of the player, and lists have round covers

## Listening log

Every play, pause, seek, skip, speed change and output change is appended to a JSON Lines file, one per day, in a folder the listener picks. Listening time is worked out from these events. The history must survive unfollowing a show.

Every event identifies the show by its feed URL, and the episode by its GUID and audio file URL. Titles are kept for reading, but they change, so they aren't used for matching. Events also record the position and episode length in seconds.

```json
{"ts":"2026-12-25T12:37:00Z","event":"pause","reason":"tapped","show":{"title":"House Finesse","feed":"https://example.com/feed.xml"},"episode":{"title":"Example episode","guid":"example-episode-guid","url":"https://example.com/episode.mp3"},"position":1284,"duration":3720,"speed":1.0,"output":{"name":"AirPods","type":"bluetooth"}}
```

| `event` | When |
| --- | --- |
| `play`, `finished` | Playback starts, or reaches the end |
| `pause` | Playback stops. `reason` is `tapped`, `interrupted`, `output_disconnected`, `failed` or `switched` (another episode was chosen) |
| `seek`, `skip` | The listener jumps. `from` is where they were and `position` is where they landed |
| `speed`, `output` | The speed or audio output changes |
| `progress` | Every two minutes while playing, so a crash loses little |

iOS doesn't say what caused an interruption, so a phone call, Siri and an alarm all log as `interrupted`. Timestamps are UTC, but files are split at the listener's own midnight.

### gPodder export

The log stays the full record, and a gPodder version is exported from it. The [gPodder API](https://gpoddernet.readthedocs.io/en/latest/api/reference/events.html) records play sessions but has no separate pause or seek events, playback speed or audio output.

Each unbroken stretch of listening becomes one `play` action; a pause, seek or skip ends it.

| gPodder field | From the log |
| --- | --- |
| `podcast` | Feed URL |
| `episode` | Audio file URL |
| `started`, `position` | Where the stretch began and ended, in seconds |
| `total` | Episode length in seconds |
| `timestamp` | Event time, in UTC |
| `device` | The phone |

[oPodSync](https://github.com/kd2org/opodsync) is a self-hosted server that accepts these actions. The [Open Podcast API](https://openpodcastapi.org/specs) is still in progress and its published specs only cover subscriptions (checked 29 December 2026), so it can't carry listening history yet.

## What aRSS needs to join up

- OPML import and export
- Storing audio and video enclosures
- Later, importing the player's listening log, which MCP could then answer questions about

## Later: opt-in creator layer

- Listeners choose to share; creators see totals only, never who is listening
- Builds on Podcasting 2.0 value splits, with an optional share for the app
- Show who gets what before any payment is sent
- Never hold money for creators who haven't claimed it without proper legal advice
- Both apps work fully without any of this

## Build order

1. One episode playing in the background, with lock screen controls and the event log (built; the log is in the app's own folder in Files, and choosing another folder comes later)
2. OPML, feeds and subscriptions (built: add a show by feed or website address, import OPML, unfollow, and a colour per show from its artwork, with show and episode covers throughout; OPML export comes later)
3. Queue and per-show rules (built: a queue you fill and order by hand, which plays on by itself, then each show's own episodes by priority, play order and keep limit; checking for new episodes while nothing is playing comes later)
4. Downloads
5. Chapters, then transcripts
