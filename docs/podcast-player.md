# aRSS player: a native companion app

Status: slices one to seven are built, in [player/](../player). Written 27 December 2026.

The same aim as aRSS, reclaiming content from the algorithm, applied to audio and video, with creators seeing engagement and getting rewarded.

## Shape

- Native iPhone app (Swift and SwiftUI), standalone, so it works without an aRSS server
- The two share open formats rather than depending on each other
- Audio first; call it "media" in the data model and log so video can follow
- Car playback through the standard Now Playing screen, so no CarPlay entitlement is needed

## Player features

- OPML import of subscriptions, feed parsing, downloads
- Queue with per-show priority, play order and keep limit; older episodes are marked expired, not played
- Chapters (next and previous jump chapters) and, later, transcripts where the feed provides them
- Minimalist design: big type, bold colour, a colour per show taken from its artwork. The cover fills the top half of the player, and lists have round covers

## Show notes

An episode's description from its feed, on a card in the show's colour.

- **On the player:** swipe the cover sideways to turn it over to the notes, and back again. The title and controls stay where they are. A small button does the same, so it can be found without knowing the swipe
- **In lists:** hold an episode and choose Show notes, to read about it before playing or queueing it
- **What's on it:** the date and length, then the notes with their paragraphs, lists and links. Links open in the browser
- **Times:** one like 12:34 becomes a button that jumps there. Many shows list their chapters this way, so they fill in for shows without proper ones
- **Which text:** feeds can have several versions (`content:encoded`, `description` and `itunes:summary`), and the short one is sometimes only a teaser. Use the fullest
- **Links:** in the heaviest weight with a thick underline, and an address written out in full is shortened to the part worth reading
- **Safety:** notes are untrusted HTML. Show text, lists and web links only, with no scripts, and leave out images at first, because loading them can tell the sender who's reading
- **Offline:** they're in the saved feed already, so there's nothing more to download

In five feeds checked on 31 December 2026, all had notes. Times appear in nearly every episode of Syntax and Managing Engineers, but in only nine of House Finesse's 328.

## Playing other content (later)

The aim is to play anything the listener has or can subscribe to, in one queue and one log. Services checked 31 December 2026.

**Any RSS feed with audio or video**

- Audio already works from any site whose feed attaches the files, podcast or not
- Video is left out by the feed reader for now. It needs a picture in place of the cover, full screen and picture in picture, and carries on as audio when the phone is locked
- Posts without a playable file are skipped, so a mixed blog feed shows only what can be played. A link to a web page with a player in it isn't a file

**Files and iCloud Drive**

- Choose files, or a folder that's checked for new ones, through the Files picker, which also covers iCloud Drive and other storage apps
- A folder acts like a show: its own colour, place in the queue rules and settings. Titles, artists and covers come from the files' own tags
- Files still in iCloud have to download before they play, and need to be ready before the queue reaches them
- MP3, AAC, Apple Lossless, FLAC and WAV should all play. Protected files, such as Apple Music downloads, can't
- The log identifies episodes by feed and GUID, which files don't have. It needs an ID that survives renaming or moving, such as a fingerprint of the contents, and mustn't record folder paths

**Bandcamp**

