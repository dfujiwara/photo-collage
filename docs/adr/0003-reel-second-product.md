# Reel as a second product

**Decision record** / A highlight video built in the same repo, sharing the `photos` CLI

Spec: [#24 Reel: a short highlight video from the library's videos and Live Photos](https://github.com/dfujiwara/photo-collage/issues/24).

## 01 Context

The tools only work with still images. `photos search` returns images only, `photos metadata` returns nothing for a video, and `photos export` refuses a video with `not_a_photo`. A trip or weekend often has a handful of videos and many Live Photos, and none of that motion can be used. The user wants a short **reel** of a time period, asked for in plain language the same way as a collage, to watch on a phone and send to family.

Everything a reel needs from the library (finding clips by date, album and favorites, small previews for the agent, exporting only the chosen items, the per-ID failure reports, the read-only guarantee) already exists in `photos` for photos. What differs is the output: a timed video instead of a still arrangement.

## 02 Decision

The reel is a **second product in this repo**, not a mode of the collage and not a separate repo:

- A new `compose-reel` executable, modeled on `compose-collage`: a plan from the agent, an input list of exported files by Photos ID, a `--draft` run that writes an **edit file**, a **storyboard** and a preview MP4, and a final run from the edit file with no new scoring. Exit statuses, `--help`, `--version` and the JSON result follow `compose-collage`.
- A new reel skill beside the collage skill, with the same shape: working folder, search, review previews, plan, draft, export, final render, clean up.
- Both products share the one `photos` CLI. It gains clip support (`search --media`, clip previews, clip metadata, clip export); with no `--media` it behaves exactly as today, so the collage doesn't change.
- **The library target (`CollageCore`) isn't split.** Reel code depends on it as it is. Splitting it into library-access and collage modules is left until its name or contents actually get in the way.

**The agent picks the clips and their order; the tool picks the seconds.** This mirrors ADR 0002's "the AI decides the story; the renderer decides the geometry". The agent has seen one middle-frame preview per clip and judges which clips matter and how they flow. `compose-reel` divides a target length among them and picks each clip's **segment** with on-device Vision scoring, which the agent can override with explicit start and end times in the edit file.

## 03 Privacy boundary

The reel keeps the boundary set by ADR 0001 and restated in ADR 0002. The agent sees only middle-frame previews and the low-resolution storyboard; exported clips, the preview MP4 and the final reel are file paths only. Segment scoring and subject detection run with Vision on the Mac. The title carries dates and general themes only. ADR 0004 covers how this holds even though the reel uses edited versions, and ADR 0005 how it holds for date labels, which carry dates only.

## 04 Consequences

- One package builds three executables: `photos`, `compose-collage` and `compose-reel`.
- Changes to `photos` must leave its photo-only behavior byte-for-byte the same, since the collage skill relies on it.
- `CollageCore` holds code that isn't about collages. That is accepted for now.
- Reels are kept under `~/Movies/Reels/`, collages under `~/Pictures/Collages/`. The final naming of the product and its folder will be revisited.

## 05 Options considered

| Option | Outcome |
|---|---|
| Second product in this repo, sharing `photos` | **Chosen.** Reuses library access, previews, export and the read-only guarantee; one place to keep the privacy rules consistent. |
| A video mode of `compose-collage` | Rejected. Timing, audio and segment choice have nothing in common with page geometry; one command would carry two unrelated sets of options. |
| A separate repo with its own Photos CLI | Rejected. Duplicates PhotoKit access, authorization and failure handling, and lets the two privacy boundaries drift apart. |
| Split `CollageCore` into library-access and collage modules first | Deferred. Real work with no user-visible gain yet; done when the shared name gets in the way. |
| The agent picks segments from many sampled frames | Deferred. Costs many more previews per clip; the edit file's start and end overrides leave room for it later. |
