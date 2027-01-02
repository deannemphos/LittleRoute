# LittleRoute
A geolocation context-based music app written in Swift for iOS

## Building and testing

The Xcode project is the canonical app build and requires macOS, Xcode, and an
iOS 18.1-or-newer SDK/simulator. Windows Swift cannot build the Apple frameworks
used by this app. `Package.swift` is an auxiliary xtool manifest, not an
equivalent app packaging or testing path.

Create the gitignored `LittleRoute/Music` directory before building a clean
checkout, then select an installed iPhone simulator in the **LittleRoute** scheme.
For command-line testing, use its explicit UDID rather than a device name with
an implicit latest runtime:

```sh
mkdir -p LittleRoute/Music
xcrun simctl list devices available
xcodebuild test -project LittleRoute.xcodeproj -scheme LittleRoute \
  -destination 'platform=iOS Simulator,id=<installed-simulator-UDID>' \
  CODE_SIGNING_ALLOWED=NO
```

The iOS Build and Test workflow selects an available iPhone by UDID and uploads
its test result bundle. The launch performance test runs in the Nightly Performance
workflow instead, which can also be started by hand. Device checks are still required for background
location/audio, permissions, interruptions, and energy use. If the persistent
library cannot be opened, the app leaves it intact and disables import/editing
instead of accepting changes into a temporary store.


## Player

The place sets everything on screen: ground, art, character, map and accent
follow the current `MusicContext`. People never pick a theme. Names for the art,
icons and palettes come from `storageKey`.

The map sits on the spinning cover, with the character at its centre and an icon in each
zone that has room; tap it for the full map. Before location is
allowed a pin takes its place and asks. Tap or drag anywhere on
the progress bar to seek. The cover's rim shows the whole song too.
The row under it names the playback device and opens the system route picker.

On an open iPhone Duo the queue stays in the left third of the player. Settings, Library
and the library's own buttons stack on the right edge instead. Other screens are unchanged.

In Library, hold a song and drag it to a bubble to add that context. Tap a bubble
to go inside. There, play starts that context and holds it, and double-tapping a song or
its long-press menu takes it out. Holding a song without
moving opens Favorite, Play next and Delete. The funnel beside search holds
Favorites, Recent, Albums and sorting. Contexts edits one song, or many at once.
Opening Contexts from an album starts with its songs selected.

Plus adds songs or creates a playlist. Playlists sit beside the Library title;
tapping one shows its songs, and the play button makes it the active one and starts the
music, still following the place. While one is active, contexts choose only from its songs. An empty playlist plays the
whole library. Hold a title to rename or delete it.

Six short tips teach this, one at a time, where each thing happens: the pin, the map,
dragging a song, opening a bubble, taking a song out, and following the place again
after a song played by hand holds the music (`Components/Walkthrough.swift`). Doing
the thing ends its tip. Show Tips Again in Settings brings them back at the next launch.

Library, Contexts, import results, the song picker and Settings are on paper, light or
dark with the system (`Design/SystemAppearance.swift`). The loading screen appears only
when the library is slow to open.

Liquid Glass in Settings switches every filled control between solid, the default,
and glass (`Design/Surface.swift`). The Contexts selection panel is always glass.
Reduce Transparency, Low Energy and Low Power Mode keep everything solid.

Pulse with Music in Settings shows an outline around the playback bar's circle that grows by
up to 20% with the loudness of the music. The lights in the background brighten with it, and the
radio's speaker swells by up to 6%. All of it stays still with Reduce Motion, Low Energy or
Low Power Mode.

Background in Settings picks the original art, flat 3D models, or the same models with
grease pencil outlines. Only the five watercolor contexts have 3D versions. The models are in
`art/backgrounds/backgrounds.blend`, which `build.py` beside it generates and renders:
`blender -b --factory-startup -P art/backgrounds/build.py` (Blender 4.5). It overwrites edits
made in the `.blend`.

The bright cutouts for Pulse with Music come from `art/backgrounds/glow.py`, run the same way. Run it
again after changing any background.

