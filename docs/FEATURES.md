[← Back to the README](../README.md)

# What each app does

A tick means the app has it today. A dash means it does not have it yet. The table was checked against the code of each app, and a feature I could not confirm for every app is left out rather than guessed. On the Android phone the TV Guide is a list of channels with what is on now and next, not the full grid.

| | Mac | iPhone | iPad | Android phone / tablet | Fire TV / Android TV |
|---|:-:|:-:|:-:|:-:|:-:|
| **Connections** | | | | | |
| Xtream Codes login | ✓ | ✓ | ✓ | ✓ | ✓ |
| M3U link | ✓ | ✓ | ✓ | ✓ | ✓ |
| M3U file from the device | ✓ | ✓ | ✓ | ✓ | ✓ |
| Stalker / Ministra portal | ✓ | – | – | ✓ | ✓ |
| Jellyfin, Emby, Plex | ✓ | ✓ | ✓ | ✓ | ✓ |
| HDHomeRun, TVHeadend, Enigma2 | ✓ | ✓ | ✓ | ✓ | ✓ |
| WebDAV server and local video files | ✓ | ✓ | ✓ | ✓ | ✓ |
| Custom User-Agent per connection | ✓ | ✓ | ✓ | ✓ | ✓ |
| Extra request headers per connection, and a proxy | ✓ | ✓ | ✓ | ✓ | ✓ |
| App DNS: encrypted DNS (Cloudflare, Google, Quad9, AdGuard or your own) for StreamSetu only, no VPN | ✓ (not yet for MPV) | ✓ | ✓ | ✓ | ✓ |
| **Watching** | | | | | |
| Live TV with groups and channel numbers | ✓ | ✓ | ✓ | ✓ | ✓ |
| TV Guide, XMLTV | ✓ | ✓ | ✓ | ✓ | ✓ |
| Catch-up for past programmes | ✓ | ✓ | ✓ | ✓ | ✓ |
| Radio mode | ✓ | ✓ | ✓ | ✓ | ✓ |
| Movies and series with resume and Up Next | ✓ | ✓ | ✓ | ✓ | ✓ |
| Multi-View, several channels at once | ✓ | ✓ | ✓ | ✓ | ✓ |
| Picture in Picture | ✓ | ✓ | ✓ | ✓ | – |
| Movies and episodes play in their own window you can move, resize and minimise, and a paused picture stays exactly where it was | ✓ | – | – | – | – |
| AirPlay | ✓ | ✓ | ✓ | – | – |
| Chromecast | – | – | – | ✓ | – |
| Sound keeps playing in the background, with lock-screen controls and a mini player | – | ✓ | ✓ | ✓ | – |
| Sleep timer | ✓ | ✓ | ✓ | ✓ | ✓ |
| Skip intro | ✓ | ✓ | ✓ | ✓ | ✓ |
| Search the whole catalog from inside the player, with All, Movies, Series and Live TV | ✓ | ✓ | ✓ | ✓ | ✓ |
| Go to an exact time | ✓ | ✓ | ✓ | ✓ | ✓ |
| Remembered audio, subtitles, speed and timing for each title or channel | ✓ | ✓ | ✓ | ✓ | ✓ |
| Subtitles from the subtitle service, with your own free key | ✓ | ✓ | ✓ | ✓ | ✓ |
| Picture tuning, brightness, contrast, saturation, gamma | ✓ | ✓ | ✓ | ✓ with mpv | ✓ with mpv |
| Volume boost above 100% | ✓ | ✓ | ✓ | ✓ | ✓ |
| Subtitle size, colour, position and background in the player | ✓ | ✓ | ✓ | ✓ | ✓ |
| Choose the resolution of a stream that offers several | ✓ | ✓ | ✓ | ✓ | ✓ |
| Stats overlay with decoder, bitrate, buffer and dropped frames | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sound keeps playing while you browse, with a small now-playing box | – | ✓ | ✓ | ✓ | ✓ |
| Subtitles from a file, and subtitle and sound timing | ✓ | ✓ | ✓ | ✓ timing with mpv | ✓ timing with mpv |
| Save a picture of the frame | ✓ | ✓ | ✓ | ✓ | ✓ |
| Programme reminders | ✓ | ✓ | ✓ | ✓ | ✓ |
| Swipe to change channel | – | ✓ | ✓ | – | – |
| Touch gestures in the player, double-tap skip, brightness, volume | – | ✓ | ✓ | ✓ | – |
| Player engines | AVPlayer + mpv | AVPlayer + mpv | AVPlayer + mpv | ExoPlayer + mpv | ExoPlayer + mpv |
| **Your library** | | | | | |
| Favorites, Watch Later, Recently Watched, Continue Watching | ✓ | ✓ | ✓ | ✓ | ✓ |
| Collections of your own | ✓ | ✓ | ✓ | ✓ | ✓ |
| Folders: reorder, hide, rename, PIN lock | ✓ | ✓ | ✓ | ✓ | ✓ |
| Search that works offline | ✓ | ✓ | ✓ | ✓ | ✓ |
| New-episode badge on series you watch | ✓ | ✓ | ✓ | ✓ | ✓ |
| Smart lists: Unwatched, Unwatched favorites, Added in 30 days | ✓ | ✓ | ✓ | – | – |
| Smart collections of your own: a saved rule (language, years, rating, added, unwatched, favourites, connection, words) | – | – | – | – | ✓ |
| Subtitle results ranked by how likely each is to match, each with the reason; automatic subtitles load only a confident match | – | – | – | ✓ | ✓ |
| Settings search, and an Essential or Advanced list of settings | – | – | – | – | ✓ |
| Projector mode: brighter pages, text and focus frame for projectors (video is not changed) | – | – | – | – | ✓ |
| Add-ons: extra connections described by a small file that can only reach the servers it names | – | – | – | – | ✓ |
| Playback capabilities: what the device reports about decoders, HDR and audio (read only) | – | – | – | – | ✓ |
| Search by actor or director, read from your playlists one movie at a time | ✓ | ✓ | ✓ | ✓ | ✓ |
| Queue: Play Next and Add to Queue | ✓ | ✓ | ✓ | ✓ | ✓ |
| Favorites in your own order | ✓ | ✓ | ✓ | ✓ | ✓ |
| Skip recap and Skip credits, as well as Skip intro | ✓ | ✓ | ✓ | ✓ | ✓ |
| For You row and a timeline of a film's whole franchise | ✓ | ✓ | ✓ | ✓ | ✓ |
| A different player engine for Live TV, movies, series and past programmes | ✓ | ✓ | ✓ | ✓ | ✓ |
| Quality and sound badges on movie and series pages (4K, HDR, Dolby Vision, Atmos, 5.1) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Subtitles fetched by themselves when a title has none in your language, with your subtitle service account | ✓ | ✓ | ✓ | ✓ | ✓ |
| Green tick on watched titles and a bar on started ones | ✓ | ✓ | ✓ | ✓ | ✓ |
| Filter Movies and Series by language, quality, rating, decade and watch status, in the Sort menu on Mac, iPhone and iPad and in the Filter panel on TV (which also has a box to find a filter by name and can narrow by connection) | ✓ | ✓ | ✓ | – | ✓ |
| "In folder …" on a movie or series page, showing where it sits and opening that folder (useful after a search) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Play the best version of a film first (4K, then 1080p, never a cinema recording first), with the next best tried if one does not play | ✓ | ✓ | ✓ | ✓ | ✓ |
| Opening: the television tuning in (about 7.5 seconds the first time, about 3 seconds after; Automatic or Off in Settings; a still picture with Reduce Motion; it cannot be skipped), and new start and setup screens with motion and haptics. On the Mac the opening is different: on pure black the app's destination icons (Live TV, Movies, Series, Podcasts, Music, Sports, Services, Library) cross the screen one at a time with their names, each lighting in your accent colour at the centre; they then come together, spin and become the StreamSetu symbol, and the name slides out from behind it (the first time only; every launch after it is a short version: the symbol turns once, like the top bar's, and the name slides out) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Smart Mix Home: Top This Week, Trending in Your Library, Because You Watched, Rediscover and a row in your preferred language, with a Shuffle recommendations button that never starts a sync | ✓ | ✓ | ✓ | ✓ | ✓ |
| Folders view for Movies, Series and Live TV: one row per folder, 20 at a time, a More tile, a Grid switch; a locked folder shows only its name and a lock | ✓ | ✓ | ✓ | ✓ | ✓ |
| Other languages and versions of a title, as a row on its page | ✓ | ✓ | ✓ | ✓ | ✓ |
| Cast row with photos (the details service; monograms when it is off) and a person screen with their titles in your library | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reworked title pages for movies and series, genre shelves on Home and Browse with an All time / Trending switch, and the same stars on a title everywhere (one shared rating rule) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Better matching of titles to artwork and details, with the artwork, episode-data and schedule services behind one layer (ids only; each can be turned off in Settings) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Weekly trending from the details service (on by default with the built-in key or your own, saved for at most 180 days), with the details service logo and notice in About | ✓ | ✓ | ✓ | ✓ | ✓ |
| Don't Recommend This; remove a title from Continue Watching and keep its history (Android marks it) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Three quick taps on a tab refresh the library | – | ✓ | – | – | – |
| Designed tiles for titles with no poster, and pictures that fail to load try again | ✓ | ✓ | ✓ | ✓ | ✓ |
| Locked and hidden folders left out of counts, search, recommendations, widgets, Watch Next, cast and similar titles, and never sent to the details service | ✓ | ✓ | ✓ | ✓ | ✓ |
| Play a stream in another app (VLC, MX Player, IINA, Infuse and others) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Profiles: up to four people on one device, each with their own favourites, collections, history and resume points, a kids profile that keeps locked folders hidden, and PINs | ✓ | ✓ | ✓ | ✓ | ✓ |
| Tonight: what is on now and next on your favourite channels, what is set to record, and the next episode of your series | ✓ | ✓ | ✓ | ✓ | ✓ |
| Guide alerts: add a word (a sport, a team, a show) and get a reminder when a programme with it is coming up | ✓ | ✓ | ✓ | ✓ | ✓ |
| Subscription end dates for playlists that report them (Xtream), with a warning from a week before | ✓ | ✓ | ✓ | ✓ | ✓ |
| A live channel that stops working tries the same channel in your other playlists | ✓ | ✓ | ✓ | ✓ | ✓ |
| Podcasts: search, follow and play, with your place kept | ✓ | ✓ | ✓ | ✓ | ✓ |
| Podcasts charts for the country you pick, and a row of the categories you like (Mac: Help, Get Set Up) | ✓ | – | – | – | – |
| Watch Privately: play one title, series or channel without leaving history, resume points, statistics, lock-screen details or anything to sync | ✓ | ✓ | ✓ | ✓ | ✓ |
| Your week: time watched, the most watched title, new episodes and subscriptions ending, with an optional Sunday evening notification | ✓ | ✓ | ✓ | ✓ | ✓ |
| Your usual time: what you often put on around the same hour, one tap to play, with an optional reminder ten minutes before | ✓ | ✓ | ✓ | ✓ | ✓ |
| Privacy report: what is kept on the device and what can leave it, with each item's current state | ✓ | ✓ | ✓ | ✓ | ✓ |
| Viewing limits for a kids profile: minutes a day and night hours, with the profile's PIN adding time | ✓ | ✓ | ✓ | ✓ | ✓ |
| Start from the beginning: a live programme that began a while ago can be played from its start through catch-up | ✓ | ✓ | ✓ | ✓ | ✓ |
| Offline Home: with no connection, Home shows the downloads that still play | ✓ | ✓ | ✓ | ✓ | ✓ |
| Now playing on your other devices, with Play here, over Wi-Fi sync | ✓ | ✓ | ✓ | ✓ | ✓ |
| "More with" a person you keep watching, built on the device from the cast already read | ✓ | ✓ | ✓ | ✓ | ✓ |
| Multi-view warns before opening more streams than your provider allows | ✓ | ✓ | ✓ | ✓ | ✓ |
| Record a programme every week | ✓ app must be open | – | – | – | – |
| Search Movies and Series by actor or director, and by a sentence such as "telugu movies 2024 unwatched" (running time, as in "under 2 hours", on Mac, iPhone and iPad only; on Android and Fire TV it is in the main Search) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Home screen widget for Continue Watching, and a Live Activity for downloads | – | ✓ | ✓ widget | – | – |
| SharePlay: watch a film or a live channel together over FaceTime, started from the player or from a film's page | – | ✓ | ✓ | – | – |
| Match the TV's frame rate to the video (24, 25, 30, 50, 60 Hz) | – | – | – | – | ✓ |
| Downloads to watch without a connection, with a ring that fills and a percentage on the button and the poster | ✓ | ✓ | ✓ | ✓ | – |
| Record a live channel | ✓ | – | – | ✓ | ✓ |
| Schedule a recording from the TV Guide | ✓ app must be open | – | – | ✓ | ✓ |
| Downloads delete themselves after you watch them (off by default) | ✓ | ✓ | ✓ | ✓ | – |
| Share a channel, movie or series as a `streamsetu://` link | ✓ | ✓ | ✓ | ✓ | – |
| All playlists together, Apple / Combined libraries, Android | ✓ | ✓ | ✓ | ✓ | ✓ |
| Hide, rename and check channels, Channel Manager, health check | ✓ | ✓ | ✓ | ✓ | ✓ |
| Watch statistics | ✓ | ✓ | ✓ | ✓ | ✓ |
| Artwork and details from the details service (built-in key, your own optional) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Parental controls | ✓ | ✓ | ✓ | ✓ | ✓ |
| Themes and accent colours | ✓ | ✓ | ✓ | ✓ | ✓ |
| Screen reader labels | ✓ | ✓ | ✓ | ✓ phone | – |
| Hindi and Telugu, the main screens; some text is still English | ✓ | ✓ | ✓ | ✓ | ✓ |
| **More like this** | | | | | |
| Suggestions under a movie or series by franchise, director, genre, cast and story, each with its reason | ✓ | ✓ | ✓ | ✓ | ✓ |
| **Music** | | | | | |
| Music tab: Listen Now built only from what you play, Explore charts by country and language with a full page behind every See all, Recently Added releases from your artists, Search, Radio and Downloads, and your songs as a table with columns you choose, sort and rearrange | ✓ | – | – | – | – |
| Your Library: songs, albums and artists you saved or play, playlists, history and local files, with Combine to find songs by person, language and decade | ✓ | – | – | – | – |
| Artist, album, film and song pages that link singers, composers, lyricists and actors, with credits, filmographies and soundtracks | ✓ | – | – | – | – |
| Player: queue, shuffle styles, autoplay, crossfade, Automix, equalizer, tempo, pitch and reverb, normalised volume, output device, sleep timer, a mini player and a full-window player | ✓ | – | – | – | – |
| Lyrics: many sources, word-by-word timing, translation and reading in your script, an editor and share cards, as a floating strip or in the side panel | ✓ | – | – | – | – |
| Sources you choose: public music services, your own Subsonic or Navidrome server, local folders, plugins and addons; scrobbling to Last.fm and ListenBrainz | ✓ | – | – | – | – |
| Listen Together, control from another device, global hotkeys, schedules, Shortcuts and a command line | ✓ | – | – | – | – |
| Titles, artists and albums shown in their own script when the graph holds that name | ✓ | – | – | – | – |
| **Assistant and your own services** | | | | | |
| Streaming services inside the app: a Services menu (can be pinned to the top bar) that opens each provider's own site in the app; sign-in and data are the provider's, and you can clear a service's data, with a themed Services panel, a card for each service in Settings and a message that says why a service did not load (Mac only) | ✓ | – | – | – | – |
| Get Set Up (Mac, Help menu, and once on first run), a full-window three-step screen in your theme: choose whether Music's own first run opens when you finish, the Podcasts chart country and categories, and which streaming services are pinned to the top bar; you can also skip adding a playlist and use Music, Podcasts and the services without one | ✓ | – | – | – | – |
| Optional page options for two streaming services (Mac only): skipping a video service's ads and community-marked sponsor segments, and hiding ads and upgrade prompts or muting audio ads on a music service (best effort, and against that service's terms), each off by default, each asking first with the risks explained, shown once when the service is first opened and any time in Settings; never in a kids profile or while locked | ✓ | – | – | – | – |
| Setu, an assistant in a chat bubble: finds something to watch, answers about your screen, settings and playback problems, and offers actions you tap to confirm (new; on iPhone and iPad it opens as a bottom sheet or popover; hidden in kids mode; on in iPhone and iPad 1.4) | ✓ | ✓ | ✓ | – | – |
| Bring your own AI: Apple Intelligence, Gemini, OpenRouter, Claude, OpenAI, Groq, NVIDIA, Ollama Cloud, or Ollama on your network, with each one's price and free limit shown | ✓ | ✓ | ✓ | ✓ without Apple Intelligence | ✓ without Apple Intelligence |
| Ask AI from the search box when a request finds nothing | ✓ | ✓ | ✓ | ✓ | ✓ |
| Search box commands: go to a screen, play, resume, last channel, add or remove a favourite or Watch Later | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sort and filter words in the search box ("top rated telugu movies", "newest series", "comedy not horror"), and moods ("date night", "something short") | ✓ | ✓ | ✓ | some words | some words |
| The watch-history service: tells the watch-history service what you watch and copies your watchlist into Watch Later, with your own app keys | ✓ | ✓ | ✓ | ✓ | ✓ |
| Linked accounts: play linked-account links with your own token (magnet links are not accepted on iPhone and iPad) | ✓ | ✓ | ✓ | ✓ | ✓ |
| **Sync and updates** | | | | | |
| iCloud sync between your Apple devices | ✓ | ✓ | ✓ | – | – |
| Sync on this network (Wi-Fi, no account) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Backup and restore, and automatic weekly backups | ✓ | ✓ | ✓ | ✓ | ✓ |
| Refresh playlists when the app opens | ✓ | ✓ | ✓ | ✓ | ✓ |
| Refresh while the app is closed | – | ✓ iOS decides when | ✓ iOS decides when | ✓ | ✓ |
| Siri and Shortcuts | – use Open URL links | ✓ | ✓ | – | – |
| Spotlight finds StreamSetu's screens and settings ("hardware decoding"); on iPhone and iPad, "Ask StreamSetu" in Siri and Shortcuts answers a how-to question on the device, and "Open a Setting" jumps to a screen. Locks, kids and hidden-folder settings are never indexed | ✓ (Spotlight only) | ✓ | – | – | – |
| `streamsetu://` links: play a channel or movie, search, open a tab, open a screen or setting (`atlas?id=`), pause, resume, sleep | ✓ | ✓ | ✓ | play and search | play and search |
| "Continue watching" row on the Android TV home screen | – | – | – | – | ✓ Android TV; not Fire TV |
| Updates itself | ✓ Sparkle | App Store, TestFlight | App Store, TestFlight | ✓ checks GitHub, asks before installing | ✓ checks GitHub, asks before installing |

