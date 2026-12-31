# aRSS player

A native iPhone podcast player that keeps its own listening log. The plan and the log format are in [docs/podcast-player.md](../docs/podcast-player.md). It doesn't need an aRSS server.

Follow shows, choose an episode and it plays in the background with lock screen controls, with every action logged. Each episode picks up where you left it. The last copy of the feed is kept, so the list opens offline; pull down to check for new episodes.

It starts with House Finesse. Tap + on the Shows screen to add a show by its feed address (or its website, if that links to the feed), or to import an OPML file from another podcast app. Tap + beside an episode to queue it, or hold it for Play next. Played episodes are ticked and faded; hold one to queue it again. When an episode ends, the next one in the queue starts. On the Queue screen, drag to reorder and swipe to remove. To unfollow, swipe a show left or use the menu on its page. Your listening log and place in each episode are kept. Each show's colour is the strongest one in its cover art, adjusted if needed so text on it stays readable. Covers are shrunk and kept on the phone, so they also show offline once seen. Feeds are always fetched over https, because iOS refuses plain http.

## Run it on your iPhone

1. Open `aRSSPlayer.xcodeproj` in Xcode and sign in with your Apple ID (Settings, Accounts).
2. Create `player/Local.xcconfig` containing `DEVELOPMENT_TEAM = <your team ID>`. It's ignored by git.
3. Connect the iPhone, turn on Developer Mode (Settings, Privacy & Security), choose the phone in Xcode and press Run.

With a free Apple account the app stops opening after 7 days; press Run again to renew it. If the bundle ID is taken, change `app.arss.player` to one of your own.

## Find the log

In the Files app: On My iPhone, aRSS player, Listening log. There's one `.jsonl` file per day. The Listening log button in the app shows the latest events and can share today's file.

## Tests

```
xcodebuild test -project aRSSPlayer.xcodeproj -scheme aRSSPlayer -destination 'platform=iOS Simulator,name=iPhone 17'
```

They play silent files and read feeds they make themselves, so they need no network. The UI tests tap through choosing episodes and managing shows.

Debug builds also take launch arguments: `-fixtures <folder URL>` (feeds are read from files there named after the end of their address, with separate shows, places and log), `-media <file URL>` (played instead of any episode's audio) and `-progress <seconds>` (how often a playing episode is logged). Use `-media` when testing, because streaming a real episode counts towards the show's download figures.
