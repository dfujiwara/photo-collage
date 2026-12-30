---
name: photo-collage
description: Create a high-resolution JPEG or printable PDF collage from the user's Apple Photos or iCloud Photos library. Use when asked to make a collage from photos taken during a date, date range, year, weekend, or other time period, optionally from an album or favorites.
---

You pick the photos and arrange the story; `compose-collage` decides the geometry and renders them. Run every command in a **local Mac session** from the `photo_collage` project. If `./scripts/photos` or `./scripts/compose-collage` says it is not built, run `./scripts/build` once. Use normal tool approvals. If a command cannot run, tell the user what is blocking it.

## Privacy boundary

Tell the user this before the first preview:

- **Previews and drafts go to the model.** You look at small previews (512 px) to choose photos, and at low-resolution drafts made only from those previews to pick an arrangement. Viewing them sends them to the AI service, so they may leave the Mac. Running locally doesn't make the AI local.
- **Originals and the full-resolution collage never go to the model.** Treat exported originals, the final collage (JPEG and PDF) and its manifests as file paths only. Don't open, view, attach, upload or publish them. The user can open the result on their Mac.
- **The title carries no private details.** It is written from the dates and general themes only (step 6).
- Keep every file in one working folder for this run: `WORK=~/Pictures/Collages/<YYYY-MM-DD>-<short-slug>` (for example `~/Pictures/Collages/2026-12-28-year-2026`). Make it with `mkdir -p`, and if the name is already taken, add `-2`, `-3` and so on. Previews go in `$WORK/previews` and originals in `$WORK/selected`. Read the `albums`, `search` and `metadata` output directly instead of saving it to files. Only these working files are written to `$WORK`: the preview lists (step 4), the layout plan, drafts and their layout files (steps 6–7) and the export lists (step 8). Step 10 deletes everything except the collage and its manifests once the collage is written. Pass absolute paths.

Every command prints JSON on stdout. When a command fails, it exits nonzero and puts an actionable message on stderr. The exit status tells you what to do:

| Status | Meaning | What to do |
|---|---|---|
| 1 | The command failed (not built, folder not writable, app stopped) | Relay the message; retry once only if it says to try again. |
| 2 | Invalid command line or layout plan | Fix your arguments or `plan.json`; don't ask the user. |
| 3 | Photos access is not allowed | Stop and relay the message: only the user can grant access. |
| 4 | Some photos failed, but the command finished | The JSON is still complete; read each `error` and carry on (steps 4 and 8). From a `compose-collage --draft`, a preview is missing: fix the plan and draft again (step 7). From the final `compose-collage`, the collage was written without some photos: report them (step 11). |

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

Number the batches 1, 2, 3 and so on, and save each batch's output:

```
./scripts/photos thumbnails --ids ID1,ID2,... --size 512 --output "$WORK/previews" > "$WORK/previews-1.json"
```

Send about 24 IDs per batch. Each batch prints `[{"id","path"} | {"id","error","message"}]`. The command exits 4 only if no preview in the batch was written. Skip any ID that has an `error` (`not_found`, `not_a_photo`, `unavailable`, `timed_out` or `output_failed`); `message` says why. View only the files listed under `path`.

After the last batch, combine the lists for the drafts in step 7:

```
jq -s add "$WORK"/previews-*.json > "$WORK/previews.json"
```

Previews show each photo's original, as `photos export` copies it. Edits made in Photos, such as crops, rotations and filters, are not applied to the previews or to the collage. If the user mentions an edited version, tell them the collage uses the unedited original.

### 5. Choose the photos

Review the previews and pick exactly the count, from IDs that have a preview.

- **Variety:** cover different dates, events and scenes across the range.
- **No near-duplicates:** keep the best of any burst or repeated shot.
- **Quality:** prefer sharp, well-exposed photos with clear subjects. Favorites can break ties.

Optionally, run `./scripts/photos metadata --id ID` to get one photo's exact capture time.

### 6. Write the layout plan

Write `$WORK/plan.json` with your file tool (not a shell command, since it holds text you wrote):

```json
{"title": "Paint, Pumpkins & Christmas", "subtitle": "January – December 2026",
 "canvas": "landscape", "printSize": "12x8",
 "order": ["ID1", "ID2", "..."], "featured": ["ID1"], "titleCorner": "top-left"}
```

