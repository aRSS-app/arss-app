# aRSS player

A native iPhone podcast player that keeps its own listening log. The plan and the log format are in [docs/podcast-player.md](../docs/podcast-player.md). It doesn't need an aRSS server.

This is slice one: a single hard-coded episode, playing in the background with lock screen controls, with every action logged.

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

They play a silent file they make themselves, so they need no network.

Debug builds also take launch arguments: `-autoplay YES`, `-media <file URL>` and `-progress <seconds>` (how often a playing episode is logged). Use `-media` when testing, because streaming the real episode counts towards the show's download figures.
