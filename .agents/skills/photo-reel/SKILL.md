---
name: photo-reel
description: Create a short highlight video (a reel) from the videos and Live Photos in the user's Apple Photos or iCloud Photos library. Use when asked for a reel, highlight video or short video of a date, date range, year, weekend, or other time period, optionally from an album or favorites.
---

You pick the clips and their order; `compose-reel` picks the seconds of each, fits them to the canvas and renders the reel. Run every command in a **local Mac session** from the `photo_collage` project. If `./scripts/photos` or `./scripts/compose-reel` says it is not built, run `./scripts/build` once. Use normal tool approvals. If a command cannot run, tell the user what is blocking it.

A **clip** is a video or the motion part of a Live Photo. A clip's **segment** is the stretch of it, from `start` to `end` in seconds, that plays in the reel.

## Privacy boundary

Tell the user this before the first preview:

- **Previews and the storyboard go to the model.** You look at one small frame (512 px) from the middle of each clip to choose clips, and at a low-resolution storyboard of each draft to check its segments. Viewing them sends them to the AI service, so they may leave the Mac. Running locally doesn't make the AI local.
- **Clips, the preview MP4 and the final reel never go to the model.** Treat exported clips, the draft's preview MP4, the final reel and its manifest as file paths only. Don't open, view, play, attach, upload or publish them. The user watches the preview MP4 and the reel on their Mac.
- **The title carries no private details.** It is written from the dates and general themes only (step 7).
- **Date labels carry only dates.** You copy each clip's `date` from the search output into the plan, and the draft writes the label text from it (step 7). You never write label text.
- Keep every file in one working folder for this run: `WORK=~/Movies/Reels/<YYYY-MM-DD>-<short-slug>` (for example `~/Movies/Reels/2026-12-28-winter-break`), dated today. Make it with `mkdir -p`, and if the name is already taken, add `-2`, `-3` and so on. Previews go in `$WORK/previews` and exported clips in `$WORK/clips`. Read the `albums`, `search` and `metadata` output directly instead of saving it to files. Only the working files named in these steps are written to `$WORK`. Step 10 deletes everything except the reel and its manifest once the reel is written. Pass absolute paths.

Every command prints JSON on stdout. When a command fails, it exits nonzero and puts an actionable message on stderr. The exit status tells you what to do:

| Status | Meaning | What to do |
|---|---|---|
| 1 | The command failed (not built, folder not writable, app stopped, or no clip in a draft could be used) | Relay the message; retry once only if it says to try again. If a draft says none of the plan's clips could be used, choose other clips (step 8). |
| 2 | Invalid command line, plan, edit file or `--inputs` list | Fix your arguments, `plan.json` or the inputs list; don't ask the user. |
| 3 | Photos access is not allowed | Stop and relay the message: only the user can grant access. |
| 4 | Some clips failed, but the command finished | The JSON is still complete; read each `error` or `notUsed` reason and carry on. From `photos thumbnails`, skip those clips (step 4). From `photos export-clips`, replace them (step 6). From a `compose-reel --draft`, the draft was written without them: replace them, except those left out for `no_room` (step 8). From the final `compose-reel`, the reel was written without them: report them (step 11). |

iCloud downloads stop on their own after a period with no progress, so a command never hangs on an offline clip; that clip gets an error saying the download stalled. If most clips in a batch fail that way, iCloud or the network is down: tell the user instead of retrying.

## Workflow

### 1. Resolve the request

Turn the request into an inclusive start and end date in the Mac's local calendar, plus a target length, a canvas and a quality.

- For relative wording, check today's date with `date '+%Y-%m-%d (%A %Z)'`.
- A weekend is Saturday–Sunday. "Last weekend" is the most recent completed one.
- Filtering is by capture date, not sync date.
- **Length:** 30–90 seconds, default 45. If the user asks for less than 30 or more than 90, say that is the range and use the nearest end.
- **Canvas:** `portrait` (1080×1920, the default, for phones), `landscape` (1920×1080) or `square` (1080×1080), as the user names it.
- **Quality:** `1080` (the default) or `2160`, which doubles the size. Use 2160 only when the user asks for 4K or says 1080 didn't look good enough.

If the dates are unclear (for example "the trip" or "summer" with no year), ask **one** focused question and don't guess.

Only these filters are supported: date range, favorites and album.

- Some requests are about a place, a person, a face or a keyword. Say that filter isn't supported, then ask whether a date-only reel (or an album) is acceptable. Never drop the filter silently.
- Some wishes, such as "the kids" or "the beach", can only be judged by looking. Say you'll judge them from the previews, as best you can.
- Music, still photos and slow motion are not supported, and there are no transitions between clips, only hard cuts, but the reel fades to black at its end. Say so if the user asks for them. Each clip keeps its own sound.

