# Satellite basemap

Date: 2026-12-02. Source: audit round 3 (six read-only audits, 2026-11-30) and a probe of the imagery service at 157 points of `locations.json`. Status: approved by the owner 2026-12-02.

## What the owner asked for

The second basemap (the one behind the layers button, not the default) becomes a satellite picture, as sharp as a free source allows.

## Decisions already made by the owner

| Date | Decision |
| --- | --- |
| 2026-11-30 | Use the service's tile map to decide, per view, whether zoom 19 exists. |
| 2026-11-30 | "Nearest" clears the search box first. |
| 2026-12-02 | Imagery comes from Esri World Imagery through its keyless address. A free API key may replace it later. |

## The source

- Address: `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}` (row before column).
- Credit that must be shown: "Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community".
- Measured at 157 points: zoom 19 exists at 91 (58%), zoom 18 is the deepest at 66 (42%). Source resolution 0.31 to 0.5 m. Most pictures were taken in 2023 to 2025.
- Where zoom 19 does not exist the service still answers 200, with a grey "Map data not yet available" picture. The app must never ask for such a tile.
- The tile map answers that question: `.../MapServer/tilemap/19/{top}/{left}/{width}/{height}` returns one 0 or 1 per tile. Checked 2026-12-02 with an 8 by 8 block: all 1 in central Tel Aviv, all 0 in the Negev. It allows requests from any site and may be cached for a day.

### Risk accepted

Esri's terms for keyless use are not clear, and Esri can block or change the address without notice. The app therefore falls back to the default basemap when imagery fails (slice S1). Moving to a key later changes one address and adds one decision about a key in a public file.

## What changes for the user

| Now | After |
| --- | --- |
| Layers button switches בהיר ↔ רחובות | Layers button switches בהיר ↔ לוויין |
| Both basemaps are OpenStreetMap | בהיר stays OpenStreetMap; לוויין is the Esri picture |
| Pins have no shadow (a CSS mistake) | Pins have a white outline and a shadow, on both basemaps |
| "Nearest" ignores the search box, so the nearest point can be hidden by the filter | "Nearest" clears the search, then frames you with the nearest point |

The colour street map (רחובות) is removed. It is the same map as בהיר with colour, and a three-way switch needs a different control.

## How zoom 19 is chosen

1. The satellite layer starts with deepest real zoom 18. At map zoom above 18 Leaflet stretches the zoom 18 tiles.
2. When the map stops moving, the satellite layer is on and the map zoom is above 18, the app works out which zoom 19 tiles cover the view and asks the tile map for that block in one request.
3. Only if every tile in the block is 1 does the layer switch to deepest real zoom 19 and redraw.
4. When the view moves to a block that is not known to be covered, the layer goes back to 18 first, then step 2 runs again. Answers are remembered for the visit.
5. No answer, a failed request, or a block with any 0 means zoom 18.

This is why the grey picture cannot appear: zoom 19 is requested only after the service has said it exists for the whole view.

### Found while building (2026-12-02)

- The tile map answers for one block of 128 by 128 tiles at a time and silently cuts off the part of a request that crosses a block edge (a request for 64 columns came back with 44). The app therefore splits its question at those edges and reads the area each answer says it covers; a tile no answer speaks about counts as missing.
- The question covers the view and half a screen around it, so a short pan needs no new question. If that larger area is not fully covered but the view is, the view alone is confirmed.
- The layer has a second guard: it never builds the address of a zoom 19 tile that is outside a confirmed area (it draws an empty square). A pan out of a confirmed area shows empty squares at the edge until the map stops, never the grey picture.
- Leaflet 1.9.4's `redraw()` keeps the tile numbering of the old zoom after `maxNativeZoom` changes. The layer is taken off the map and put back instead. See `docs/brain/lessons/2026-12-02-issue-0.md`.
- The decision is made by pure functions (`imageryTileRect`, `imageryBlocks`, `imageryCovers`, `rectInside`), tested in `test.html` without a network. They replace the single `nativeZoomFor` this document first named.

## Slices (tickets)

Build in this order, one at a time. `sw.js` `STATIC_CACHE` is bumped in every slice that changes a cached file.

### S0 Tile cache limit works (web-platform-lead) — `sw.js`

Must come first: imagery tiles are about ten times the size of street tiles.

