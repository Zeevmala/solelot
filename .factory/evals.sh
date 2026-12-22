#!/usr/bin/env bash
# shellcheck disable=SC2016 # the $ in single-quoted node -e scripts belong to JavaScript
# Evals: what "works" means for this project, measured, so the project manager can gate a release
# on numbers instead of impressions. The factory runs the default branch's copy of this file daily
# (pm.yml) on a read-only runner; unattended build runs cannot edit it, so the loop never grades
# itself. Every line records one check into $EVALS_OUT; see the factory's evals/README.md.
#
# Run it yourself:  FACTORY_EVALS=../factory/evals bash .factory/evals.sh && node ../factory/evals/bin/evals-report.mjs
#
# Check ids start with a department: dev, qa, data, geo, design, site, pm.
# --kind regression (default) must keep passing; --kind capability is a target you are climbing.
#
# Static site, no package.json and no build step: the site is the repository root. No check here
# uses the network. Never run scraper.js here (it calls the MAI API and rewrites locations.json).
set -uo pipefail
E="${FACTORY_EVALS:-../factory/evals}/bin"
EVALS_OUT="$(realpath -m "${EVALS_OUT:-.factory-run/evals.json}")"
export EVALS_OUT
APP_DIR=.   # monorepo: the folder that holds package.json, e.g. apps/web
rm -f "$EVALS_OUT"
cd "$APP_DIR" || { echo "evals: no folder $APP_DIR" >&2; exit 0; }
work=.factory-run/evals
mkdir -p "$work"

# check <id> <threshold> <command...>: pass when the command exits 0; the evidence is its last line of output.
# Used for the inline scripts below, so the evidence is what they found rather than their source text.
check() {
  local id=$1 threshold=$2 out status
  shift 2
  if out=$("$@" 2>&1); then status=pass; else status=fail; fi
  node "$E/record.mjs" --id "$id" --status "$status" --threshold "$threshold" --evidence "$(printf '%s\n' "$out" | tail -n 1)"
}

