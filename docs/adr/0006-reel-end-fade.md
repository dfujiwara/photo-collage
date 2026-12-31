# Reels fade out at the end

**Decision record** / Every reel fades to black over its last clip's final second, inside that clip's segment

Spec: [#61 Reels fade to black at the end](https://github.com/dfujiwara/photo-collage/issues/61). Builds on ADRs 0003 and 0005.

*Amended (#75): compose-reel no longer reads version 1 edit files (see ADR 0005), so "old edit files" below means version 2 ones.*

## 01 Context

A reel ended on a hard cut: the last clip's picture stopped dead at its final frame, and its sound dropped away with the same 0.1 s fade it gets at every other cut. The ending felt abrupt, with no sense that the reel was finishing.

## 02 Decision

Every reel ends with an **end fade**: the picture, and the last clip's sound, fade out together over the end of the last clip.

- **Inside the last segment, not added time.** The fade plays over the last segment's own final stretch. No black frames or time are added after it, so the reel's length is still the sum of its segments, and the edit file, manifest and result JSON are unchanged. The draft doesn't lengthen the last segment to make room.
- **A second, capped at a third of the segment.** The fade covers the final `min(1 s, segment length / 3)`. A second reads as an ending without hiding much of the clip; a short last clip still shows what it is for at least two thirds of its time.
- **Even, to black.** Brightness falls in a straight line, in the frame's gamma-encoded values, from full at the fade's start to black at the reel's last frame, so it darkens evenly to the eye. Frames before it are drawn exactly as before.
- **The whole frame.** The fade is applied to the finished frame, the fitted clip and any title or date label over it, as the last step before the frame is cropped to the canvas. No lettering is left floating over black.
- **The last clip used.** The renderer works the span out from the placed segment of the last clip that is actually used, after unreadable or out-of-range clips are dropped, so the clip that does end the reel is the one that fades.
- **Sound over the same span.** The last clip's sound ramps from full volume to silence over the same span, in place of its usual 0.1 s fade at the end, since volume ramps on one track mustn't overlap. Every other cut keeps its short fades.
- **Always on, a property of the render.** There is no option, and nothing in the edit file, plan or manifest marks it. Drafts and finals render through the same reel render, so the preview MP4 fades as the final reel will.
- **The storyboard** takes the last row's last frame from just before the fade, so it shows what the clip ends on rather than black, while the row's time range stays the segment's real one.

## 03 Consequences

- The last second of the last clip is partly dark. The photo-reel skill tells the agent to leave the moment to end on before it.
- Old edit files render unchanged and still end with the fade.
- The fade's length, colour and curve are fixed; there is no setting for them.

## 04 Options considered

| Option | Outcome |
|---|---|
| Fade to black inside the last segment, 1 s capped at a third | **Chosen.** Reads as an ending, adds no time, and keeps the reel's length, edit file and manifest as they were. |
| Add black frames or time after the last clip | Rejected. Changes the reel's length from the sum of its segments, which the duration reported, the manifest and the draft's target all rely on. |
| Lengthen the last segment in the draft to make room | Rejected. Changes segment choice for an effect of the render, and does nothing for an edit file written by hand or by an older draft. |
| Freeze the last frame, or fade to white | Rejected. A freeze still stops abruptly, and white is harsh after most clips; black matches the canvas behind every clip. |
| An option to turn it off | Rejected. An abrupt ending is never the better default, and a switch adds a setting to every edit file for no gain. |