- The limit of 200 tiles is counted from the cache itself, not from a number kept in memory. The service worker is stopped and restarted by the browser, the number starts again from zero, and the audit found 383 tiles in a cache limited to 200.
- Trim on the first new tile after the worker starts and after every 20 new tiles.
- Done when: a test fills the cache past the limit across a worker restart and the count ends at or under 200. `CLAUDE.md` says the same numbers as the code.

### S1 Satellite layer (web-app-lead) — `app.js`, `index.html`, `test.html`, `test-smoke.js`, then `sw.js`

- `baseMaps` is `בהיר` and `לוויין`. The button's title is built from the names, not written twice by hand.
- The satellite layer has no `basemap-light` class (that class greys the picture), sets `crossOrigin`, and shows the Esri credit. The MAI credit stays on both.
- Zoom 19 as described above. The pure functions are added to `app.js` and copied to `test.html`; the test is written first and fails first.
- `index.html`: `connect-src` gains `https://server.arcgisonline.com` so the page may ask the tile map. Load the page and read the console after the change.
- `sw.js`: imagery tiles (`server.arcgisonline.com`, path contains `/tile/`) go through the tile cache. The tile map request is not a tile: it is not cached there and never answered with the blank picture.
- Fallback: if imagery tiles fail to load, the map returns to בהיר and shows one notice in Hebrew.
- `test-smoke.js`: the second basemap must show the Esri credit, load its tiles, and at zoom 19 show no grey placeholder in a covered place and in an uncovered place.
- Done when: gate passes; smoke test passes with network; no console errors; at ישפרו סנטר מודיעין (zoom 18 only) and at דיזנגוף סנטר (zoom 19) the picture is real imagery at maximum zoom.

### S2 Pins readable on imagery (carto-ux-lead) — `style.css`, `app.js` (SVG only)

- Measured: the green pin against grey city roofs is 1.17:1. Colour alone does not separate it.
- A 2 px white outline around the pin and the cluster ring, drawn in the SVG with the existing `pin-casing` class.
- Fix `style.css:393`: `drop-shadow(var(--cw-shadow-1))` is not valid CSS (the token has four lengths, `drop-shadow` takes three), so pins have had no shadow. Use a shadow that `drop-shadow` accepts, built from Cartowolf colour tokens.
- Cartowolf has no tokens for symbols on imagery. A request goes to the factory repo; nothing is added to `cartowolf/tokens.css` here.
- Done when: pin and cluster are told apart from the picture in screenshots at five places (city roofs, sand, fields, sea edge, forest), on both basemaps; colour check prints "No hand-written colours."

### S3 "Nearest" clears the search (web-app-lead) — `app.js`, `test-smoke.js`

- Pressing the locate button, or opening with `?action=nearest`, empties the search box and its filter before looking for the nearest point.
- Done when: with "חיפה" in the box and a mocked position in Tel Aviv, the framed point is on the map and the box is empty.

### S4 Street names over the picture (optional, owner decides) — `app.js`, `sw.js`

- A satellite picture has no street names. Esri's `Reference/World_Transportation` layer draws them in Hebrew on a clear background (checked 2026-12-02 on a Tel Aviv tile).
- Cost: every satellite view loads twice as many tiles, and the same unclear terms apply.
- Done when: names are readable over the picture at zoom 15 to 19 and absent on בהיר.

## What this does not do

- No offline imagery beyond the tiles already seen (the 200-tile cache).
- No memory of the chosen basemap between visits.
- No change to the page theme. The page stays on the light theme; only the map picture is dark.
- No Survey of Israel (GovMap) orthophoto. Its terms need written approval first (read 2026-12-01).

## Honest limit

Pins are accurate to a block, not a building: records of one address sit a median of 78 m apart, and 15% of points are placed at a locality, not a street. On a sharp picture a pin will often sit on the wrong roof. The picture helps a person recognise the area; it does not make the pin more exact.

## S4 as built

Built 2026-12-02 on the orchestrator's recommendation; the owner may drop it. The names are not Hebrew only: Esri's tiles show Latin spellings beside the Hebrew ("Ben Ezra", "Arlosoroff"). That is the content of the tiles and cannot be changed from here.

## Review (2026-12-02)

A fresh reviewer found no P1. Fixed after it: the layer now goes back to zoom 18 before it asks the tile map, with a 5 second limit on the question (a lost answer left empty squares); the fallback to the light map counts per view, not once per switch; a "no" from the tile map is remembered; the wider outline no longer thins the user-location ring.
