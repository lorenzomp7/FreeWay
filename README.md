# FreeWay

<p align="center">
  <img src="assets/banner.png" alt="FreeWay" width="360">
</p>

[Versione italiana](README.it.md)

FreeWay is a Flutter app (website and Android app) for getting from one place
to another. It is for everyone, and especially for people with disabilities. It
calculates accessible routes for wheelchair, on foot, by car and by public
transport, and collects reports of architectural barriers made by the
community. It is an Enactus UniBs 2024 / 2025 project.

## Try it in the browser

[Open FreeWay on GitHub Pages](https://lorenzomp7.github.io/FreeWay/)

When the link is shared, the preview image `assets/social-preview-2.png`
(1280×640, copied to `web/social-preview-2.png` and set in `og:image`) is shown.
The same image has to be uploaded by hand as the repository's "Social preview"
in Settings → General: GitHub does not allow setting it through the API.

The workflow `.github/workflows/pages.yml` publishes the app on GitHub Pages on
every push to the `main` branch. The page checks the published version before
starting the app. It checks again when you return to the tab and every minute
while the tab is visible. If a newer version is available, the page reloads.
The startup files are identified by the commit.

## Android app

The Android app has the identifier `it.lorenzomp7.freeway` and uses the same
Flutter code as the website. The workflow `.github/workflows/build-apk.yml`
builds it on every change; on pushes to `main` it publishes the APK
`FreeWay.apk` in the "Ultima build" release, which can be downloaded from the
repository's Releases page. On `main_claude` and in pull requests it only
builds. It uses the same optional key as the website (`CARTO_KEY`) and the same API
server (the OpenRouteService key is only on the server, not in the APK).

## Features

- Sign in with email and password or with Google (Firebase Auth), or as a
  guest without an account: a guest can look at the map, routes and reports
  but cannot write. Only with an account: traffic and HERE services (an extra
  walking route, roadworks and closures, a fallback for public transport and
  search), through the API server in `tools/traffic-worker/` (Oracle VM, with
  Render as backup).
- Map with OpenStreetMap data and the user's position (GPS, with an estimate
  from the IP address if GPS is not available), with a light and a dark theme.
  With a CARTO key (`CARTO_KEY`) the images are Voyager (in both themes) at
  double resolution, sharp on phones; without it, they are the OpenStreetMap
  tiles. Zoom goes up to level 19.
- Search with the same steps as Google Maps:
  1. tapping the box shows recent searches, saved on the device (they can be
     removed one by one);
  2. while you type, Photon suggestions arrive, with an icon for the type of
     place and the distance from you; places near the area in view and those
     already searched come first. Enter picks the first result; if there is
     nothing, the app says so;
  3. once a place is chosen, the map goes there, highlights it and shows its
     card with distance, nearby reported obstacles and the buttons
     "Directions", "Start" (route from your position and navigation right
     away) and "Share" (copies an OpenStreetMap link);
  4. in "Directions" the start is your position, the route is calculated by
     itself and you pick the mode: "Wheelchair" or "On foot". Each field
     offers "Your location", "Choose on map" (move the map under the pin and
     press "Done") and recent searches.
- Accessibility filters in search: tapping the destination box shows
  "Wheelchair accessible", "Disabled parking" and "Accessible restrooms". Once
  a filter is chosen, the app searches OpenStreetMap (through Overpass) for
  places tagged that way within 800 m of the map centre and lists them from
  the closest; tapping one opens its card like the other results.
- A new search can start even if the previous one is still running. Searches
  already made are kept in memory. Nominatim returns the address of points
  chosen on the map.
- Wheelchair routes are calculated with the OpenRouteService profile, which
  avoids steps, slopes and uneven surfaces; reported obstacles that block are
  passed as areas to avoid. Without an account (guests) or if the service
  does not answer, or without the OpenRouteService key on the server, the app uses Valhalla on the public FOSSGIS server, with
  the `wheelchair` pedestrian cost (it avoids steps, but in practice not
  slopes; here too the obstacles that block are areas to avoid). If Valhalla
  does not answer either, it uses the OSRM pedestrian profile on
  `routing.openstreetmap.de` and tries a detour around the first obstacle that
  blocks. Obstacles along the route are measured from the nearest segment, not
  just from the vertices. The card says which service calculated the route and
  how complete the data is: complete with OpenRouteService, partial with
  Valhalla (which reports only stairs), unverified with OSRM. An OSRM route
  has no score ("Unverified"), is never "Recommended" and comes after the
  verified ones, with the warning "Walking route not checked for wheelchairs:
  possible steps". With "On foot" the app looks for the fastest route
  (`foot-walking` profile or OSRM pedestrian) and counts obstacles without
  detouring.
