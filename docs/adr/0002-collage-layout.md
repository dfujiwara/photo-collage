# Collage layout

**Decision record** / Hero-led collage with scrapbook touches and a title card

## 01 Context

`compose-collage` offered two layouts: an equal grid, and a hero tile beside a grid. Both fit each whole photo inside its tile with letterbox bars and never overlap anything, so collages looked uniform and flat. Nothing on the collage said what it covered, which leaves a year-in-review print on a wall without context. The user also had to know about `--layout` and `--background` up front, which is more choice than anyone wants.

The agent running the skill is the only part of the system that has seen the photos (as 512 px previews), so it is best placed to judge which photos matter and what story they tell. It is poor at pixel geometry and must not see originals or the full-resolution collage (ADR 0001, section 07).

## 02 Decision

Replace both layouts with a single **hero-led layout with scrapbook touches**:

- 1–3 **featured** photos are drawn large and anchor the page. The other photos are smaller white-bordered prints, slightly tilted, tucked around and overlapping the featured ones. Overlap eases off as the count grows; 1–3 photos are laid out as featured photos plus the title card.
- Every photo is cropped to fill its frame, with no letterbox bars.
- A **title card**, a paper-label piece placed inside the arrangement, carries a title and a date-range subtitle in macOS system fonts (serif title, sans subtitle).
- The background is always a warm off-white paper. `--layout` and `--background` are removed.

**The AI decides the story; the renderer decides the geometry.** The agent writes a **layout plan** (`--plan`, JSON) with the title, subtitle, canvas shape, print size, reading order, featured photos and title-card corner, referring to photos by Photos ID. The renderer turns the plan into frames, rotations, crops and z-order through a pure layout function, with a `--seed` that makes the scatter reproducible.

**Drafts, then one final render.** The agent renders three low-resolution **drafts** (`--draft`, seeds 1–3) from the previews it has already seen, views them, and picks one. Each draft writes a **layout file** beside it (`draftN.jpg.layout.json`) recording the plan, the seed and every placement in canvas-relative unit coordinates. Only the chosen photos are then exported, and the full-resolution collage is rendered once from the originals with `--layout-from` the chosen draft's layout file: no new layout pass and no subject detection, so the final matches the chosen draft exactly. If an export fails, the agent swaps in other reviewed previews and drafts again, so the final's photos always match its draft. The manifest records the same placements, so a PDF from it matches the JPEG.

**Faces stay visible.** On-device Vision (face rectangles, with attention-based saliency as fallback) finds face and subject boxes in each decoded image. Crops aim at them; overlapping photos and the title card never cover a face box. When nothing is found, the crop is centred.

**The title carries no private details.** The agent writes it from the dates plus themes seen in the previews (for example "Paint, Pumpkins & Christmas"). It never includes names, places, schools or text read from photos.

## 03 Privacy boundary

This keeps the boundary set by ADR 0001:

- Drafts are built only from the 512 px previews the model has already seen, so viewing them sends nothing new about the photos to the model.
- Exported originals and the full-resolution collage are never shown to the model.
- Face and subject detection runs with Vision on the Mac, on images the renderer has already decoded; nothing leaves the Mac.
- The title is limited to dates and general themes, so private details seen in previews are not printed on the collage.

## 04 Consequences

- The user makes no layout or background choice; the canvas shape is chosen by the agent from the photos unless the user names one, and the print size stays 12x8 by default.
- The skill workflow changes order: arrange before export. Only the chosen photos are downloaded from iCloud, once.
- The agent spends a few seconds rendering and viewing three drafts per collage.
- Manifests record the plan, title, seed and placements, and their version is bumped; version-1 manifests are no longer readable. `--manifest` redraws the recorded placements, which keeps the JPEG and PDF identical.
- Cleanup also deletes the plan, drafts, their layout files and the previews list.
- Layout geometry is a pure function of its inputs, testable with synthetic aspect ratios and face boxes and no real photos.
- ADR 0001, section 06 step 5 ("fits or crops images into a grid") no longer describes the renderer; the rest of ADR 0001 stands.

## 05 Options considered

| Option | Outcome |
|---|---|
| Hero-led with scrapbook touches | **Chosen.** Clear focal point, warm hand-made feel, and stays readable from 1 to 20 photos. |
| Keep grid and hero, add polish | Rejected. Equal tiles and letterboxing were the core of the "boring" problem. |
| Renderer picks featured photos and order alone | Rejected. The renderer cannot judge which photos matter; the agent has seen the previews. |
| Agent places every photo by coordinates | Rejected. Geometry is error-prone for the model and hard to test; the plan stays small. |
| Agent views the full-resolution collage | Rejected. Breaks the ADR 0001 privacy boundary; drafts from previews give the same judgement. |

**For future exploration** (out of scope now; any of these may come back as a style option):

- Pure scrapbook scatter: every photo tilted and overlapping, no featured anchor.
- Clean mosaic with shadows: tight, untilted tiles of mixed sizes with drop shadows.
- A title banner across the top or bottom of the page instead of a title card.
- The title overlaid on the hero photo.
- Reintroducing layout and background options once more than one style exists.