- **order:** every chosen ID, in reading order. For a year, a season or any span of weeks, go chronological by the `date` from step 3. For a single event, such as a party, a trip day or a weekend, put the best photo first.
- **featured:** the 1–3 strongest photos, drawn large; each must also be in `order`. With 1–3 photos in `order`, the renderer draws every photo large whatever `featured` says, but `featured` still needs 1–3 IDs: list the strongest first.
- **title:** a short title from the dates plus themes you saw in the previews, for example "Paint, Pumpkins & Christmas" or "A Summer of Lakes". Keep it to about 5 words or 35 characters; a longer title breaks onto more lines and is set smaller. Use only dates and general themes. Never use names, places, schools, teams or any text read from the photos (signs, shirts, cakes, documents).
- **subtitle:** the date range, for example "January – December 2026" or "October 10–11, 2026".
- **canvas:** the shape the user named, if any. Otherwise choose it from the chosen photos' `width` and `height`: `portrait` when most are taller than wide, `landscape` when most are wider than tall, `square` for an even mix.
- **printSize:** `6x4`, `12x8` or `18x12`, from the request; default `12x8`.
- **titleCorner:** `top-left`, `top-right`, `bottom-left` or `bottom-right`. Start with `top-left`; the renderer keeps the card off faces.

If `compose-collage` exits 2 in the next step, its message names the plan error: fix `plan.json` and run it again.

### 7. Render three drafts and pick one

```
./scripts/compose-collage --output "$WORK/draft1.jpg" --plan "$WORK/plan.json" --inputs "$WORK/previews.json" --draft --seed 1
./scripts/compose-collage --output "$WORK/draft2.jpg" --plan "$WORK/plan.json" --inputs "$WORK/previews.json" --draft --seed 2
./scripts/compose-collage --output "$WORK/draft3.jpg" --plan "$WORK/plan.json" --inputs "$WORK/previews.json" --draft --seed 3
```

Each draft is a JPEG about 1024 px on the long edge, made only from the previews. It writes no manifest (`"manifest": null`), but it writes a layout file beside it, `$WORK/draftN.jpg.layout.json` (the `layout` path in its JSON), which records exactly where every photo went. Every draft is a **wrap**: the featured photos form a cluster, tucked slightly over each other's corners, and the smaller prints form a ring around two adjacent or three of its sides (three from six prints), tucked over its edges at alternating depths, with the title card as the ring's piece in `titleCorner`. Every frame keeps close to its photo's shape, and every crop keeps the faces and any cat or dog whole. No photo is buried: whatever lies above it, at least 60% of every print and featured photo shows. The seed picks which sides the ring wraps, where the cluster sits and how the ring is spaced, so the three drafts are real alternatives; seed 1 has the wrap that fits the featured photos best, and seed 3 may leave more empty paper. Each draft is already the best of several tries with its seed's structure (less empty paper, a better balanced page, more of its most hidden photo showing), so expect three usable drafts and pick on the photos' content.

If a draft exits 4, a photo in the plan has no readable preview: its ID is in `notExported` (not in `previews.json`) or its preview is in `skipped`, and the draft was drawn without it. `featuredMissing` lists any featured photo among them. Don't pick that draft. Replace the ID in `plan.json` with another photo whose preview you reviewed, or drop it from `order` and `featured` (keep 1–3 featured IDs), then render the three drafts again.

View the three drafts and pick the one that best meets all four:

- **Cluster reads clearly:** the featured photos are the largest and stand out as the focus, each shown close to its own shape.
- **Ring is balanced:** the prints wrap the cluster evenly, with no side crowded while another sits empty, no row of prints lined up like a strip, no large empty stretch of paper, and the page doesn't lean one way. Each draft avoids a print sitting alone, overlapping nothing, wherever one of its tries can; when the featured photos are mostly faces or pets, one print may still sit alone in its corner of the ring, because every spot over its neighbours would cover a face or bury a photo. Prefer a draft without one if the drafts are otherwise equal.
- **No photo buried, no subject hidden:** every photo shows at least 60% of itself, and every face, pet (cat or dog) and main subject shows, on the featured photos and the prints alike. The 60% is guaranteed, but which part is covered isn't: prefer a draft where a print's covered part holds nothing that matters. The layout protects a cat or dog exactly as a face, but detection can miss one (a pet half in shadow, or another animal): skip a draft that covers or crops off a pet the photo is about.
- **Title card sits well:** it reads as part of the ring in its corner, clear of the photos' subjects. If all three look poor because of the plan (a weak featured photo, the title card in an awkward corner), change `plan.json` once and render the three drafts again. Remember the number `N` of the draft you picked.

### 8. Export only the chosen originals

```
./scripts/photos export --ids ID1,ID2,... --output "$WORK/selected" > "$WORK/exported.json"
cp "$WORK/exported.json" "$WORK/inputs.json"
```

