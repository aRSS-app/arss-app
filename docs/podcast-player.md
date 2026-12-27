# aRSS player: a native companion app

Status: idea, not yet built. Written 27 December 2026.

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
- Minimalist design: big type, bold colour, a colour per show taken from its artwork

## Listening log

Every play, pause, seek, skip, speed change and output change is appended to a JSON Lines file, one per day, in a folder the listener picks. Listening time is worked out from these events. The history must survive unfollowing a show.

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

1. One episode playing in the background, with lock screen controls and the event log
2. OPML, feeds and subscriptions
3. Queue and per-show rules
4. Downloads
5. Chapters, then transcripts