Stalker portals are left out of the iPhone and iPad builds on TestFlight and the App Store, because Apple reviews a portal's set-top-box identity differently; the Mac and Android apps keep them. The iPad runs the iPhone app, laid out for the larger screen. On the Apple apps, Picture in Picture and AirPlay work for streams AVPlayer plays; a stream played by mpv does not support them. Android phones and tablets run the same app as the Fire TV, with a touch layout chosen automatically when the device is not a television. **Windows 0.2.0** (a zip: unzip it and run `StreamSetu.exe`; x64 and arm64; not signed, so SmartScreen may warn) has most of the Mac features and its own list in [windows/native/README.md](../windows/native/README.md); it also has the Smart Mix Home shelves, folder rows, the privacy rules above, other languages and versions (in the right-click menu), the cast row and the opening. It shows a new version and offers a checked download, and does not install it.

## Sync on this network

Any of your devices on the same Wi-Fi can share **favourites, Watch Later, collections and resume points** directly, with no account and no server, between Mac, iPhone, iPad, Android phones and Fire TV. It is **off by default**: turn it on in Settings, under Sync on this network, then open **Add a device** on both devices and confirm that both show the same six digits. Everything is encrypted between the two devices, and an unpaired device is refused. The protocol is written down in `docs/WIFI-SYNC.md`.