# Nothing to build: "build" means every script and every JSON file the site or the scraper reads parses.
check dev.build "every script and JSON file parses" bash -c '
  for f in *.js cartowolf/*.mjs; do node --check "$f" || { echo "does not parse: $f"; exit 1; }; done
  for f in locations.json facilities.json data_overrides.json data_meta.json manifest.json; do
    node -e "JSON.parse(require(\"fs\").readFileSync(process.argv[1], \"utf8\"))" "$f" || { echo "not JSON: $f"; exit 1; }
  done
  echo "$(ls ./*.js cartowolf/*.mjs | wc -l) scripts and 5 JSON files parse"'

# The project's own offline tests (the browser pages and test-smoke.js need Chrome or the network; the gate runs the pages).
node "$E/run-check.mjs" --id qa.scraper-tests -- node --test test-scraper.js
node "$E/run-check.mjs" --id qa.validator-tests -- node --test test-validate.js

# Data quality on the shipped points: validate_data.js must end with ALL CHECKS PASSED.
node "$E/run-check.mjs" --id data.validate -- node validate_data.js

# Provenance: data_meta.json names the MAI source and a fetch time, and the README credits the source,
# says the data is not under the code licence, and gives the rebuild command.
check data.provenance "source, fetch date, credits, licence statement, rebuild command" node -e '
  const fs = require("fs");
  const meta = JSON.parse(fs.readFileSync("data_meta.json", "utf8"));
  const readme = fs.readFileSync("README.md", "utf8");
  const miss = [];
  if (!/^https:\/\/(www\.)?mai\.org\.il\//.test(meta.source || "")) miss.push("data_meta.json source is not an https mai.org.il address");
  if (Number.isNaN(Date.parse(meta.fetched_at))) miss.push("data_meta.json fetched_at is not a date");
  for (const [what, re] of [["MAI credit", /mai\.org\.il/], ["OpenStreetMap credit", /OpenStreetMap/],
      ["data licence statement", /not covered by this repository/], ["rebuild command", /node scraper\.js/]])
    if (!re.test(readme)) miss.push(`README has no ${what}`);
  if (miss.length) { console.log(miss.join("; ")); process.exit(1); }
  console.log(`source ${meta.source}, fetched ${meta.fetched_at}; README credits MAI and OpenStreetMap and gives node scraper.js`);'

# Freshness: days since the last refresh (data_meta.json fetched_at). Refreshes are manual; 60 days is the line.
max_age_days=60
age_days=$(node -p 'Math.floor((Date.now() - Date.parse(require("./data_meta.json").fetched_at)) / 864e5)' 2>/dev/null || echo "")
fetched=$(node -p 'require("./data_meta.json").fetched_at' 2>/dev/null || echo "unknown")
if [[ "$age_days" =~ ^[0-9]+$ ]] && [ "$age_days" -le "$max_age_days" ]; then status=pass; else status=fail; fi
node "$E/record.mjs" --id data.freshness --status "$status" --value "${age_days:-unknown}" --threshold "<= $max_age_days days" \
  --evidence "data_meta.json fetched_at $fetched, ${age_days:-?} days ago"

# The metadata describes the file that ships: data_meta.json "kept" equals the collection points in locations.json.
kept=$(node -p 'require("./data_meta.json").kept' 2>/dev/null || echo "")
stores=$(node -p 'require("./locations.json").locations.filter(l => l.type === "store").length' 2>/dev/null || echo "")
if [ -n "$kept" ] && [ "$kept" = "$stores" ]; then status=pass; else status=fail; fi
node "$E/record.mjs" --id data.meta-matches --status "$status" --value "${stores:-unknown}" --threshold "= data_meta.json kept (${kept:-?})" \
  --evidence "locations.json has ${stores:-?} collection points, data_meta.json says ${kept:-?} kept"

# Geometry and coordinates of each dataset the app ships. Both files wrap their records in { "locations": [...] },
# so the array is written out first. lat/lng are WGS84 degrees; the box is Israel (the data spans 34.28-35.84 E, 29.51-33.26 N).
israel=34.2,29.4,35.95,33.4
for f in locations facilities; do
  node -e 'const fs = require("fs"); fs.writeFileSync(process.argv[2], JSON.stringify(JSON.parse(fs.readFileSync(process.argv[1], "utf8")).locations))' \
    "$f.json" "$work/$f.records.json"
done
node "$E/geo-check.mjs" --id geo.locations --file "$work/locations.records.json" --lat-field lat --lon-field lng --bbox "$israel" --min-features 3000
# facilities.json is empty on purpose (recycling plants are not drop-off points); any entry added must still sit in Israel.
node "$E/geo-check.mjs" --id geo.facilities --file "$work/facilities.records.json" --lat-field lat --lon-field lng --bbox "$israel" --min-features 0

# The colours come from the Cartowolf design system, no hand-written colours.
node "$E/run-check.mjs" --id design.colors -- node cartowolf/check-colors.mjs style.css app.js index.html

# The deploy config sends the security headers the release gate asks for (the live check reads the real response).
check site.headers-config "CSP and X-Content-Type-Options on /(.*)" node -e '
  const v = JSON.parse(require("fs").readFileSync("vercel.json", "utf8"));
  const all = (v.headers || []).find(h => h.source === "/(.*)");
  const keys = new Set((all ? all.headers : []).map(h => h.key.toLowerCase()));
  const miss = ["content-security-policy", "x-content-type-options"].filter(k => !keys.has(k));
  if (miss.length) { console.log("vercel.json /(.*) lacks " + miss.join(", ")); process.exit(1); }
  console.log("vercel.json sends Content-Security-Policy and X-Content-Type-Options on every path");'

# What a visitor downloads, gzip. budget-check cannot leave folders or files out, so this measures every .js and .css
# in the repository: vendor/ (Leaflet, markercluster) and also scraper.js, validate_data.js and the test-*.js files,
# which a visitor never loads. 170.6 kB on 2026-12-13 (the visitor's share is about 90 kB); budget = that plus 20 %.
node "$E/budget-check.mjs" --id site.bundle-budget --dir . --ext .js,.css --max-kb 205

# The page draws at phone and desktop size, with no console errors and no serious accessibility violation.
# Every path in the site is relative, so it is served from the root here.
node "$E/page-check.mjs" --dir . --base / --prefix design.home --wait-for '#map'

# The owner's scenarios: the app driven with a fixed seed, clock and position (factory evals/DRIVE.md).
# The site is the repository root; OpenStreetMap tiles come from a fixture in .factory/scenarios, so no network.
[ -d .factory/scenarios ] && node "$E/drive.mjs" --dir . --base / --scenarios .factory/scenarios --repeat 2

exit 0
