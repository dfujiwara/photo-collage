# Reel uses edited versions at a requested size

**Decision record** / Clips come from Photos with the user's edits applied, sized to the output

Spec: [#24 Reel: a short highlight video from the library's videos and Live Photos](https://github.com/dfujiwara/photo-collage/issues/24). Departs from ADRs 0001 and 0002 for the reel only.

## 01 Context

ADR 0001 has the collage export **unedited originals** at full resolution ("Export selected full-resolution photos; preserve originals"), and ADR 0002 renders the final collage from them. For a still photo that is cheap and gives the best print.

Clips are different:

- Users edit videos in Photos: they trim off the fumbling at the start and end, and set slow-motion ranges. The original file still has those parts. A reel built from originals would bring back footage the user already cut out, and would play slo-mo clips at capture speed.
- Original videos are often 4K and large. Downloading every chosen clip in full from iCloud is slow and wastes disk, only for the reel to be scaled down to 1080p.

## 02 Decision

**The reel uses the edited version of each clip**, with the user's Photos edits (trims, slo-mo) applied, **requested at about the output resolution**, never the full original. Live Photos contribute their motion part. The collage is unchanged: it still exports unedited originals.

One **`--quality 1080|2160`** setting (default 1080) sets both the size requested from Photos and the reel's output resolution: portrait 1080×1920, landscape 1920×1080 or square 1080×1080 at 1080, doubled at 2160. The same value is passed to clip export and written as the reel plan's `quality`, so the source is never much smaller than the output (soft) or much larger (wasted download). The user can try 2160 if 1080 doesn't look good enough.

The final reel is SDR H.264 at 30 fps, so HDR sources (HLG, as iPhones record, and PQ) are converted to SDR: their reference white becomes SDR white, so colours up to it keep their SDR look. From macOS 15 the highlights above reference white are rolled off into the top of the SDR range. Before macOS 15 (the tools run from macOS 13) they are not: highlights above reference white clip to white, such as a bright sky losing its detail, while everything up to reference white stays correct. We accept that rather than write our own tone-mapping for older systems.

## 03 Privacy boundary

Using edited versions changes what is read from the library, not what the model sees. The boundary of ADR 0001 still holds:

- The agent sees only one middle-frame preview per clip, at the preview size it already uses for photos, and the low-resolution storyboard of a draft, built from frames of those same clips.
- Exported clips, the preview MP4 and the final reel are file paths only. The agent never opens, views, attaches, uploads or publishes them. The user watches the preview MP4 and the reel on their Mac.
- Segment scoring and subject detection run with Vision on the Mac, on frames `compose-reel` has already decoded. Nothing leaves the Mac.
- The title is limited to dates and general themes, so private details seen in previews are not shown in the reel.
- Exporting is still read-only: requesting an edited version renders a copy and never writes back to the library, which stays unchanged as in ADR 0001, section 07.

## 04 Consequences

- A reel reflects how the user left each clip in Photos. If they later change an edit, a new reel picks it up; an old manifest's segments may no longer line up.
- Segment start and end times in the edit file are in the edited clip's own time, not the original's.
- Clip export can't reuse the collage's original-resource export; it requests a rendered version at a size. The photo export path stays as it is.
- The manifest records the quality, so it is clear what size was requested.

## 05 Options considered

| Option | Outcome |
|---|---|
| Edited version at about the output resolution | **Chosen.** Keeps the user's trims and slo-mo, and keeps iCloud downloads small and fast. |
| Unedited originals, as the collage | Rejected. Brings back cut footage, ignores slo-mo, and downloads full 4K files to make a 1080p reel. |
| Originals, with `compose-reel` reapplying the Photos edits | Rejected. Photos' adjustment data isn't a stable format to reimplement; Photos already renders it. |
| Separate settings for source size and output size | Rejected. Two knobs that should always agree; one `--quality` can't be set wrong. |