## iCloud sync

On the Mac, iPhone and iPad, **iCloud sync** keeps your setup the same on every device signed in to the same Apple ID. It is **off by default**: you turn it on in Settings, under iCloud.

- It carries your playlists, favourites, collections, watch history and resume positions, folder organisation and settings.
- Your playlist logins can travel in iCloud Keychain, which Apple encrypts end to end. There is a separate switch for this, so you can leave logins off and type them on each device instead.
- The data is stored in your own private iCloud, not on our servers. We cannot see it.
- Settings shows the sync status, **Sync Now**, and **Erase iCloud Data** to remove what was stored.
- Android phones, Android tablets and the Fire TV have no iCloud, since it is an Apple service. They keep their data on the device, and can save and restore a backup.

## Each app in a few words

- **Mac**: the full app. A top bar for Home, Live TV, Movies, Series and TV Guide, a list of folders and shortcuts beside each, Cmd+K search, a Multi-View window, a Files screen for local videos and WebDAV servers, a Command Center for managing folders and channels, statistics, and automatic updates.
- **iPhone**: Home, Live TV, Movies, Series and More in a tab bar. A full player with Picture in Picture, AirPlay, swipe to change channel, catch-up, radio mode, sleep timer and a mini player. Multi-View, reminders for programmes, Siri and Shortcuts ("Play BBC One in StreamSetu"), backups, and iCloud sync.
- **iPad**: the iPhone app on a larger screen, with the same features.
- **Android phone and tablet**: the iPhone layout in a touch design. Poster and channel grids, sheets for menus, folder chips, a banner, Live TV channels that load as you scroll, and a player you tap, drag and swipe, with chips for picture, sound, subtitles and speed, which turns with the phone. Sound keeps playing when you leave the app, with controls on the lock screen and a mini player; it can also cast to a Chromecast.
- **Fire TV and Android TV**: made for the remote. A sidebar that opens with Back, folders beside the content, hold OK for a menu that slides in from the right edge over the page, a Live TV screen that plays the channel you pick in a preview beside the list, with what is on now and next taken from your downloaded guide or, when that has nothing, from the provider, folders with their own icons and long names that scroll, a faster TV Guide, Back from a live channel's fullscreen always returns to Live TV with that channel still playing, a player that opens and closes with no animation around the picture, a message that names the wait when a one-connection provider is closing the last stream, a player with one row of controls that each say what is playing (sound and subtitles, speed, picture size, player) and open their choices, with the question before leaving a movie drawn on the picture instead of in a pop-up, a one-line stream summary that shows for 5 seconds when playback starts, holding Left or Right to skip faster the longer it is held, a smoother player, a player with number keys for channels, and quiet interface sounds.