Never put the user's raw wording into a shell command. Pass only validated dates, numbers and IDs copied from earlier JSON output.

### 2. Optional: an album

If the user names an album, run `./scripts/photos albums`. It prints `[{"id","title","photoCount"}]`. Pick the matching title. If several could match, ask which one. Pass its `id` exactly as listed to `--album`.

### 3. Search for clips

```
./scripts/photos search --from YYYY-MM-DD --to YYYY-MM-DD --media video,live [--favorites] [--album ID] --limit N
./scripts/photos search --year YYYY --media video,live [--favorites] [--album ID] --limit N
```

This prints `[{"id","date","width","height","favorite","kind","duration"}]` in date order, and a `live` result also has `"durationEstimated": true`. `kind` is `video` or `live` (a Live Photo's motion), and `duration` is the clip's length in seconds. For `live` it is only an estimate, about 3 s: the real motion may be shorter or longer. `photos metadata` measures it (step 5). Screenshots, screen recordings and hidden items are excluded.

The reel plays each clip for about 2–5 s, so it needs about one clip per 3.5 s of target length: 13 clips for 45 s, 26 for 90 s. Call this the **clip count**. `--limit` samples across the whole range, so use about 3 times the clip count (for 45 s, `--limit 40`). This gives you room to drop duplicates and weak clips and to keep spares.

- If the result is `[]`, say no clips are visible in that range and offer other dates.
- If there are fewer clips than the clip count, or their durations add up to less than the target length, say the reel may come out shorter and continue with what there is.

### 4. Preview the clips in batches

Number the batches 1, 2, 3 and so on:

```
./scripts/photos thumbnails --ids ID1,ID2,... --size 512 --media live --output "$WORK/previews" > "$WORK/previews-1.json"
```

Send about 24 IDs per batch. Each batch prints `[{"id","path"} | {"id","error","message"}]`, with one upright frame from the middle of each clip: for a video, with its Photos edits applied; for a Live Photo, from its motion (that is what `--media live` asks for; without it you would get the still). The command exits 4 only if no preview in the batch was written. Skip any ID that has an `error` (`not_found`, `unavailable`, `timed_out` or `output_failed`); `message` says why. View only the files listed under `path`.

### 5. Choose the clips and spares

Review the previews and pick the clip count, from IDs that have a preview.

- **Variety:** cover different dates, events and scenes across the range.
- **No near-duplicates:** keep the best of clips that show the same moment.
- **Quality:** prefer clips with clear subjects and faces, well exposed and in focus. Favorites can break ties. Prefer videos over Live Photos when they show the same moment, since they have more seconds to choose from.

Put the chosen clips in **flow order**, the order they will play. For a year, a season or any span of weeks, go chronological by the `date` from step 3. For a single event, such as a party, a trip day or a weekend, open with a strong, clear clip that sets the scene, and end on a strong one.

Then rank about a quarter as many **spares** (3 or 4 for a 45 s reel), best first, from the clips you reviewed but didn't choose. Steps 6 and 8 take replacements from them, so you never pick from clips you haven't seen.

Optionally, run `./scripts/photos metadata --id ID` to get one clip's exact capture time, `kind` and `duration`. For a Live Photo it loads the motion and reports its measured length with `"durationEstimated": false`; if the motion can't be loaded, `duration` is the estimate again and `durationEstimated` is `true`.

### 6. Export the chosen clips

The draft is rendered from the exported clips, so export before drafting. Number the export lists 1, 2, 3 and so on:

```
./scripts/photos export-clips --ids ID1,ID2,... --quality Q --output "$WORK/clips" > "$WORK/exports-1.json"
```

Pass the chosen IDs in flow order, and the quality from step 1. Each clip is written as a `.mov` with the user's Photos edits applied (trims, slo-mo), scaled to about the quality, never the full original. It downloads from iCloud if needed, never overwrites a file and never changes the library. The output is `[{"id","path"} | {"id","error","message"}]` in your order, with the same `error` codes as step 4 plus `not_a_clip`.

If some clips fail, the command exits 4 but still writes the full list. Replace each failed ID with the best remaining spare, in its place in the flow order, and export the replacements once into the next list:

```
./scripts/photos export-clips --ids R1,R2 --quality Q --output "$WORK/clips" > "$WORK/exports-2.json"
```

If there are no spares left, or replacements fail too, don't retry again: go on with the clips that exported, and report the shortfall in step 11.

After every export, combine the lists, failures included:

```
jq -s add "$WORK"/exports-*.json > "$WORK/exported.json"
```

Entries with an `error` have no file and are left out of the inputs lists below.

### 7. Write the reel plan and draft

Write `$WORK/plan.json` with your file tool (not a shell command, since it holds text you wrote):

```json
{"title": "Snow Days & Sledding", "subtitle": "December 20–28, 2026",
 "canvas": "portrait", "quality": 1080,
 "clips": [{"id": "ID1", "date": "2026-12-20"}, {"id": "ID2", "date": "2026-12-24"},
           {"id": "...", "date": "..."}]}
```

- **clips:** every clip that exported in step 6, in flow order, each once. Leave out `start` and `end`: the draft chooses each segment.
- **date:** each clip's `date` from step 3's search output, copied exactly as printed (`YYYY-MM-DD`). The draft uses the dates to add **date labels**: a small label in the lower-left corner, such as "Dec 24", or "March" when the clips span more than 31 days, that shows briefly when the date moves on. It never labels the opening clip, and a label starts at least 8 s into the reel and at least 8 s after the last one started, and adds the year when the dates cross New Year. It adds labels only when every clip it plays has a date, the dates never go back in flow order, and they cover more than one day, so a single-event reel ordered for the story, or a one-day reel, gets none, without an error. Don't change a date or write label text yourself. If the user asked for no dates on the reel, leave `date` out of every clip. A `date` that isn't a valid ISO 8601 date makes the draft exit 2: copy it again from the search output.
- **title:** a short title from the dates plus themes you saw in the previews, for example "Snow Days & Sledding" or "A Summer of Lakes". Keep it to about 5 words or 35 characters; a longer title breaks onto more lines and is set smaller. Use only dates and general themes. Never use names, places, schools, teams or any text read from the clips (signs, shirts, cakes, documents).
- **subtitle:** the date range, for example "December 20–28, 2026" or "October 10–11, 2026".
- **canvas** and **quality:** from step 1. The quality must be the one the clips were exported at.

Make the draft's inputs list, which must name exactly the plan's clips, then draft:

```
jq --slurpfile doc "$WORK/plan.json" '[.[] | select(.path and (.id | IN($doc[0].clips[].id)))]' "$WORK/exported.json" > "$WORK/draft-inputs.json"
./scripts/compose-reel --draft --output "$WORK/draft.mp4" --plan "$WORK/plan.json" --inputs "$WORK/draft-inputs.json" --duration SECONDS
```

The draft divides the target length among the clips, about 2–5 s each and longer for better clips, and plays the best-scoring stretch of each, scored on this Mac. A clip never gets less than 2 s (or its whole length, if shorter): if the plan has more clips than that fits, the lowest-scoring ones are left out as `no_room`. It writes three files and prints `{"status","edit","storyboard","previewMP4","duration","target","shortfall","used","notUsed"}`:

- `edit`: the **edit file**, `$WORK/draft.mp4.edit.json`, with every clip it plays in order, its segment's `start` and `end`, and its date `label` if it has one. The final reel is rendered from it and draws the labels exactly as written.
- `storyboard`: `$WORK/draft.mp4.storyboard.jpg`, one row per played clip, labelled with its number and time range, and its date label's text if it has one, showing the first, middle and last frame of its segment. With many clips the rows are set in two or three columns: read down the first column, then the next.
- `previewMP4`: `$WORK/draft.mp4`, a 640 px preview MP4 for the user. Never open it.

If it exits 2 saying the `--inputs` clips do not match the plan, make `draft-inputs.json` again from the current `plan.json`.

### 8. Review the draft

View the storyboard, and read the edit file and `notUsed`.

**Clips left out.** `notUsed` lists each plan clip the draft dropped, as `{"id","reason","message"}`: `unreadable`, `too_short`, `no_usable_segment` (nothing sharp or steady enough), `segment_out_of_range` (a `start`/`end` you set runs past the clip's end), or `no_room` (no room left at 2 s a clip). A clip the draft chose but the preview MP4 couldn't render is listed too, with the render's reason (such as `unreadable`), and is left out of the edit file and the preview MP4, so the final matches what the user watches. For `segment_out_of_range`, fix that clip's times. For `no_room`, the plan has more clips than the target length holds at 2 s each, and these scored lowest: don't replace them. Leave them out of `plan.json` if you draft again, and report them in step 11; draft longer only if the user's length allows it. For the others, replace the clip with the best remaining spare in `plan.json`, export the spare as in step 6, and draft again.

**Shortfall.** `shortfall` is how many seconds short of the target the draft is. When it is more than a few seconds and spares remain, add spares to `plan.json` in flow order, export them as in step 6, and draft again. Otherwise accept the shorter reel and report it in step 11.

**Segments.** Check each storyboard row: the moment the clip was chosen for should be in its frames, the subject in view, and the opening row should leave room for the title over it. The title fades in over the first quarter second, holds until 2 s and is gone by 2.75 s, or sooner when the opening segment is shorter, so it never shows over the second clip; an opening segment under about 3 s leaves it little time to read. A date label fades in over its clip's first quarter second and is gone by 1.75 s, or sooner over a shorter segment. The reel fades out over the last clip's final second (its last row's last frame is from just before the fade), so leave the moment to end on before it. If a segment misses the moment, set that clip's `start` and `end` in `plan.json`, within the clip's `duration` from step 3, about 2–5 s apart, and draft again. A Live Photo's `duration` from search is only an estimate, so before setting its times run `./scripts/photos metadata --id ID` and keep them within the measured `duration` it reports. If that still says `"durationEstimated": true`, set them only when the times you want lie inside the segment its storyboard row already shows, which the draft measured from the real clip; otherwise leave its segment to the draft. The draft keeps given times as written and fills the rest around them.

**Date labels.** When the plan has dates, check the label text on the storyboard rows: a label should appear where the date moves on, and say a date that fits the clips around it. The labels come from the dates you copied, so if a row has none where you expected one, the 8 s gap or the rules in step 7 held it back: that is expected, not a fault. If no row has a label though the clips span several days in date order, check that every clip in `plan.json` has its `date` from step 3, fix any that are missing or changed, and draft again. Never edit a `label` in the edit file.

Redraft at most twice for segments, so the run stays short. Each new draft overwrites the last, and the final always comes from the latest draft's edit file. When the draft is right, tell the user the preview MP4's path (`$WORK/draft.mp4`) so they can watch it on their Mac, but don't wait for them unless they asked to approve it.

### 9. Render the final reel

Make the final inputs list from the edit file, which may hold fewer clips than the plan, then render:

```
jq --slurpfile doc "$WORK/draft.mp4.edit.json" '[.[] | select(.path and (.id | IN($doc[0].clips[].id)))]' "$WORK/exported.json" > "$WORK/inputs.json"
./scripts/compose-reel --output "$WORK/reel.mp4" --edit-from "$WORK/draft.mp4.edit.json" --inputs "$WORK/inputs.json"
```

Don't pass `--canvas` or `--quality` here: the final run takes them from the edit file and rejects both with exit 2. To change either, change `plan.json` and draft again (re-exporting the clips for a new quality).

This renders the edit file's segments exactly as written, with no new scoring: hard cuts at 30 fps, an SDR H.264 MP4 at the canvas and quality, each clip's own sound fading at every cut, the title and subtitle over the opening clip, and each date label over its clip. It writes `$WORK/reel.mp4.manifest.json` beside the reel, recording the Photos IDs, the segments, the date labels, the order, the canvas, the quality and the title.

It prints `{"status","output","manifest","width","height","duration","used","notUsed"}`. If `notUsed` is not empty (`unreadable` or `segment_out_of_range`), the command exits 4 after writing the reel without those clips. That is not a failure to retry: report them in step 11.

If it exits 2 saying the `--inputs` clips do not match the edit file, make `inputs.json` again from the edit file. Don't render from `plan.json`.

### 10. Clean up

Once the reel is written (status 0 or 4 from the final `compose-reel`), delete everything in `$WORK` except the reel and its manifest: the previews, the exported clips, the plan, the draft, its edit file and storyboard, and the working lists.

```
find "${WORK:?}" -mindepth 1 -maxdepth 1 ! -name reel.mp4 ! -name reel.mp4.manifest.json -exec rm -rf -- {} +
```

If the final `compose-reel` exited 1, delete nothing: fix the problem and render again from the same files. The originals stay in the Photos library. The manifest still records the Photos IDs, segments and title, but it can't re-render the reel, because its clips are gone.

### 11. Report

Tell the user:

- the reel's path and its manifest's path
- the title and subtitle on the reel, its length, canvas and quality
- that date labels were added, when there are any
- that the previews, exported clips, draft and working files were deleted, while the originals stay in Photos
- how many clips were used, and any shortfall from the target length
- which clips couldn't be used, from export errors and `notUsed`, and which you replaced
- any limitation from step 1, such as an unsupported filter or fewer clips than needed

Don't open, play or attach the reel.