Pass the IDs in `order`. This downloads from iCloud if needed and copies the original files. It never overwrites a file and never changes the library. The output is `[{"id","path"} | {"id","error","message"}]` in your order, with the same `error` codes as step 4 plus `no_original`.

`$WORK/inputs.json` is what step 9 composes from, and its photos must be exactly the chosen draft's. If some photos fail, the command exits 4 but still writes the full `exported.json`. Make up the shortfall once:

1. For each failed ID, pick a replacement from the candidates whose previews you already reviewed, using the same rules as step 5. Don't look at the originals.
2. In `plan.json`, put each replacement in place of its failed ID in `order`. If a failed photo was featured, choose a new featured photo (the replacement or another chosen photo) and update `featured`.
3. Render the three drafts again as in step 7, from the same `previews.json` (it already holds the replacements' previews), view them and pick again. The final always comes from a draft of exactly the photos it holds.
4. Export only the replacements, then combine the two lists, failures included:

   ```
   ./scripts/photos export --ids R1,R2 --output "$WORK/selected" > "$WORK/replacements.json"
   jq -s add "$WORK/exported.json" "$WORK/replacements.json" > "$WORK/inputs.json"
   ```

   This replaces `$WORK/inputs.json`. Entries with an `error` have no file and are ignored.

If there are no suitable candidates left, or replacements fail too, don't retry again: drop the failed IDs from `order` and `featured` in `plan.json` (keeping 1–3 featured IDs, choosing a new one if needed), render the three drafts again, pick one, and compose with the photos that did export. Report the shortfall in step 11. Duplicate file names are handled for you: a second `IMG_0001.HEIC` is saved as `IMG_0001-2.HEIC`.

### 9. Compose the collage

Use the layout file of the draft you picked in step 7 (or in step 8, if you drafted again):

```
./scripts/compose-collage --output "$WORK/collage.jpg" --layout-from "$WORK/draftN.jpg.layout.json" --inputs "$WORK/inputs.json"
```

This draws the originals at exactly the chosen draft's placements, with its plan and seed, at 300 dpi; nothing is arranged again. Every photo is cropped to fill its frame, aimed at faces and the main subject. It writes `$WORK/collage.jpg.manifest.json` beside the collage, recording the Photos IDs, the files, the plan, the seed and the placements.

If it exits 2 saying the `--inputs` photos do not match the layout file, the exported photos differ from the draft's: go back to step 8 and draft again from the photos you have. Don't compose with `--plan` instead.

It prints `{"status":"ok","output","format","manifest","layout","width","height","used","skipped","notExported","featuredMissing"}`:

- `skipped` lists files that could not be read as images; their places on the collage stay empty.
- `notExported` and `featuredMissing` are empty here, since the inputs match the layout.

If `skipped` is not empty, the command exits 4 after writing the collage. That is not a failure to retry: report the missing photos in step 11, saying which ones you already replaced in step 8.

For **printable**, also write a PDF of the same collage from the manifest, which reuses the recorded placements:

```
./scripts/compose-collage --output "$WORK/collage.pdf" --manifest "$WORK/collage.jpg.manifest.json"
```

This writes its own manifest, `$WORK/collage.pdf.manifest.json`, and leaves the JPEG's in place.

### 10. Clean up

Once every requested output is written (status 0 or 4 from `compose-collage`, including the PDF if you made one), delete the previews, the exported originals, the plan, the drafts, their layout files and the working lists:

```
rm -rf -- "${WORK:?}/previews" "${WORK:?}/selected"
rm -f -- "${WORK:?}"/previews*.json "${WORK:?}"/draft*.jpg "${WORK:?}"/draft*.jpg.layout.json "${WORK:?}/plan.json" \
    "${WORK:?}/exported.json" "${WORK:?}/replacements.json" "${WORK:?}/inputs.json"
```

The originals stay in the Photos library. If `compose-collage` exited 1, don't clean up yet: fix the problem and compose again from the same files. Keep only the collage and its manifests (`collage.jpg.manifest.json`, and `collage.pdf.manifest.json` if you made a PDF). The manifests still record the Photos IDs, plan, seed and placements, but they can't re-render the collage, because their files are gone.

### 11. Report

Tell the user:

- the output path or paths
- the manifest path or paths
- the title and subtitle on the collage
- that the previews, drafts, exported copies and working files were deleted, while the originals stay in Photos
- how many photos were used, out of how many requested
- which photos couldn't be loaded, from export errors, `notExported` and `skipped`, and which you replaced
- any limitation from step 1, such as an unsupported filter or fewer candidates than requested

Don't preview or attach the collage.
