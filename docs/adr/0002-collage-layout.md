# Collage layout

**Decision record** / Hero-led collage with scrapbook touches and a title card

*Amended (#19): the smaller prints wrap around the featured photos instead of sitting in a strip beside them, every photo is a tilted print, and the face rule is tighter. See section 06.*

## 01 Context

`compose-collage` offered two layouts: an equal grid, and a hero tile beside a grid. Both fit each whole photo inside its tile with letterbox bars and never overlap anything, so collages looked uniform and flat. Nothing on the collage said what it covered, which leaves a year-in-review print on a wall without context. The user also had to know about `--layout` and `--background` up front, which is more choice than anyone wants.

The agent running the skill is the only part of the system that has seen the photos (as 512 px previews), so it is best placed to judge which photos matter and what story they tell. It is poor at pixel geometry and must not see originals or the full-resolution collage (ADR 0001, section 07).

## 02 Decision

Replace both layouts with a single **hero-led layout with scrapbook touches**:

- 1–3 **featured** photos are drawn large and anchor the page as a **featured cluster**. The other photos are smaller white-bordered prints in a **ring** wrapped around two or three sides of the cluster, tucked over its edges and corners and over each other (the **wrap layout**, section 06). With many prints they get smaller and overlap more, in a single ring; 1–3 photos are laid out as featured photos plus the title card.
- Every photo is cropped to fill its frame, with no letterbox bars.
- A **title card**, a paper-label piece placed inside the arrangement, carries a title and a date-range subtitle in macOS system fonts (serif title, sans subtitle).
- The background is always a warm off-white paper. `--layout` and `--background` are removed.

**The AI decides the story; the renderer decides the geometry.** The agent writes a **layout plan** (`--plan`, JSON) with the title, subtitle, canvas shape, print size, reading order, featured photos and title-card corner, referring to photos by Photos ID. The renderer turns the plan into frames, rotations, crops and z-order through a pure layout function, with a `--seed` that makes the scatter reproducible.

**Drafts, then one final render.** The agent renders three low-resolution **drafts** (`--draft`, seeds 1–3) from the previews it has already seen, views them, and picks one. Each draft writes a **layout file** beside it (`draftN.jpg.layout.json`) recording the plan, the seed and every placement in canvas-relative unit coordinates. Only the chosen photos are then exported, and the full-resolution collage is rendered once from the originals with `--layout-from` the chosen draft's layout file: no new layout pass and no subject detection, so the final matches the chosen draft exactly. If an export fails, the agent swaps in other reviewed previews and drafts again, so the final's photos always match its draft. The manifest records the same placements, so a PDF from it matches the JPEG.

**Faces stay visible.** On-device Vision (face rectangles, with attention-based saliency as fallback) finds face and subject boxes in each decoded image. Crops aim at them; overlapping photos and the title card never cover a face box. When nothing is found, the crop is centred. Face boxes are padded 5% on each side, and placement looks for face-free spots before giving ground (section 06).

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
| Small prints in a strip of grid cells beside the featured photos | First implementation; superseded by the wrap layout (section 06). It looked tidy rather than layered, and seeds 1–3 gave near-identical drafts. |
| Face boxes grown 20%, overlaps refused by shrinking or straightening | First implementation; superseded (section 06). On photos full of people almost every overlap was refused. |

**For future exploration** (out of scope now; any of these may come back as a style option):

- Pure scrapbook scatter: every photo tilted and overlapping, no featured anchor.
- Clean mosaic with shadows: tight, untilted tiles of mixed sizes with drop shadows.
- A title banner across the top or bottom of the page instead of a title card.
- The title overlaid on the hero photo.
- Reintroducing layout and background options once more than one style exists.

## 06 Amendment: wrap layout

**Context.** The first real run (2024, 12 photos) looked tidy rather than like a scrapbook. The small prints sat in neat rows in a strip of grid cells beside the featured photos, barely tilted (1.5–4.5°) and barely overlapping. Face boxes grown 20% made the never-cover-a-face rule refuse almost every overlap on photos full of people, and the renderer reacted by shrinking or straightening prints. The seed changed only tilt, a ±5% offset and growth, so the three drafts were near-identical and picking one was no real choice.

**Decision.** The strip is replaced by the wrap; the plan, drafts, `--layout-from`, Vision and the privacy boundary are unchanged.

- **Wrap structure.** The featured photos form a cluster; the other prints form one ring of bands along two or three sides of the canvas around it. Two sides are always next to each other, never opposite, and from six prints the ring always wraps three, so it reads as a ring and not as strips. The bands thin or deepen (within limits) so the cluster area takes the featured photos' shape. The seed picks which sides are wrapped, from a list that runs from the wrap fitting the featured photos best to the worst, so seeds 1–3 give the best three; it also moves the cluster toward the unwrapped sides and spaces and sizes the cells along the ring, so the three drafts differ in structure, not only in tilt. Each print is grown and pushed from its cell over the nearest featured photo's edge or corner, alternately deep and shallow around the ring and varying in size, so neighbouring prints in a band don't line up. The same inputs and seed still give identical placements.
- **Title card.** The card is a piece of the ring in the plan's `titleCorner`; the seed nudges it only slightly within that corner, and no print covers it. Reading order runs clockwise round the ring from the card.
- **Small prints.** Tilted 3–8°, alternating direction around the ring so the page doesn't lean. *Amended (#38): the tilt is spread evenly across the whole range, no longer at least 5° for every other print, so tilts no longer bunch at either end.* They stay smaller than the featured photos.
- **Frames follow the photos.** Every frame keeps close to its photo's shape: a featured frame stretches at most a fifth from it to fill the cluster, and a print's frame likewise. The featured arrangement (side by side, stacked, an L or a zigzag) is the one that fills the cluster area best with the photos at their own shapes.
- **Crops keep faces whole.** Every crop holds every face box of its photo. Where a frame's shape would cut a face, the frame changes shape (toward the photo's own, which always holds them) instead. A face box crossing the crop's edge counts as a face for overlap checks, never as clear. Detection's subject box is the faces together with the salient area, so a pet or object beside the people is aimed at too; a salient area over half the photo is still ignored.
- **Featured photos.** A thin white border (thinner than the small prints') and a 0–1.5° tilt, so they stay calm anchors. Two or three featured photos tuck slightly over each other's **corners**, not along whole edges. Where a corner tuck would cover a face, the layout tries the other corners and smaller tucks, then the other arrangements' corners, and only then sets them a gap apart. Featured photos remain the largest frames, and no print grows past about half the smallest of them.
- **Face rule.** No print, featured photo or the title card covers a face box. Face boxes are padded 5% on each side (down from 20%). For each print the placement tries the seeded spot, then shallower reaches over the cluster, then spots slid along the featured photo's edge and round its corners, all face-free, before shrinking the print. Failing that it settles for a tilted spot over a neighbouring print or a featured photo's border, then the same straightened as the last resort, and only if all of those fail keeps its tilt inside its own ring cell; it is never left flat and touching nothing by choice. A single print covers at most 25% of any featured photo, so the cluster still reads.

**Consequences.** Layout files written before the wrap need not stay readable; their shape is unchanged. Property tests on the pure layout function guard overlap, tilt ranges and alternation, face clearance, the title corner and seed diversity, so the layout cannot drift back into tidiness unnoticed.