- Its [API](https://bandcamp.com/developer) is only for labels and merchandise partners, with nothing for a fan's collection, and no feeds were found
- So the way in is the files: download what you've bought into a watched folder. An album should keep its track order
- Reading the website or using its private endpoints is ruled out: it breaks without notice and needs the listener's login

**SoundCloud**

- Feeds first: accounts that publish an [RSS feed](https://help.soundcloud.com/hc/en-us/articles/31405338129307-How-to-Add-Tracks-to-Your-Podcast-RSS-Feed-on-SoundCloud) work like any podcast, but only with the tracks the uploader put in it
- The [API](https://developers.soundcloud.com/docs/api/guide) can stream other public tracks, unless the uploader restricts them. It needs a registered app and a secret, which can't be kept safe inside an app, so it would need a small server
- Its [terms](https://developers.soundcloud.com/docs/api/terms-of-use) rule out downloads and offline listening, and using the audio as input to AI, so no downloads or made-on-the-phone transcripts for those tracks

**Order:** all after chapters. Video in feeds first, then files and folders (which covers Bandcamp), then SoundCloud feeds from a profile address. The SoundCloud API only if feeds prove too thin.

## Chapters

- **Where they come from,** in this order: the feed's chapters file (`podcast:chapters`), chapters written into the feed (`psc:chapters`), marks inside the audio file, then a list of three or more times in the show notes. The feed comes first because the show can correct it after publishing. The notes come last because they're a guess. A source with only one chapter is passed over
- **Using them:** a list to jump from, marks under the position slider, the chapter's title and picture on the player, and next and previous on the player, in the car and on headphones. Links open in the browser
- **In the car:** the chapter's title is also sent as the album, because few car displays show chapters
- **Safety:** they're untrusted, so only web links and secure pictures are used, and long lists and titles are cut short
- **Offline:** chapter files are kept once seen, and fetched for downloaded episodes
- **Not yet:** pictures stored inside audio files, and chapters marked as hidden from the list
- **What shows publish now** (feeds checked 31 December 2026): few put chapters in the feed, but many list them in the notes. That gives chapters for 952 of Syntax's 1,066 episodes, 10 of Managing Engineers' 12 (one also has a chapters file) and three of House Finesse's 328, where they're tracklists. Daily Tech News Show and In Our Time have none

## Transcripts (later)

Ideas to work through before the slice starts, not decisions yet.

- **Where transcripts come from:** `podcast:transcript`, which can be WebVTT, SRT, JSON, HTML or plain text. Only the timed ones can follow the audio
- **Using transcripts:** follow along while listening, tap a line to jump there, search within an episode and across everything played, and share a quote with its time
- **With the log:** events hold the position, so the words around a pause or a jump back can be worked out afterwards
- **What shows publish now:** Managing Engineers has a transcript for all 12 episodes, but as HTML. House Finesse has none
- **Episodes without them:** making a transcript on the phone is worth a look, but only after the published ones work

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
| `chapter` | Playing carries on into the next chapter |
| `progress` | Every two minutes while playing, so a crash loses little |

iOS doesn't say what caused an interruption, so a phone call, Siri and an alarm all log as `interrupted`. Timestamps are UTC, but files are split at the listener's own midnight.

In an episode with chapters, every event also has the one it happened in, as `"chapter":{"title":"Opening","start":0,"end":240}`. It's written in full so the log still makes sense if the show changes its chapters or is unfollowed.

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

### Seeing and sharing the log

Built, in the player, worked out on the phone from the raw events, so a new view also covers old listening:

- **A week, month or year:** time listened, by day or month, show, time of day, output and speed, how many chapters were heard in full or in part, and how far each episode got
- **One episode:** which parts and chapters were heard, replayed, skipped or not reached, and each sitting with its pauses, jumps and changes
- **A picture:** a card for a period or an episode
- **The data:** a period or everything, as JSON Lines or gPodder actions

Time listened is real time: the distance covered divided by the speed, and never more than the time that passed. If the app is cut off, listening counts up to the last event saved.

**Before anything is shared**

- Show exactly what will be sent, and send nothing by itself
- Output names often contain the listener's name ("Sam's AirPods"), so an exported `output` has its type as its name
- Feed addresses can contain a subscriber's own key. Shows whose address looks private are left out unless the listener switches them on. It can only be a guess

**Still to come**

- Habits over time: where episodes tend to be dropped
- Sending it to aRSS, so the charts can be seen on a bigger screen and MCP can answer questions about it
- Creator totals, separate and opt-in (see below)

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
4. Downloads (built: by hand on any connection, or a show's queued episodes on Wi-Fi, cleared up once played or expired)
5. Show notes (built: on the back of the cover, or from an episode list, with links and times to tap)
6. Seeing and sharing the listening log (built: a week, month or year, one episode's timeline, pictures to share, and exports as JSON Lines or gPodder; sending it to aRSS comes later)
7. Chapters (built: from the feed, the audio file or the show notes, on the player, in the car and in the log)
8. Video in feeds
9. Files and iCloud folders, then SoundCloud feeds
10. Transcripts