- Ordering of wheelchair routes with a single cost in seconds
  (`lib/services/route_cost.dart`, constants in `route_cost_tuning.dart`): the
  time to travel it (with the personal speed and, on sloped segments from
  OpenRouteService, Tobler's function with the maximum at -5%) plus a penalty
  for each difficulty: 40 minutes for an obstacle that cannot be passed, 1
  minute for one that slows you down, one hour for steps or stairs, 15 minutes
  for roadworks, 10 seconds per metre for steep climbs, 1 per metre for uneven
  surface, 5 minutes per kerb, 45 seconds per busy point, 1 minute per
  kilometre with partial data and 10 minutes if the worst segment is below
  30%. Unverified data and exceeded limits are bands that count more than any
  penalty: an OSRM route never goes ahead of a verified one, and one beyond the
  limits never goes ahead of one within the limits. So 400 m with a pothole
  beat 3 km without obstacles. At equal cost, the better worst segment wins,
  then the shorter one. After the first, "Avoid obstacles" shows a route with
  fewer blocking obstacles, "Shorter" the shortest one. Under the cards a line
  explains the extra minutes compared with the fastest route: "+4 min to avoid
  2 obstacles". By car the same cost applies, with the driving time.
- Average accessibility and worst segment: each segment between two vertices
  is split into pieces of at most 20 m, each with a score from 0 to 100 (the
  lowest among slope, surface, steps, roadworks, kerbs and nearby obstacles).
  The card shows the length-weighted average; the bar is green, yellow or red
  according to the worst segment (from 70, from 30, below) and next to it
  there is "· worst 0%". The chip "Average 96% · Worst segment 0%" centres the
  map on the segment and announces it to the screen reader ("Worst segment:
  0%, steps or stairs, 490 m from the start"). A warning without a position
  (Valhalla without indices, kerbs or obstacles that are not positioned)
  lowers the average for its metres and, if it is the minimum, the chip stays
  disabled.
- Severity of obstacles: each type has a typical severity (`kObstacleImpact` in
  `lib/models/obstacle.dart`): "blocks" (missing ramp or lift, step, slope too
  steep, turnstiles, lift out of service, building sites), "slows down"
  (potholes, gravel, narrow doors, poles, cars on the pavement, clutter) or
  "informs" (junctions with poor visibility, signs). In a wheelchair, only the
  obstacles in "Obstacles I cannot pass" become areas to avoid (at first those
  that block), those for which the reporter answered "Blocks the way" and
  those for which the majority answered "No" to "Can you get through?"; an
  answer "You can pass, but it slows you down" from the reporter removes
  them. The others stay on the map and in the count ("2 passable obstacles").
  If the obstacles to avoid exceed the service limit (100 for OpenRouteService,
  60 for Valhalla), the most severe ones go in first, then those closest to
  the line joining start, stops and arrival.
- "By car" mode, for people who drive or are driven: the app searches
  OpenStreetMap for disabled parking within 500 m of the destination,
  calculates the car route (OSRM) to the two closest and from there the
  wheelchair route to the entrance. On the map the car segment is dark blue;
  the card says which parking, how many spaces and how many metres remain. In
  navigation the app says "Park in the reserved space…" and, once you leave the
  car, recalculates for wheelchair. If no parking is tagged nearby, it says so
  and takes you by car to the destination.
- "Public transport" mode: buses, trams, metro and trains from
  [Transitous](https://transitous.org) (free, worldwide, open source MOTIS
  engine), always with the wheelchair profile for walking segments and
  transfers. Each card shows real times ("8:00 → 8:25"), the chain of vehicles
  and whether they are accessible ("Wheelchair accessible vehicles", "1 vehicle
  not accessible" or "Vehicle accessibility not indicated"); trips with a
  non-accessible vehicle go to the bottom. Under the cards there are the
  vehicles one by one and the mandatory link to the sources. In navigation:
  "Board bus 10 towards Centre at the stop…" and "Get off at…"; with public
  transport it does not recalculate automatically. Transitous usage rules are
  followed: only `api.transitous.org`, a 2-minute cache and at least 5 seconds
  between two requests, a link to the sources and the project contact on the
  "About us" page. Transitous asks that the project be open source (it is: MIT
  licence) and, above 720 requests a day, to notify them on Matrix. Coverage:
  Trenord and many Lombard operators yes, Brescia Mobilità (urban buses and
  metro) not yet.
- Disabled parking on the map: the blue "P" button shows the bays and car parks
  with reserved spaces in the area in view (from OpenStreetMap, through
  Overpass); tapping one shows spaces, fee and maximum duration, with
  "Directions by car".
- Shared obstacle reports on Cloud Firestore (collection `segnalazioni`): you
  long-press the map or use the "Report an obstacle here" button. Tapping an
  obstacle shows its details; you can confirm it is still there or remove it.
  Temporary obstacles disappear from the map and routes if nobody confirms they
  are still there, after a time that depends on the type: 1 day for a parked
  car, 3 days for rubbish and clutter, 30 days for a building site (14 for the
  others). Each confirmation restarts the count; the data stays on Firestore.
- In a report, once the type is chosen, the optional question "Can you pass?"
  ("Blocks the way" or "You can pass, but it slows you down") starts from the
  type's typical value; it is saved only if the reporter taps it (field
  `impact`) and for that report it counts more than the type's severity. The
  obstacle card shows it ("According to the reporter: …"). When confirming an
  existing report the answer is not saved.
- Category filters and grouping of nearby obstacles.
- Step-by-step navigation with voice instructions in Italian or English,
  recalculation when you leave the route and the screen always on during the
  trip. The position is projected onto the nearest segment of the route (not
  the vertex), so distances and progress are measured along the track. The voice
  announces each manoeuvre at most three times: "Continue for 300 metres" after
  the previous manoeuvre, "In 100 metres, turn right" and finally "Turn right",
  followed by "then…" if the next manoeuvre is within 40 m. You are off route
  only with two consecutive positions more than 30–70 m from the track (the
  threshold grows with GPS uncertainty; above ±60 m the position does not
  decide), and recalculation happens at most every 10 seconds. A reported
  obstacle on the route is announced by voice about 45 seconds ahead at the
  current speed (between 35 and 80 m ahead along the track; 80 m if the speed
  is unknown). Announcements do not overlap: an obstacle is not announced at the
  same time as a manoeuvre, and at least 8 seconds pass between two obstacle
  announcements.
- On arrival the app says which side of the street the destination is on ("the
  destination is on the left"), on screen and by voice, like "X on your left"
  in Google Maps: the side is calculated from the direction of the last
  segment.
- Clear GPS states: a light-blue circle around the position shows its
  uncertainty (large if the position is estimated from the network); in
  navigation the panel warns if the position is imprecise (beyond ±40 m) and,
  if the GPS is silent for 30 seconds and does not answer even a direct
  request, it says "GPS signal lost" (also by voice) and then "GPS signal
  found". If the position cannot be found, the app distinguishes denied
  permission from missing signal and suggests moving outdoors.
- Position filter: only a position newer than the last one is used and, while
  the last one is fresh, much less precise ones (for example a network estimate
  after a good GPS fix) and jumps impossible to reach at 8 m/s, taking the
  uncertainty into account, are discarded. After three discards in a row the
  position is accepted anyway. Outside navigation, a network estimate does not
  replace a GPS fix from the last 2 minutes.
- Route warnings, like "This route has stairs" or "Steep hill" in Google Maps:
  with OpenRouteService the app asks for slope, road surface and type of way and
  reports steps, climbs and descents above 7% (in a wheelchair: above the
  chosen limits, in the direction of travel), 4–6% slopes and uneven surfaces
  (gravel, cobblestones, dirt road…), with the metres and position of each
  segment. In a wheelchair, steps, steep climbs, roadworks and uneven surfaces
  weigh on the cost and lower the score of the pieces they are in. Valhalla
  reports only stairs and escalators (from its manoeuvres); with OSRM this data
  is not available and the card shows "Unverified" in place of the score.
- Place accessibility in its card, like the "Accessible entrance / restroom /
  parking" items in Google Maps: from OpenStreetMap (through Overpass) the app
  reads whether the place is wheelchair accessible (`wheelchair`), the
  accessible restroom (`toilets:wheelchair`), the description
  (`wheelchair:description`), the building entrances (`entrance` with
  `wheelchair`) and disabled parking within 150 m. If Overpass does not answer,
  the card works without it.
- Route to the accessible entrance: in directions the arrival moves to the
  wheelchair-accessible entrance (or, if there is none, to the main one not
  marked as inaccessible) instead of the centre of the building. Entrances
  appear on the map (green accessible, red with steps, grey no information) and
  tapping one makes the route arrive there.
- During navigation, passing within 25 m of an obstacle reported by others, the
  app asks "Is it still there?" (also by voice): "Still there" confirms it,
  "Gone" removes it (only with an account, or if it is yours), "Not sure"
  closes without saving anything. It asks once per obstacle and the question
  disappears after 45 seconds or when you move away.
- "Gone" also for people who cannot remove someone else's report (the old
  anonymous accounts): they vote, and when at least two people have said the
  obstacle is gone (after the last confirmation) the app stops showing it and
  using it in routes. A later confirmation makes it reappear.
- Distance-weighted votes (point 32): within 150 m plus the GPS accuracy (at
  most 200 m) a vote is "on site", otherwise "from afar" (also without a
  position or with one older than 2 minutes). Votes from afar are shown in the
  card ("Gone: 1 person on site, 2 from afar") but do not remove the obstacle,
  do not count for "can pass" and do not extend its duration; "The obstacle is
  gone" from afar on someone else's report becomes a vote. A report made far
  from the chosen point stays "Reported remotely" until someone confirms it on
  site. The position is not saved: only which list the vote ends up in.
- Duplicate reports grouped (point 9): reports of the same category within 10 m
  (25 m between two building sites) become a single obstacle, with a dot on the
  marker with the number of people, "Reported by 3 people" and the other types
  in the card, the furthest expiry and a single obstacle in the route count.
  "The obstacle is gone" (whether it resolves or is a vote, on site or from
  afar) only concerns the reports of the main type; those of other types
  remain. The group disappears for "gone" votes only if each of its reports has
  enough. The card shows reliability (To verify, Reported, Confirmed by several
  people) calculated from different people, recent confirmations, votes from
  afar (half weight) and "unreliable" reports.
- "Report a problem" in the card (points 33 and 59): recognisable person or
  licence plate, offensive content, irrelevant photo, outdated photo, false or
  unreliable report. The first two hide the photo immediately if reported by a
  registered account; from a guest they count as one of the two reports needed
  for the other photo reasons (two people, at least one with an account). A
  photo that is already hidden can no longer be reported. "False" lowers
  reliability. The hidden photo is seen only by the person who took it ("under
  review") and the administrator, who checks it from "To review" in the menu
  (see docs/firebase-setup.md). The lists `photoFlaggedBy` and `unreliableBy`
  with user codes are readable by those who are signed in, like votes; the
  reason is only in the moderation document.
- On arrival the app asks "How was the entrance?" (Accessible, With steps, I
  could not find it), also by voice. The question closes by itself after 60
  seconds and appears at most 2 times a day and 5 a week. Answers go into the
  Firestore collection `ingressi` and the place card summarises them ("Entrance
  according to people who arrived here: accessible for 3 people"), counting
  those within 40 m and from the last year.
- After leaving the route and recalculating, the app asks "Did you change route
  because of an obstacle?" (also by voice): with "Yes, report" the report opens
  at the point where the route was left. It asks once per trip, only to people
  who are signed in, and not if there is already a reported obstacle within 40
  m; the question disappears after 45 seconds.
- "Can you get through in a wheelchair?" (Yes, With difficulty, No): answered
  from the obstacle card or in navigation, right after saying "Still there". The
  card summarises the answers; when at least two people say "Yes" and they are
  more than those who say "With difficulty" or "No", wheelchair routes no
  longer avoid that obstacle and do not count it. If instead those who say "No"
  are more than those who say "Yes" and "With difficulty" together, the
  obstacle is avoided whatever its type.
- "Thanks to the reporter": from the card of an obstacle reported by others you
  can thank the reporter, once. The card shows how many people thanked, and the
  reporter, when reopening the app, reads "N people thanked you for your
  reports" (the count already seen stays on the device).
- If the app closes during navigation, on reopening (within 3 hours) it asks
  "Are you still going to…?" and with "Resume" it recalculates the route from
  the current position with the same mode.
- "Search along the route" in the route card, like "Search along route" in
  Google Maps: wheelchair-accessible restrooms, benches (including stops with a
  bench) and drinking fountains within 80 m of the track, searched on
  OpenStreetMap through Overpass and shown on the map with the distance from
  the start. The card also reminds that routes may not reflect real road
  conditions.
- Intermediate stops: tapping a restroom, bench or fountain along the route adds
  it as a stop (up to 3). The route goes through the stops, which are removed
  from the card; in navigation the app says "You have reached the stop".
- Weather warnings with Open-Meteo (free, no key): with rain, snow, temperatures
  near zero or intense heat the route card says so (slippery ramps, ice,
  fountains) and navigation repeats it by voice at departure.
- Voice settings in navigation: voice on or off, language, announcements (full
  or short: only the manoeuvre when it is time, arrival and obstacles), volume
  (low, medium, high) and speed (slow, normal, fast), with "Try the voice". The
  choices stay on the device. Tapping the instruction replays it.
- Home, Work and saved places, like in Google Maps: in the place card "Save"
  stores it as Home, Work or with a name of your choice. Tapping the search box
  shows the Home and Work shortcuts and the saved places; while typing, saved
  ones come first. They stay on the device, like recent searches.
- Photos in reports: you can take or choose a photo of the obstacle. The app
  reduces it to 1280 px and compresses it, then saves it in the Firestore
  collection `foto` together with the report; it is seen by opening the
  obstacle card. The card reminds you not to frame people or licence plates.
- "Share trip", like "Share trip progress" in Google Maps: during navigation the
  app copies a link (`?viaggio=…`) to send to whoever you want. Whoever opens
  it sees on the map where you are, the destination and the estimated arrival,
  even without an account. The position updates at most every 10 seconds; the
  sharing ends on arrival, with "Stop sharing" or after 4 hours, and contains
  neither name nor email.
- "Save for offline use" in the route card: saves in the browser (Cache
  Storage) the map tiles of a 120 m corridor around the route, at zoom 15 and
  16 and at most 160 tiles, and keeps them for a week. The limits are there to
  avoid downloading large areas from the tile servers. If the network drops
  during navigation the app says so (also by voice), the map stays visible,
  navigation continues on the route and recalculation restarts when the network
  returns. The app must be opened with the network: the service worker is
  deliberately disabled, to avoid serving old versions.
- "Route options" (icon with sliders in the route card), like "Route options"
  in Google Maps but for wheelchairs: maximum uphill and downhill, separate (3,
  6, 7, 10 or 15%), kerb to go up and to go down, separate (3, 6 or 10 cm),
  minimum width of the passage (70, 80, 90 cm or 1.2 m, where known) and
  "Avoid cobblestones, gravel and dirt roads", always passed to the
  OpenRouteService wheelchair profile (`profile_params.restrictions`, with
  `avoid_features: steps`). "Obstacles I cannot pass" opens the list of the 14
  obstacle types: only the chosen ones become areas to avoid ("Defaults" brings
  back the 6 that block). The initial values are those of the Route4U "manual
  wheelchair" profile: uphill 7%, downhill 10%, kerbs 3 cm, width 70 cm; those
  who had the old defaults (6%, 6 cm) switch to these, so kerbs become
  stricter. OpenRouteService has a single maximum slope and a single maximum
  kerb, with no direction, and accepts only 3, 6, 10 or 15%: the app sends the
  lowest kerb and the lowest slope rounded down (7% → 6%) and then checks the
  segments in the direction of travel (`steepness` data): a route with a climb
  or a descent above the chosen limit drops in the ranking, is never
  "Recommended" and the warning says "over your limit"; if all of them are, the
  first is called "Over the limits". Valhalla receives the lowest slope as
  `max_grade`, but for pedestrians it does not use it in practice: with
  Valhalla slopes are not checked. If OpenRouteService answers that no route
  respects the limits (404, codes 2009 and 2010) the app shows the best one
  without them (always without stairs) and says so. Kerbs in the direction of
  travel are checked by the app on OpenStreetMap (Overpass, at most 5 seconds,
  the first three routes; by car only after parking), after showing the routes:
  at pedestrian crossings (`footway=crossing`, ends and midpoint within 4 m) the
  kerb at the start is descended and the one at the end is climbed, with the
  height from `kerb:height` or from the type (`kerb=lowered` 3 cm, `flush` 0 cm,
  `raised` "not lowered"); those above the limit become the warning "Kerb to go
  down of 4 cm (your limit is 3 cm)". Routes are not reordered, but one that now
  exceeds the limits loses "Recommended". On foot there is "Avoid stairs"
  (pushchair, walker, cane): `avoid_features: steps` on the `foot-walking`
  profile; if there is no route without stairs, or OSRM is reached, the app says
  so. In the same panel the personal speed (slow, normal, fast) corrects all the
  times. The choices stay on the device (`freeway.route_preferences.v2`, in
  JSON; those from previous versions are converted on first opening; the list of
  obstacles in `freeway.route_preferences.avoid_added` and
  `avoid_removed`, as a difference from the defaults).
- "Step list" in the route card, like "Steps" in Google Maps: all the turns with
  distances before leaving, read one by one by screen readers ("Step 2 of 5:
  …").
- Arrival time and opening hours, like in Google Maps: each route says what time
  you arrive ("Arrival 10:42") and during navigation the panel shows "Arrival
  10:42 · 12 min". The place card says whether it is open ("Open now · closes at
  19:00") reading the OpenStreetMap `opening_hours` tag, and the route card
  warns "It may be closed when you arrive" or "Closes shortly after your
  arrival". Only the most common form of hours is understood (days and time
  ranges, `24/7`, `off`): more complex ones and holidays are not guessed and the
  app says nothing.
- "Your reports" (icon with the cup at the top): your own reports, including
  hidden ones, with the reason (not confirmed for some time, or other people say
  they are gone), the confirmations, the "thanks" and the "can pass?" answers
  received, and the help given to others. One level, like the "Local Guides" of
  Google Maps but without rewards: a report is worth 3 points, a confirmation
  or an answer 1. Tapping a report shows it on the map. Everything is
  calculated from the reports already read: no extra data on Firestore.
- Thanks to contributors, like the Google Maps "Your week in review" email:
  - after a report, a confirmation or a "can pass?" answer the thank-you
    message says the points earned and how many are missing for the next level
    ("+1 point. 6 more points for «Guide»."), or the new level or the new
    badge; "See" opens "Your reports";
  - 6 badges with progress ("Photo reporter": photo in 5 reports, "Verifier": 10
    confirmations or answers, "Heartfelt thanks": 5 thanks received…) and "Your
    next badge is close!";
  - "Help again": an obstacle within 1 km, reported by others, that nobody has
    confirmed for at least 30 days, to verify with one tap;
  - "Your week": once a week, on opening, if you contributed in the previous
    week (Monday to Sunday), the app summarises reports, photos, confirmations,
    answers and "gone", the most recent report, the impact (confirmations and
    thanks received, obstacles still on the map), the level and the next badge.
    Firestore does not know when you confirmed or answered: the time of these
    helps stays on the device, per user, together with the week already shown.
- Compass, like in Google Maps: the position dot has a light-blue cone showing
  where the phone is pointing, and the button with the needle (above the zoom)
  switches from "north up" to "heading up". In navigation the map rotates in the
  direction of the route, more stable than the compass; icons stay upright. In
  the browser the device orientation is used (on iPhone Safari it asks for
  permission on the first tap); the choice stays on the device. The button
  appears when the compass responds, during navigation or with the map rotated;
  with the map turned by hand a tap brings north back up.
- Gestures like on Google Maps: pinch zoom (fingers or PC touchpad), wheel,
  Ctrl + wheel, double tap, double tap held and dragged, two-finger tap to zoom
  out, + and − keys after a click on the map, arrows to move it. The map is
  rotated with two fingers (after 20° of twist, so that a pinch stays a zoom) or
  with Ctrl + drag; a Ctrl + click brings north back up. Turning it by hand
  switches off "heading up", except in navigation.
- "Lift or ramp out of service" among temporary obstacles: it disappears after
  2 days if nobody confirms it is still stopped, and the questions become "Is it
  still out of service?" with "Still stopped" and "Working again". By voice it
  is enough to say "the lift is broken"; "there is no lift" stays "Missing
  ramp/lift". The Firestore rules do not change.
- "Report an obstacle by voice" (microphone button, also during navigation): you
  say the type of obstacle ("step", "car on the pavement", "building site"…) and
  the app recognises it from keywords, in Italian or English, then asks for
  confirmation ("Report «…» here?") before saving it at the position where you
  spoke. If it does not recognise it, it opens the list of types. It uses the
  browser's speech recognition (Chrome, Edge, Safari); where it is not
  available the button does not appear.
- Under the search box, "Paste the copied address" puts the clipboard text in
  the field and searches for it.
- If during navigation someone reports an obstacle on the part still to do (in a
  wheelchair, and by car only if it blocks), the app warns (also by voice),
  looks for a route that avoids it and offers "Use the new route" with the
  extra or saved minutes; if there is none, it says so.
- Accessibility: screen reader support active from the start on the web, labels
  for buttons and map markers, text with contrast of at least 4.5:1 and no
  position animation if the system asks to reduce motion.
- Information cards "About us", "How it works", "Next steps" and "Privacy"
  (data processing notice).
- "Your data" in the information menu: "Copy my data" copies to the clipboard a
  JSON with profile, reports, confirmations, votes and data saved on the
  device; "Delete account and data" deletes your own reports with photos,
  withdraws confirmations, votes, "thanks" and answers given, deletes the
  entrance answers, shared trips, limits, the device data (including maps saved
  offline) and the account.

## Structure

```
lib/
  main.dart                 startup, Firebase, choice between login and map
  firebase_options.dart     Firebase configuration (web)
  theme/app_theme.dart      colours and light/dark theme
  models/                   obstacles, routes, information cards
  services/                 position, routes (OpenRouteService, Valhalla and
                            OSRM), public transport, Photon, Nominatim, Overpass,
                            Firestore, API server, navigation, speech synthesis
  screens/                  login and map
  widgets/                  interface components
web/                        HTML page, manifest and icons of the web app
assets/                     project images
test/                       Flutter tests for services and interface
firestore.rules             Cloud Firestore security rules
firestore_tests/            Firestore rules tests
tool/                       scripts to prepare publication
tools/traffic-worker/       API server (HERE, TomTom) on Oracle VM and Render
tools/agents/               browser tests with Playwright
deploy/, render.yaml        server configuration on Oracle VM and Render
docs/                       Firebase, data and flows, tools for agents
.github/workflows/          checks, website, APK, server, sentinel
android/, ios/              Flutter configuration for mobile devices
linux/, macos/, windows/    Flutter configuration for desktop
```

## Getting started

Flutter 3.47 or later is required (needed by `shared_preferences`, which saves
recent searches; the last check was done with Flutter 3.50).

```bash
flutter pub get
```

```bash
flutter run -d chrome
```

### Wheelchair routes (OpenRouteService)

The OpenRouteService key is **not in the app or the website**: only the API
server (`tools/traffic-worker`, `POST /ors/{profile}`) has it and forwards the
route requests, for signed-in users only, with daily and monthly caps.

1. Create a free account at <https://openrouteservice.org/dev/#/signup> and copy
   the API key.
2. Add it as the secret `ORS_API_KEY` in **Settings → Secrets and variables →
   Actions** of the repository. Only the workflows "Deploy backend" (VM) and
   "Chiavi su Render" use it. The build workflows (site and APK) do not get it
   and check that no OpenRouteService key ended up in the generated files.
3. Locally, point the app to the server and sign in with an account:
   `flutter run -d chrome --dart-define=TRAFFIC_URL=https://your-server`. Without
   an account, or without the server, routes come from Valhalla and OSRM.

The free plan has a hard daily limit; once it is exceeded, the server answers
503 and the app goes back to Valhalla by itself.

### Sharp map (CARTO, optional)

OpenStreetMap tiles are 256-pixel images and look grainy on phones. With a CARTO
key the app uses Voyager in `@2x` version, in both themes (Dark Matter was too
dark and hard to read); beyond zoom 18 it enlarges the level 18 tiles. Without a
CARTO key it shows a watermark, so the app stays on OpenStreetMap tiles.

1. Create an account at <https://carto.com/basemaps/apikey/> and a key for the
   basemaps. According to the CARTO README (github.com/CartoDB/basemap-styles) it
   is free for non-commercial use up to 5 million tiles a month: check the
   current terms at <https://carto.com/legal/basemap-terms/>.
2. Locally: `flutter run -d chrome --dart-define=CARTO_KEY=your-key`.
3. For GitHub Pages, add it as the secret `CARTO_KEY` in **Settings → Secrets
   and variables → Actions**.

The key ends up in the published JavaScript: it is meant for browsers, but use
an account dedicated to the project.

### API server: HERE services and traffic (TomTom)

Keys of paid services cannot be in the app, because they would end up in public
code. They stay in a small Node server (`tools/traffic-worker/`) that answers
only to people signed in with an account (a guest without an account does not
use it), keeps the caps that keep HERE within the free tiers and offers:

- HERE services: an extra walking route, roadworks and closures, accessible
  public transport and search when the free sources find nothing;
- TomTom real-time traffic (only with `TOMTOM_KEY`): walking and wheelchair
  routes warn about busy main roads and, if there is a quieter alternative that
  does not lengthen the trip by more than 15%, propose it first ("Less
  traffic").

The server runs on an Oracle Cloud VM (primary) with a Render service as backup;
the app switches to the backup by itself if the VM does not answer. Deployment
is done by the "Deploy backend" workflow, continuous monitoring by the
"Sentinella API" workflow, and the code is tested by the "Server API" workflow.
The VM address is only in the `VM_HOST` secret; alternatively `TRAFFIC_URL` and
`API_BACKUP_URL` as repository variables. The full guide is in
[tools/traffic-worker/README.md](tools/traffic-worker/README.md). Without a
reachable server the app uses the usual free services.

## Firestore security rules

`firestore.rules` defines who can read and write the reports:

- reports, entrance answers and shared trips can be read without an account
  (also by the guest, who has no Firebase authentication); writing, voting or
  confirming requires an account. Firebase anonymous sign-in is disabled: the
  rules still treat the old anonymous accounts as "guests", but none are created
  any more;
- a report is created only in your own name, with the server time and with only
  the valid fields `lat`, `lng`, `type`, `category` (optional), `timestamp`,
  `userId`, `hasPhoto` (optional), `impact` (optional, `blocca` or `rallenta`,
  not editable) and `remote` (optional, only `true`);
- the photo (`foto/{id}`) is saved only in the same write as your own report
  with `hasPhoto`, is at most 700,000 base64 characters long (about 500 KB), is
  not edited and is deleted only together with the report or by the
  administrator. One photo at a time can be read (nobody can list them); a
  hidden photo (`photoHidden`) is read only by the person who took it and the
  administrator. Photos are kept in Firestore and not in Firebase Storage, which
  now requires the paid Blaze plan;
- a shared trip (`viaggi/{id}`, with a long random id) is read only by knowing
  its id and until it expires, even without an account; nobody can list the
  trips. Only the traveller creates it, in their own name and for at most 4
  hours; only they update it (no more than once every 3 seconds) or delete it,
  and the expiry can only move closer. To delete expired trips automatically, a
  Firestore TTL rule on the `expiresAt` field of the `viaggi` collection can be
  enabled in the console;
- everyone can make at most one report every 30 seconds and one removal every 10
  seconds (the time of the last action is in the document `limiti/{uid}`,
  updated in the same write);
- the "How was the entrance?" answers (`ingressi/{id}`) have only `lat`, `lng`,
  `answer` (`accessibile`, `gradini` or `non_trovato`), `timestamp` and
  `userId`, are created in your own name at most once every 60 seconds
  (`lastEntranceAt` in `limiti/{uid}`), are not edited and are deleted only by
  whoever gave them;
- the only edits allowed are "I confirm, it is still there", the "Gone" vote,
  the "Thanks" and the "Can you get through?" answer: your own uid is added to
  `confirmedBy`, to `notThereBy`, to `thankedBy` (the "thanks", with
  `lastThankAt`) or to only one of `passYesBy`, `passHardBy` and `passNoBy` (with
  `lastPassVoteAt`), once only and not on your own reports; votes from afar go
  into the same lists with `Remote` (with `lastRemoteVoteAt`, without touching
  the times of on-site votes), and an on-site vote after one from afar moves
  your uid in the same write;
- content reports write `moderazione/{reportId}_{uid}` (reason, server time,
  uid, whether it is a guest), your own uid in `photoFlaggedBy` or
  `unreliableBy` and `lastFlagAt` in `limiti/{uid}` (one every 30 seconds), all
  together, only if the moderation document did not exist already and the photo
  is not already hidden; `photoHidden` becomes true only in the foreseen cases.
  Whoever has an account and withdraws from `photoFlaggedBy` resets
  `photoFlagRegistered`. Every edit of a report is checked with a single family
  of rules, chosen from the fields it changes (it stays far from the limit of
  1000 expressions); a write that changes nothing is allowed only to the
  administrator. The rules tests are in `firestore_tests/rules.test.mjs`.
  Moderation documents are read and deleted only by whoever wrote them and by the
  administrator (`amministratori/{uid}`, created by hand from the console), who
  can also make the photo visible again or delete it and remove the report from
  the map;
- to delete your own data ("Delete account and data") you can remove your own
  uid from each of these lists, without changing anything else, list and delete
  your own shared trips and delete `limiti/{uid}` when the minimum times have
  already passed;
- "The obstacle is gone" does not delete the report but marks it as resolved
  (`resolvedAt`, `resolvedBy`, once only): it disappears from the map and from
  routes, but whoever made it keeps the points. On your own you always can, on
  those of others an account is needed and the rate limit applies;
- your own reports can always be deleted, even all together ("Delete the report:
  it was wrong", "Delete account and data"); whoever has an account can also
  delete those of others, with the rate limit;
- the rest of the database is closed.

Before reporting, the app warns if within 25 m there is already a report of the
same type and proposes to confirm it instead of duplicating it.

### Rules tests

`firestore_tests/` tests the rules with the Firestore emulator (Node.js 22 and
Java 21 are needed):

```bash
cd firestore_tests && npm ci && npm test
```

The workflow `.github/workflows/rules-test.yml` runs the same tests on every push
to `main` and in every pull request.

## Publishing

The website is on GitHub Pages (see above) and the Android app is in the "Ultima
build" release (see "Android app"). Firebase is used for login and reports
(Authentication and Firestore); HERE services and traffic go through the API
server on the Oracle VM with Render as backup (see "API server").
[How to create and set up the Firebase project](docs/firebase-setup.md).

Without a Firebase project in `lib/firebase_options.dart` the site stays online
and opens directly on the map: search, routes, navigation and voice work, while
accounts, reports, confirmations, entrances, trip sharing and "Your reports" are
turned off with a notice. There is no longer a maintenance page.

Firestore rules are published by themselves on every push to `main`, after the
emulator tests have passed, if the repository has the secret
`FIREBASE_SERVICE_ACCOUNT` and the variable `FIREBASE_PROJECT_ID`. By hand:

```bash
firebase deploy --only firestore:rules --project YOUR-PROJECT-ID
```

### Data controller and privacy contact

The notice ("Privacy" in the menu) shows the data controller and the contact
written in `lib/models/info_page.dart` (`kPrivacyController` and
`kPrivacyContact`). While they are empty, it indicates the FreeWay team.

### Firebase App Check (optional)

App Check makes Firestore accept only requests that really come from the app,
blocking scripts and bots.

1. In the Firebase console open **App Check**, register the web app with
   **reCAPTCHA Enterprise** and create a site key for the domains
   `lorenzomp7.github.io` and `localhost`.
2. Save the site key as the secret `RECAPTCHA_SITE_KEY` in the repository (locally:
   `--dart-define=RECAPTCHA_SITE_KEY=...`).
3. After publishing, check in **App Check** that requests are verified, then turn
   on **enforcement** for Cloud Firestore.

Without the key the app works as before, without App Check.

## Data, navigation and flows

[The answers to points 21–25](docs/dati-navigazione-flussi.md) (in Italian)
explain where accounts and reports are kept and what is needed for GDPR, which
navigation providers are worth using, how disabled parking works and whether
data exists on moving cars and on flows of people.

## Licence

FreeWay's code is distributed under the [MIT licence](LICENSE): anyone can use,
modify and redistribute it, also in other projects, as long as they keep the
copyright notice and the licence text. Map data remains © OpenStreetMap (ODbL
licence) and public transport times follow the terms of the sources listed by
Transitous; the libraries used each have their own licence.

## Note on the origin of the code

The original source code was not available: this code was reconstructed from the
compiled build of the first online version (without source maps). Logic, texts,
colours, icons and layout were derived from the compiled JavaScript. The result
compiles and the sign-in screen is identical to the published one. Names of
classes, variables and files are instead reconstructed, and some theme details
(for example the styles of buttons and fields not visible in the main screens)
are an approximation.

## Tools for agents and browser tests

Agent-skills, Playwriter, Vibetest Use, Container Use and Gemini CLI are
configured. The command `python3 tool/agent_tools.py setup all` prepares the
local tools; Container Use and the Syncfusion examples have separate setups. The
`agent-qa.yml` workflow checks the app with Flutter and Playwright on desktop and
phone. Browser connections, authentication and AI keys must be completed in the
client that runs the tools.

[Installation, commands and integration status](docs/agent-tools.md) (in
Italian).
