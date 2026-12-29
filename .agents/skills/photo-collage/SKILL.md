---
name: photo-collage
description: Create a high-resolution JPEG or printable PDF collage from the user's Apple Photos or iCloud Photos library. Use when asked to make a collage from photos taken during a date, date range, year, weekend, or other time period, optionally from an album or favorites.
---

You pick the photos and `compose-collage` renders them. Run every command in a **local Mac session** from the `photo_collage` project. If `./scripts/photos` or `./scripts/compose-collage` says it is not built, run `./scripts/build` once. Use normal tool approvals. If a command cannot run, tell the user what is blocking it.

## Privacy boundary

Tell the user this before the first preview:

- **Thumbnails go to the model.** You look at small previews (512 px) to choose photos. Viewing a preview sends it to the AI service, so it may leave the Mac. Running locally doesn't make the AI local.
- **Originals never go to the model.** Treat exported originals, the collage and its manifest as file paths only. Don't open, view, attach, upload or publish them. The user can open the result on their Mac.
- Keep every file in one working folder for this run: `WORK=~/Pictures/Collages/<YYYY-MM-DD>-<short-slug>` (for example `~/Pictures/Collages/2026-12-28-year-2026`). Make it with `mkdir -p`, and if the name is already taken, add `-2`, `-3` and so on. Previews go in `$WORK/previews` and originals in `$WORK/selected`. Read the `albums`, `search`, `thumbnails` and `metadata` output directly instead of saving it to files; only the export lists in step 6 are written to `$WORK`. Step 8 deletes everything except the collage and its manifests once the collage is written. Pass absolute paths.

Every command prints JSON on stdout. When a command fails, it exits nonzero and puts an actionable message on stderr. The exit status tells you what to do:

| Status | Meaning | What to do |
|---|---|---|
| 1 | The command failed (not built, folder not writable, app stopped) | Relay the message; retry once only if it says to try again. |
| 2 | Invalid command line | Fix your arguments; don't ask the user. |
| 3 | Photos access is not allowed | Stop and relay the message: only the user can grant access. |
| 4 | Some photos failed, but the command finished | The JSON is still complete; read each `error` and carry on (steps 4 and 6). From `compose-collage`, the collage was written without some photos: report them (step 9). |

iCloud downloads stop on their own after a period with no progress, so a command never hangs on an offline photo; that photo gets an error saying the download stalled. If most photos in a batch fail that way, iCloud or the network is down: tell the user instead of retrying.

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

Send about 24 IDs per batch. Each batch prints `[{"id","path"} | {"id","error","message"}]`. The command exits 4 only if no preview in the batch was written. Skip any ID that has an `error` (`not_found`, `not_a_photo`, `unavailable`, `timed_out` or `output_failed`); `message` says why. View only the files listed under `path`.

Previews show each photo's original, as `photos export` copies it. Edits made in Photos, such as crops, rotations and filters, are not applied to the previews or to the collage. If the user mentions an edited version, tell them the collage uses the unedited original.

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
cp "$WORK/exported.json" "$WORK/inputs.json"
```

This downloads from iCloud if needed and copies the original files. It never overwrites a file and never changes the library. The output is `[{"id","path"} | {"id","error","message"}]` in your order, with the same `error` codes as step 4 plus `no_original`.

`$WORK/inputs.json` is what step 7 composes from. If some photos fail, the command exits 4 but still writes the full `exported.json`. Make up the shortfall once:

1. For each failed ID, pick a replacement from the candidates whose previews you already reviewed, using the same rules as step 5. Don't look at the originals.
2. Export only the replacements, then combine the two lists in tile order, failures included (they are recorded as `notExported`):

   ```
   ./scripts/photos export --ids R1,R2 --output "$WORK/selected" > "$WORK/replacements.json"
   jq -s add "$WORK/exported.json" "$WORK/replacements.json" > "$WORK/inputs.json"
   ```

   This replaces `$WORK/inputs.json`, so step 7 includes the replacements.

If there are no suitable candidates left, or replacements fail too, don't retry again: compose with the photos that did export and report the shortfall in step 9. Duplicate file names are handled for you: a second `IMG_0001.HEIC` is saved as `IMG_0001-2.HEIC`.

### 7. Compose the collage

```
./scripts/compose-collage --output "$WORK/collage.jpg" --inputs "$WORK/inputs.json" \
    [--layout grid|hero] [--canvas landscape|portrait|square] [--print-size 6x4|12x8|18x12] [--background white|charcoal]
```

`--inputs` takes the `photos export` output as it is, so Photos IDs get recorded in the manifest. The command applies orientation and fits each whole photo inside its tile, without cropping. It renders at 300 dpi and writes `$WORK/collage.jpg.manifest.json` beside the collage. That manifest records the chosen asset IDs, the files and the layout settings.

It prints `{"status":"ok","output","format","manifest","width","height","used","skipped","notExported"}`:

- `skipped` lists files that could not be read as images.
- `notExported` lists IDs that the export reported as failed.

If either list is not empty, the command exits 4 after writing the collage. That is not a failure to retry: report the missing photos in step 9, saying which ones you already replaced in step 6.

Defaults are grid, landscape, 12x8 and white. Pick the options from the request, for example "minimalist" means grid and white.

For **printable**, also write a PDF of the same collage from the manifest:

```
./scripts/compose-collage --output "$WORK/collage.pdf" --manifest "$WORK/collage.jpg.manifest.json"
```

This writes its own manifest, `$WORK/collage.pdf.manifest.json`, and leaves the JPEG's in place.

### 8. Clean up

Once every requested output is written (status 0 or 4 from `compose-collage`, including the PDF if you made one), delete the previews, the exported originals and the export lists:

```
rm -rf -- "${WORK:?}/previews" "${WORK:?}/selected"
rm -f -- "${WORK:?}/exported.json" "${WORK:?}/replacements.json" "${WORK:?}/inputs.json"
```

The originals stay in the Photos library. If `compose-collage` exited 1, don't clean up yet: fix the problem and compose again from the same files. Keep only the collage and its manifests (`collage.jpg.manifest.json`, and `collage.pdf.manifest.json` if you made a PDF). The manifests still record the Photos IDs, but they can't re-render the collage, because their files are gone.

### 9. Report

Tell the user:

- the output path or paths
- the manifest path or paths
- that the previews, exported copies and working lists were deleted, while the originals stay in Photos
- how many photos were used, out of how many requested
- which photos couldn't be loaded, from export errors, `notExported` and `skipped`, and which you replaced
- any limitation from step 1, such as an unsupported filter or fewer candidates than requested

Don't preview or attach the collage.
