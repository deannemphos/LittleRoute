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
its test result bundle. Device checks are still required for background
location/audio, permissions, interruptions, and energy use. If the persistent
library cannot be opened, the app leaves it intact and disables import/editing
instead of accepting changes into a temporary store.


## Player

Tap the color swatches beside LittleRoute to switch between Cherry, Lemon,
Paper, and Lime. The rounded cover uses embedded MP3 artwork or a generated
route print. Tap its center to expand Music Zones or the context tag to see
why a context is active. The plus beside Library imports multiple MP3s, and
Queue opens Up next.

In My Music, switch to Contexts and drag songs onto the colored bubbles.
Scroll the bubbles sideways to reach more contexts. Select multiple songs
and tap a bubble to add a tag without removing existing tags.

Albums groups imported MP3s by embedded album and album artist, falling back
to the track artist. Tracks without album information appear in Unknown Album.
Open an album and choose Select Visible to tag its tracks together.

Display typography uses [Syne](https://github.com/google/fonts/tree/main/ofl/syne),
bundled under the [SIL Open Font License](LittleRoute/Syne-OFL.txt).

## Listening zones

The map uses interlocking, weighted context polygons instead of overlapping POI
circles. A broad park or beach can outweigh a smaller nearby venue; it is not a
nearest-place Voronoi map. Rendering and geographic lookup share the same bounded
10 m sampled score mesh, including holes and disconnected regions. These are
approximate listening areas inferred from MapKit POIs, not property boundaries.
MapKit may omit places. Ground outside the loaded core is unknown, not a confirmed
Traveling zone. Sub-mesh islands may be missed; synthetic reference fixtures are
checked outside a 20 m boundary-ambiguity band.

**Adaptation is opt-in.** Import MP3s before enabling location in the player or
Settings. Manual selection locks the context until you unlock it. Tracking
stops while locked or without music. After a minute paused outside the map,
settings or context details, tracking sleeps until needed. Background tracking
requires active playback, Always access and an explicit opt-in.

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
time-based rotation but retains confirmation. Weather and high-speed travel can
affect the music without moving geographic polygons; the status distinguishes
the geographic area, music context, and modifier reason.

The disc includes an Expand Map action, a full-screen map with boundary legend,
place details and a textual nearby-place list. Queue access and manual playback
remain available when location is denied. Background adaptation requests its
permission upgrade separately. Low-quality or unavailable evidence keeps the
last confirmed music rather than guessing a new context.

## Playback and library

Context queues contain exact tagged matches. When there are none, songs tagged
All (shown as Fallback) are used; All is not a universal tag. An automatic
switch with neither keeps the surviving tracks in the previous playable queue.
A current eligible song keeps its player and playhead. Transport, seek, library
edits and newer context changes cancel obsolete fade work. Transitions use
cancellable fade-out/fade-in by default. Settings also offers immediate
switching or finishing the current song. Launch restores a matching saved
position without starting playback.

MP3 imports have cancellation, progress and per-batch results, serialized updates, staged file
replacement and save-failure compensation. Library deletion requires confirmation.
Search and title/artist sorting do not filter the playback library. Tags without
an automatic detector remain stored and are labeled accordingly.

Tap a song title to play, the tag to edit contexts, or the heart to favorite.
Recent keeps the last 50 plays locally and can be cleared. Shuffle defers
recently played tracks. Use Preview Songs on the map to check matches without
changing the queue or enabling location.

Artwork requests are track-bound and downsampled off the main actor. Progress
updates live in a separate seek-control view. Decorative motion stops when hidden,
backgrounded or Reduce Motion is enabled. Low Energy and iOS Low Power Mode
disable disc rotation and spectrum analysis. The disc previews zone outlines;
tap it to open the interactive map. Tap the status below Queue for details.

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

General playlists, streaming and dual-player crossfade remain deferred.

## Equalizer, visualizer and custom places

The app plays through one `AVAudioEngine` (`EnginePlayer.swift`): players feed a
mixer, a five-band equalizer, then the output. Settings (the gear button) holds
the equalizer; gains are stored in UserDefaults and apply to all playback. The
main view's spectrum bars read a tap after the equalizer, and the tap only runs
while the bars are visible, playing, foregrounded and Reduce Motion is off. Unit
tests still inject `AVAudioPlayer`, so the engine path, the equalizer's sound and
the visualizer's level calibration have only been reviewed, not heard: qualify
them on a device, including interruptions and route changes.

The Places tab in Settings adds custom points of interest: a name, a pin, a
radius and the music context to play there, including Home and Work. They join
the weighted zones with a higher weight than MapKit places and follow the same
stable-switching rules. They are stored as JSON in UserDefaults, not SwiftData.
When nearby-place searches fail and there is no fresh snapshot, the zones are
built from custom places alone: their ground still switches music, and the
ground outside them is unknown (not Traveling), so the current music is kept.


## Development Resources
### Location
- https://stackoverflow.com/questions/75704998/looking-up-nearest-point-of-interest-using-mapkit
- https://developer.apple.com/documentation/mapkit/interacting-with-nearby-points-of-interest  
  - https://developer.apple.com/documentation/mapkit/mkaddressfilter/options
    - Filter by locality, zip code, neighborhood, etc
  - https://developer.apple.com/documentation/mapkit/mklocalsearch 
