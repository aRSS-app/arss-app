# aRSS player

A native iPhone podcast player that keeps its own listening log. The plan and the log format are in [docs/podcast-player.md](../docs/podcast-player.md). It doesn't need an aRSS server.

Follow shows, choose an episode and it plays in the background with lock screen controls, with every action logged. Each episode picks up where you left it. The last copy of the feed is kept, so the list opens offline; pull down to check for new episodes.

It starts with House Finesse. Tap + on the Shows screen to add a show by its feed address (or its website, if that links to the feed), or to import an OPML file from another podcast app. Tap + beside an episode to queue it, or hold it for Play next. Played episodes are ticked and faded; hold one to queue it again. When an episode ends, the next one in the queue starts. On the Queue screen, drag to reorder and swipe to remove.

A show can also queue its own episodes. Open the show, then Settings in its menu, and turn on "Queue episodes automatically". Each show then has its own priority (1 plays first), play order (newest first unless you change it) and number of latest episodes to keep (3 unless you change it). Older episodes you haven't started are marked Expired, but you can still play or queue them. Whatever you queue or drag yourself is pinned and always plays before the automatic episodes, and one you remove isn't added again. New episodes are looked for when you open the app and each time an episode starts, at most every ten minutes per show.

To unfollow, swipe a show left or use the menu on its page. Your listening log and place in each episode are kept. Each show's colour is the strongest one in its cover art, adjusted if needed so text on it stays readable. Covers are shrunk and kept on the phone, so they also show offline once seen. Feeds are always fetched over https, because iOS refuses plain http.

On the player, double tap the right of the cover for the next episode in the queue, or the left for the one you played before. Going back puts the one you were on at the front of the queue. So does choosing another episode from a list while one is part-played: yours plays straight away, and the one it interrupted is next, from where it stopped. Skipping ahead with a double tap doesn't queue it again, but keeps its place. The button at the bottom right of the cover opens the queue.

The time on the right of the player is how long is left in the episode, before any change for speed. Tap it to see the full length instead; the choice is remembered.

Swipe the cover sideways, or tap the button at the bottom, to turn it over for the show notes. In an episode list, hold an episode and choose Show notes. Links open in the browser, and a time at the start of a line or in brackets jumps to that point. Only text, lists and web links are shown: images and anything else in a feed's HTML are left out, so reading notes doesn't contact anyone.

Episodes with chapters show the current one above the slider, with the previous and next either side. Tap its name for the whole list. Marks under the slider show where each starts, and a chapter with its own picture shows it in place of the cover. In the car and on headphones, next and previous move between chapters, or skip by time when there are none. Chapters come from the show's feed if it has them, then from marks inside the audio file, then from a list of at least three times in the show notes. Ones from a separate file are kept with downloads, so they work offline.

To keep an episode on the phone, hold it and choose Download. That works on any connection, and it stays until you've played or removed it. To do it by itself, turn on "Download queued episodes" in a show's settings: its next 10 queued episodes download on Wi-Fi, and each is deleted once it's been played, expires or leaves the queue (one you've left part-way stays). An arrow beside the date means it's downloaded, and a ring means it's on its way. Downloads carry on while the app is closed, unless you swipe it away in the app switcher, and then they start again next time you open it. The player uses the downloaded copy when there is one. Downloads aren't included in the phone's backup.

## Run it on your iPhone

1. Open `aRSSPlayer.xcodeproj` in Xcode and sign in with your Apple ID (Settings, Accounts).
2. Create `player/Local.xcconfig` containing `DEVELOPMENT_TEAM = <your team ID>`. It's ignored by git.
3. Connect the iPhone, turn on Developer Mode (Settings, Privacy & Security), choose the phone in Xcode and press Run.

With a free Apple account the app stops opening after 7 days; press Run again to renew it. If the bundle ID is taken, change `app.arss.player` to one of your own.

## Find the log

In the Files app: On My iPhone, aRSS player, Listening log. There's one `.jsonl` file per day. These files are the full record and are never changed.

The Log button in the app shows your listening for a week, month or year: the total, a bar for each day or month, and how it splits between shows, times of day, outputs and speeds. Time is real time, so an hour played at 2× counts as half an hour. Everything is worked out from the files each time, so older listening is included. Tap an episode to see which parts you heard, replayed or skipped, and what happened each time you played it. With chapters, it also shows which you heard, replayed, skipped or haven't reached, and the overview counts how many you heard in full.

The share button there has two choices, and both show you what will be shared first. Nothing is sent by itself.

- **Share a picture:** a card for the period, or for one episode from its own page.
- **Export the log:** the period or everything, as JSON Lines (the full log) or [gPodder](https://gpoddernet.readthedocs.io/en/latest/api/reference/events.html) actions. Names of headphones and cars are left out. Paid shows often have an address that's yours alone, so shows with an address that looks private start switched off. That's a guess, so check the list.

## Tests

```
xcodebuild test -project aRSSPlayer.xcodeproj -scheme aRSSPlayer -destination 'platform=iOS Simulator,name=iPhone 17'
```

They play silent files and read feeds they make themselves, so they need no network. They delete those files when they finish. The UI tests tap through the main screens.

Debug builds also take launch arguments: `-fixtures <folder URL>` (feeds are read from files there named after the end of their address, with separate shows, places and log, whose files are saved in that folder too), `-media <file URL>` (played instead of any episode's audio) and `-progress <seconds>` (how often a playing episode is logged). Use `-media` when testing, because streaming a real episode counts towards the show's download figures.