[Plus Jakarta Sans](https://github.com/google/fonts/tree/main/ofl/plusjakartasans)
is bundled under the [SIL Open Font License](LittleRoute/PlusJakartaSans-OFL.txt).

To see the design without a library, launch a debug build with
`--ui-testing --sample-library --context beach` (any storage key), and optionally
`--playing` or `--zones-fixture`. Tips stay off under `--ui-testing`; add `--tips` to
start the walkthrough from the beginning.

## Listening zones

The map uses interlocking, weighted context polygons instead of overlapping POI
circles. A broad park or beach can outweigh a smaller nearby venue; it is not a
nearest-place Voronoi map. Rendering and geographic lookup share the same bounded
10 m sampled score mesh, including holes and disconnected regions. These are
approximate listening areas inferred from MapKit POIs, not property boundaries.
Places with few neighbors reach up to three times farther, capped at 600 m.
MapKit may omit places. Ground outside the loaded core is unknown, not a confirmed
Traveling zone. Sub-mesh islands may be missed; synthetic reference fixtures are
checked outside a 20 m boundary-ambiguity band.

**Adaptation is opt-in.** Import music before enabling location in the player or
Settings. Manual selection locks the context until you unlock it. Tracking
stops while locked or without music. After a minute paused outside the map,
settings or context details, tracking sleeps until needed. Background tracking
needs an opt-in and active playback. While Using access continues tracking that began in
the foreground, with a minute's grace when paused; Always is optional and also lets it
start from the lock screen.

**Stable mode is the default.** Crossing an outline does not immediately change
music. Automatic changes require:

- Fresh, ordered fixes with horizontal accuracy at most 50 m.
- A position more than `max(25 m, reported accuracy)` inside the candidate.
- At least 30 seconds (15 or 60 seconds optionally) and three consistent fixes, with no evidence gap over 15 seconds.
- At least 90 seconds since the last confirmed music-context change.

While tracking is active, cached zones refresh after ten minutes even when
stationary. Refresh Zones shares any search already in progress and waits for
a fresh location if needed, without bypassing these rules. Switch Now is
separate and requires a fresh, reliable candidate. Opt-in Variety allows
time-based rotation but retains confirmation. Weather and speed can
affect the music without moving geographic polygons. Above 35 mph the context is Driving,
which borrows Traveling songs until some are tagged Driving; Traveling is ground with no
nearby place. The area, modifier reason and edge distance show only in Debug Mode, which
release builds leave out. The Apple Weather credit shows when weather influences the music.

The full map shows the zones, nearby places as a list, why this music is playing,
and the context lock. Every context has its own fine dither (`ZoneTexture.swift`) on
both maps, so zones differ by more than color. Queue access and manual playback
remain available when location is denied. Low-quality or unavailable evidence keeps the
last confirmed music rather than guessing a new context.

## Playback and library

Context queues start with exact tagged matches; with fewer than five, songs tagged All
follow. When there are none, songs tagged All are used; All is not a universal tag. Play
next songs come first and survive queue changes until played. An automatic
switch with neither keeps the surviving tracks in the previous playable queue.
A current eligible song keeps its player and playhead. Transport, seek, library
edits and newer context changes cancel obsolete fade work. Transitions use
cancellable fade-out/fade-in by default. Settings also offers immediate
switching or finishing the current song. Launch restores a matching saved
position without starting playback. The lock screen shows the song's cover. After a media
services reset the song returns paused where it was.

Imports accept MP3, M4A, AAC, WAV, AIFF, FLAC and CAF files. They have cancellation, progress and per-file results, serialized updates, staged file
replacement and save-failure compensation. `ImportSession` publishes them. A skipped duplicate
can replace the library's copy from the results, keeping its contexts. Library deletion requires confirmation.
Search and title/artist sorting do not filter the playback library.

Tap a song to play it; that holds the context, even after a relaunch, until you press the
lock on the player or unlock it in Settings or the full map (`ContextHold.swift`). Rewind restarts a song after its first three seconds. Recent keeps the last 50 plays locally and can be cleared. Shuffle is on each time the app opens, and defers
recently played tracks. Use Songs by context on the map to check matches
without changing the queue.

Artwork requests are track-bound and downsampled off the main actor. Progress
updates live in a separate seek-control view. Decorative motion stops when hidden,
backgrounded or Reduce Motion is enabled. Low Energy and iOS Low Power Mode
stop the cover and the icons' moves and turn glass solid.

## Validation and release limitations

The test targets cover weighted geometry, stable evidence, request cancellation,
queue/fade races using generated valid audio, import/delete recovery, on-disk
migration and view-independent playback coordination. Debug UI fixtures use
synthetic places without live location/weather requests. CI captures the expanded
map in its test result bundle.

V3 and V4 have identical stored shapes. The migration plan intentionally uses one
shared shape for both rather than attempting an equal-model migration, and
normalizes legacy tags before applying V5's name uniqueness constraint. Frozen
schemas and stored context keys are preserved.

Geometry and transition helpers can also compile without Apple frameworks; that
does not validate the iOS app. Simulator builds/tests do not establish device
frame rate, memory, energy, locked-device adaptation, audio interruptions or
permission behavior. Qualify those on a physical iPhone before release. Weather
requires correctly configured WeatherKit entitlements and connectivity; failure
does not prove a provisioning fault.

Streaming and dual-player crossfade remain deferred.

## Equalizer and custom places

The app plays through one `AVAudioEngine` (`EnginePlayer.swift`): players feed a
mixer, a five-band equalizer, then the output. Settings (the gear button) holds
the equalizer; gains are stored in UserDefaults and apply to all playback. Unit
tests still inject `AVAudioPlayer`, so the engine path and the equalizer's sound
have only been reviewed, not heard: qualify them on a device, including
interruptions and route changes.

The Places tab in Settings adds custom points of interest: a name, a pin, a
radius and the music context to play there, including Home and Work. They join
the weighted zones with a higher weight than MapKit places and follow the same
stable-switching rules. They are stored as JSON in UserDefaults, not SwiftData.
When nearby-place searches fail and there is no fresh snapshot, the zones are
built from custom places alone: their ground still switches music, and the
ground outside them is unknown (not Traveling), so the current music is kept.

Active Contexts, under Automatic Playback in Settings, turns contexts off. A
disabled context's places and custom places are dropped before the zones are
built, so the next closest context takes that ground; disabled weather neither
scores nor damps outdoor places. Song tags and custom places are kept. Traveling
is the fallback and cannot be turned off. Towns and Streets have no map signal, so they are
listed only while a custom place uses them.


## Development Resources
### Location
- https://stackoverflow.com/questions/75704998/looking-up-nearest-point-of-interest-using-mapkit
- https://developer.apple.com/documentation/mapkit/interacting-with-nearby-points-of-interest  
  - https://developer.apple.com/documentation/mapkit/mkaddressfilter/options
    - Filter by locality, zip code, neighborhood, etc
  - https://developer.apple.com/documentation/mapkit/mklocalsearch 
