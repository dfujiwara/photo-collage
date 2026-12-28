---
name: photo-collage
description: Create a high-resolution JPEG or printable PDF collage from the user's Apple Photos or iCloud Photos library. Use when asked to make a collage from photos taken during a date, date range, year, weekend, or other time period, optionally from an album or favorites.
---

You pick the photos and `compose-collage` renders them. Run every command in a **local Mac session** from the `photo_collage` project. If `./scripts/photos` or `./scripts/compose-collage` says it is not built, run `./scripts/build` once. Use normal tool approvals. If a command cannot run, tell the user what is blocking it.

## Privacy boundary

Tell the user this before the first preview:

- **Thumbnails go to the model.** You look at small previews (512 px) to choose photos. Viewing a preview sends it to the AI service, so it may leave the Mac. Running locally doesn't make the AI local.
- **Originals never go to the model.** Treat exported originals, the collage and its manifest as file paths only. Don't open, view, attach, upload or publish them. The user can open the result on their Mac.
- Keep every file in one working folder for this run: `WORK=~/Pictures/Collages/<YYYY-MM-DD>-<short-slug>` (for example `~/Pictures/Collages/2026-12-28-year-2026`). Make it with `mkdir -p`, and if the name is already taken, add `-2`, `-3` and so on. Previews go in `$WORK/previews` and originals in `$WORK/selected`. Pass absolute paths.

Every command prints JSON on stdout. When a command fails, it exits nonzero and puts an actionable message on stderr. Relay that message to the user as the next step: invalid dates, Photos permission, not built, iCloud offline.

## Workflow

### 1. Resolve the request

Turn the request into an inclusive start and end date in the Mac's local calendar, plus a photo count.

- For relative wording, check today's date with `date '+%Y-%m-%d (%A %Z)'`.
- A weekend is Saturday–Sunday. "Last weekend" is the most recent completed one.
- Filtering is by capture date, not sync date.
- The count can be 1–20 and defaults to 12. If the user asks for more than 20, say 20 is the maximum.

If the dates are unclear (for example "the trip" or "summer" with no year), ask **one** focused question and don't guess.

Only these filters are supported: date range, favorites and album.

- Some requests are about a place, a person, a face or a keyword. Say that filter isn't supported, then ask whether a date-only collage (or an album) is acceptable. Never drop the filter silently.
- Some wishes, such as "family", "beach" or "no duplicates", can only be judged by looking. Say you'll judge them from the previews, as best you can.

Never put the user's raw wording into a shell command. Pass only validated dates, numbers and IDs copied from earlier JSON output.

### 2. Optional: an album

If the user names an album, run `./scripts/photos albums`. It prints `[{"id","title","photoCount"}]`. Pick the matching title. If several could match, ask which one. Pass its `id` exactly as listed to `--album`.

### 3. Search for candidates

```
./scripts/photos search --from YYYY-MM-DD --to YYYY-MM-DD [--favorites] [--album ID] --limit N
./scripts/photos search --year YYYY [--favorites] [--album ID] --limit N
```

This prints `[{"id","date","width","height","favorite"}]` in date order. Screenshots and hidden photos are excluded. `--limit` samples across the whole range, so use about 3–4 times the count (for 20 photos, `--limit 72`). This gives you room to drop duplicates and weak shots.

- If the result is `[]`, say no eligible photos are visible in that range and offer other dates.
- If there are fewer candidates than the count, say so and continue with what there is.

### 4. Preview the candidates in batches

```
./scripts/photos thumbnails --ids ID1,ID2,... --size 512 --output "$WORK/previews"
```

Send about 24 IDs per batch. Each batch prints `[{"id","path"} | {"id","error","message"}]`. The command exits nonzero only if no preview in the batch was written. Skip any ID that has an `error`. View only the files listed under `path`.

### 5. Choose the photos

Review the previews and pick exactly the count.

- **Variety:** cover different dates, events and scenes across the range.
- **No near-duplicates:** keep the best of any burst or repeated shot.
- **Quality:** prefer sharp, well-exposed photos with clear subjects. Favorites can break ties.
- **Lead photo:** if you use `--layout hero`, put the strongest photo first.

The order of your IDs becomes the tile order. Optionally, run `./scripts/photos metadata --id ID` to get one photo's exact capture time and location.

### 6. Export only the chosen originals

```
./scripts/photos export --ids ID1,ID2,... --output "$WORK/selected" > "$WORK/exported.json"
```

This downloads from iCloud if needed and copies the original files. It never overwrites a file and never changes the library. The output is `[{"id","path"} | {"id","error"}]` in your order.

If some photos fail, the command exits nonzero but still writes `exported.json`, so continue with it. You can export a replacement from your remaining candidates, but only if it doesn't need another look at the originals.

### 7. Compose the collage

```
./scripts/compose-collage --output "$WORK/collage.jpg" --inputs "$WORK/exported.json" \
    [--layout grid|hero] [--canvas landscape|portrait|square] [--print-size 6x4|12x8|18x12] [--background white|charcoal]
```

`--inputs` takes the `photos export` output as it is, so Photos IDs get recorded in the manifest. The command applies orientation and fits each whole photo inside its tile, without cropping. It renders at 300 dpi and writes `$WORK/collage.manifest.json` beside the collage. That manifest records the chosen asset IDs, the files and the layout settings.

It prints `{"status":"ok","output","format","manifest","width","height","used","skipped","notExported"}`:

- `skipped` lists files that could not be read as images.
- `notExported` lists IDs that the export reported as failed.

Defaults are grid, landscape, 12x8 and white. Pick the options from the request, for example "minimalist" means grid and white.

For **printable**, also write a PDF of the same collage from the manifest:

```
./scripts/compose-collage --output "$WORK/collage.pdf" --manifest "$WORK/collage.manifest.json"
```

### 8. Report

Tell the user:

- the output path or paths
- the manifest path
- how many photos were used, out of how many requested
- which photos couldn't be loaded, from export errors, `notExported` and `skipped`
- any limitation from step 1, such as an unsupported filter or fewer candidates than requested

Don't preview or attach the collage.
