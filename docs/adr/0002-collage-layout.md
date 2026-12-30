# Collage layout

**Decision record** / Hero-led collage with scrapbook touches and a title card

*Amended (#19): the smaller prints wrap around the featured photos instead of sitting in a strip beside them, every photo is a tilted print, and the face rule is tighter. See section 06.*

*Amended (#34): the featured cluster takes a set share of the page, prints have a size floor and always stay 60% visible, cats and dogs are protected as faces, tilts spread across their range, and each seed keeps the best of several candidate layouts. See section 07.*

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
- **Small prints.** Tilted 3–8°, alternating direction around the ring so the page doesn't lean. *(Spread evenly since section 07.)* They stay smaller than the featured photos.
- **Frames follow the photos.** Every frame keeps close to its photo's shape: a featured frame stretches at most a fifth from it to fill the cluster, and a print's frame likewise. The featured arrangement (side by side, stacked, an L or a zigzag) is the one that fills the cluster area best with the photos at their own shapes.
- **Crops keep faces whole.** Every crop holds every face box of its photo. Where a frame's shape would cut a face, the frame changes shape (toward the photo's own, which always holds them) instead. A face box crossing the crop's edge counts as a face for overlap checks, never as clear. Detection's subject box is the faces together with the salient area, so a pet or object beside the people is aimed at too; a salient area over half the photo is still ignored. *(Cats and dogs get their own boxes since section 07.)*
- **Featured photos.** A thin white border (thinner than the small prints') and a 0–1.5° tilt, so they stay calm anchors. Two or three featured photos tuck slightly over each other's **corners**, not along whole edges. Where a corner tuck would cover a face, the layout tries the other corners and smaller tucks, then the other arrangements' corners, and only then sets them a gap apart. Featured photos remain the largest frames, and no print grows past about half the smallest of them.
- **Face rule.** No print, featured photo or the title card covers a face box. Face boxes are padded 5% on each side (down from 20%). For each print the placement tries the seeded spot, then shallower reaches over the cluster, then spots slid along the featured photo's edge and round its corners, all face-free, before shrinking the print. Failing that it settles for a tilted spot over a neighbouring print or a featured photo's border, then the same straightened as the last resort, and only if all of those fail keeps its tilt inside its own ring cell; it is never left flat and touching nothing by choice. A single print covers at most 25% of any featured photo, so the cluster still reads.

**Consequences.** Layout files written before the wrap need not stay readable; their shape is unchanged. Property tests on the pure layout function guard overlap, tilt ranges and alternation, face clearance, the title corner and seed diversity, so the layout cannot drift back into tidiness unnoticed.

## 07 Amendment: cluster share, visible prints, pets and candidate scoring

**Context.** A real 2026 run of the wrap layout still read as a page of similar photos: the featured photos were only about 1.3–1.5× a print's size. Nothing limited how much of a print could be covered while its faces stayed clear, so a dog print and a garden print were mostly hidden. Face detection found only people, and the salient area was ignored when it covered over half the photo, so a dog beside a child could be cropped off or covered. Most tilts sat near 3°. And about one draft in three was clearly weak (empty paper, a lopsided page or a buried print), so the agent often chose between two real options, not three.

**Decision.** The wrap structure, the plan, drafts, `--layout-from`, Vision on the Mac and the privacy boundary are unchanged; there is no manifest or layout file schema change. The targets below are tuning constants, named together in one place (`Collage.Tuning`) so a visual check can adjust them.

- **Cluster share.** The featured cluster is sized to a target share of the canvas, measured as the box round the featured frames: 55% with up to 8 photos, falling evenly to 40% at 20, so a crowded collage keeps readable prints. One featured photo is very large; with three, each is smaller. The ring's bands thin, and the margins on the unwrapped sides shrink, to make that room. Wraps that cannot give the cluster at least its target less 10 points are not offered to the seeds (if none can, only the roomiest are kept). The 10 points are needed: a square page with one featured photo among 7–9 reaches only about 43% against its 55%, and 32% against 40–43% at 18–20 photos. With 1–3 photos the card's lone band runs along whichever side leaves the photos more room. A featured photo set against the page's orientation (a 3:2 photo on a portrait page) is as large as the page's width lets it be, stretched by a fifth at most, and can fall below the band: at worst about 34% where 55% is the target; the property tests hold it to over 60% of its target.
- **Print floor.** No print's shorter side is below 1/8 of the canvas's short edge. When the prints don't fit at the floor, the cluster gives ground first, down to its band's lower bound; only then does the floor give way. A face or pet still beats the floor: a print left in its own cell stays below the floor rather than cover one.
- **Visible share.** At least 60% of every photo, prints and featured photos alike, stays visible under everything drawn above it, the title card included. A spot that would bury a photo below that is refused in the same order as a face: other spots first, then a smaller print, then the established fallbacks. The share is measured as the score measures it (below): exact covered lengths along lines across each photo, one measure for the rule and the score, so a draft and its final refuse the same spots. This is on top of the 25% cover cap on featured photos, which stays.
- **Animal boxes.** Detection adds cats and dogs from Vision's animal recognition, on the same 512 px downscale, so drafts and finals agree. Each animal box is treated exactly as a face box: never covered by a photo or the title card, never cut by a crop edge, and able to trigger the straightening fallback. The subject box is the faces and animals together with the salient area (still left out when over half the photo). Other animals are not detected.
- **Tilts.** A print's tilt is drawn evenly from 3–8°, still alternating left and right round the ring, no longer at least 5° for every other print, so tilts no longer bunch at either end. Prints are straightened only by the existing fallback; featured tilts are unchanged.
- **Candidate scoring.** For each seed the layout builds 4 candidate layouts and keeps the best-scoring one (the first of equals). The seed alone fixes the structure: which sides the ring wraps, where the cluster sits (how far in from each unwrapped side, and where in its area when it leaves some free), which prints reach deep and which shallow, and the corner the featured photos tuck at first. So seeds 1–3 still differ in structure. Seeds walk the wraps that reach the cluster band; each pass through that list swaps which prints reach deep and, from the second pass, moves the tuck corner on. Where only one or two wraps reach the band, seeds 1–3 cannot all wrap different sides, and where the featured photos then fill their whole area the cluster has nowhere else to sit: two of the three seeds share their wrap and the cluster's place, and differ only in which prints reach deep (moving them about a twentieth of the short edge) and, with two or three featured photos, the tuck corner. Offering them a wrap below the band, or holding back cluster room, would break the cluster share for the sake of variety, so that pair is accepted; the property test asks at least two of the three pairs to differ in ring or cluster. The candidates vary everything else the seed used to draw: the featured photos' tilts, the title card's nudge, the ring's spacing, and each print's tilt, reach, size and offset. The first candidate draws from the seed itself; the others from sub-seeds derived from it, so the layout is still a pure function of photos, canvas, title corner and seed. The score is *0.5 × the least visible share of any photo − 1 × the empty paper share − 1 × how far the covered area's centre lies from the canvas centre* (in shares of the width and height). It measures exact covered lengths along lines across the canvas and each photo rather than counting sample points, so it changes smoothly with the geometry and a draft and the full-size collage, whose sizes differ, pick the same candidate. Two counts weigh against a candidate as well: each photo alone (sharing under 3% of itself with any other photo, −1 each) and each strip (three or more prints in a row along one side of the page whose centres line up across it within a tenth of their depth, −0.5 each). Each outweighs what the shares can differ between candidates, so a seed keeps a candidate without them where it has one. They are counts, not smooth measures, but of shapes far from their thresholds where rounding differs between a draft and its final. Over a broad sample (4,320 layouts) this took strips from 20 to 3 and prints alone, with featured photos that are all face, from 47 to 8. The rest are not chosen: the 60% visible share and the face rule leave such a print no spot over its neighbours in any candidate, which #19's "never alone by choice" allows. The property tests forbid strips in their samples and allow one print alone where the featured photos are all face.

**Consequences.** Drafts are steadier: each is the best of its seed's candidates, so picking among three is a real choice. A layout costs several times the work of one arrangement, still well under a second per draft. Some prints in crowded, face-filled rings straighten or shrink more often, since the floor and the visible share leave fewer spots. Property tests on the pure layout function now also guard the cluster band, the floor, the 60% visible share, animal clearance, the tilt spread and that the chosen candidate scores no worse than its siblings.

**Option rejected.** Scoring on a point lattice was tried first: the slightly different geometry of a draft and the full-size collage made them pick different candidates, so the final no longer matched its draft.
