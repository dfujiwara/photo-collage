# Photo Collage

Tools that turn a time period of the user's Apple Photos library into something to keep or share: a printed or on-screen **collage** of still photos, or a short **reel** of video. The agent judges the story from small previews; the tools do the geometry and the timing.

## Shared language

**Photos ID**:
The Photos library's own identifier for a photo or clip, used everywhere a photo or clip is named.
_Avoid_: Filename, asset name

**Preview**:
A small still image the agent reviews in place of the real photo or clip: a photo scaled down, or one frame from the middle of a clip.
_Avoid_: Thumbnail (except as the `photos thumbnails` command name)

**Title**:
The short heading and date-range subtitle the agent writes for a collage or reel, from the dates and general themes only, never names, places, schools or text read from photos.

**Draft**:
A cheap, low-resolution rehearsal of the output that the agent checks before the one final render, which follows the draft exactly.

**Manifest**:
The record written beside a final output that says which Photos IDs went into it and how they were arranged.
_Avoid_: Log, metadata file

## Collage

**Collage**:
A single still image (JPEG, optionally also a PDF) arranging a set of photos on a paper background.

**Layout plan**:
The agent's description of a collage: title, canvas shape, print size, reading order, featured photos and title-card corner.
_Avoid_: Layout, config

**Featured photo**:
One of the 1–3 strongest photos of a collage, drawn large to anchor the page.
_Avoid_: Hero

**Title card**:
The paper-label piece inside a collage's arrangement that carries the title.
_Avoid_: Banner, caption

**Protected box**:
A face, cat or dog found in a photo: no crop of the photo cuts it and nothing drawn above covers it.
_Avoid_: Face (where animals are meant too)

**Layout file**:
The record a collage draft writes of every photo's placement, from which the final collage is drawn.

## Reel

**Reel**:
A 30–90 second highlight video built from the clips of a time period, an album or favorites, joined with hard cuts and ending in an end fade.
_Avoid_: Movie, montage, slideshow

**Clip**:
A piece of motion from the library that can go into a reel: a video, or the motion part of a Live Photo.
_Avoid_: Video (when Live Photos are included), footage

**Estimated length**:
A live clip's `duration` when it is the fixed guess of about 3 seconds rather than its motion's measured length, flagged by `durationEstimated: true`. Search always gives the estimate, so it never loads every motion; metadata measures it.
_Avoid_: Approximate duration, default length

**Segment**:
The stretch of a clip, from a start time to an end time, that plays in the reel.
_Avoid_: Cut, trim, excerpt

**Reel plan**:
The agent's description of a reel for a draft: title, canvas, quality and the clips in playing order, each optionally with its capture date and the segment to keep. The draft chooses the other segments.
_Avoid_: Plan (on its own, where the collage's layout plan could be meant)

**Edit file**:
The record of a reel's clips in playing order with each one's segment and date label, if any, plus the canvas, quality and title, from which the final reel is rendered.
_Avoid_: Timeline, edit list

**Date label**:
The short label showing a clip's date, or its month, briefly over that clip when the date moves on in a date-ordered reel that covers more than one day. The draft chooses it from the clips' capture dates; the agent never writes it.
_Avoid_: Date stamp, caption, timestamp

**End fade**:
The fade to black that ends every reel, over the last clip's final second (or final third, if that clip is under 3 s). It lies inside the last segment, so it adds no time, and it darkens the whole frame, lettering included, while the clip's sound fades out over the same span.
_Avoid_: Fade-out (on its own, where a title's or date label's fade could be meant), outro

**Storyboard**:
A single low-resolution image of a reel draft with one row per clip, showing the first, middle and last frame of its segment, its time range and any date label.
_Avoid_: Contact sheet

**Preview MP4**:
The small, low-resolution video a reel draft writes for the user to watch before the final render. Not a preview in the shared sense.
_Avoid_: Preview (on its own)
