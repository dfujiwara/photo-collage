# Date labels in reels

**Decision record** / A brief label when the date moves on, chosen by the draft from capture dates the agent copies

Spec: [#53 Date labels in reels: mark when the date moves on](https://github.com/dfujiwara/photo-collage/issues/53). Builds on ADRs 0003 and 0004.

*Amended (#75): compose-reel no longer reads version 1 edit files. Edit files are working files, removed with the rest of the working folder at the end of every run, so none outlive the compose-reel that wrote them; reading old ones kept a code path for files that don't exist.*

## 01 Context

A reel that covers many days (a trip, winter break, a season, a year) shows its dates once, in the opening title's date-range subtitle, which is gone by 2.75 s. After that nothing tells the viewer when each clip was shot, and the sense of time passing that chronological flow order is meant to give is lost.

A date on every clip would be noisy. Clips play for about 2–5 s each with hard cuts, so a stamp would change constantly, repeat the same date many times in a row and sit over the video the whole time.

## 02 Decision

Reels that play in date order across more than one day get a **date label**: a small, short-lived label in the lower-left corner over a clip where the date moves on, like a chapter marker ("Dec 24", or "March" in a year reel).

**The agent supplies dates; the draft chooses labels.** This follows ADR 0003's split, where the agent picks the clips and the tool picks the seconds.

- **Reel plan.** Each clip may carry an optional `date`, copied verbatim from `photos search`: the plain `YYYY-MM-DD` it prints, read as that calendar day in the request's time zone, or a full ISO 8601 date-time with an offset. A `date` in any other form is a usage error (exit 2), so a copying mistake is caught rather than quietly dropping the labels. A plan with no dates drafts as before.
- **When labels apply.** Only when every played clip has a date, the dates never go back in flow order, and they cover more than one local calendar day. Otherwise the draft adds none, and reports nothing. A single-event reel ordered for the story, or a one-day reel, gets no labels without a separate flag.
- **Unit.** The span from the first to the last played clip sets it: labels are by day for spans up to 31 days and by month for anything longer, with the year added when the span crosses New Year. They are formatted with locale-aware templates in the request's locale and time zone, which default to the Mac's, so they match the user's language ("Dec 24", "24 Dec", "12月24日").
- **Which clips.** Walking the played clips in order, a clip gets a label when it isn't the opening clip (the subtitle already gives the range), its date in the unit differs from the last label shown (or the opening clip's, when none has), and at least 8 s of reel have passed between clip starts since the last label started (or the reel did). A clip held back by the gap doesn't carry over: the next one that passes shows its own date, so a label never shows a date that's already over. Labels are chosen from the segments actually played, after `no_room` drops and after any clip the preview MP4 couldn't render.
- **Edit file and manifest.** The edit file goes to version 2. Each clip may carry an optional `label`, the exact text to draw; the final render draws it as written and never re-derives it, so the final shows what the draft showed. A version 1 edit file still renders, with no labels (no longer read since #75; see the note above). The manifest records each played clip's label beside the title it already records.
- **A second overlay.** Each clip now carries its own overlay: the title over the opening clip, a date label over a labelled clip. The label is set in the subtitle's font and light grey, a third the subtitle's size, with the title's soft shadow and no band, in the lower-left corner below the title's place. It fades in over 0.25 s, holds, and is gone by 1.75 s, shrinking in proportion over a shorter segment so it never runs into the next clip. It is sized from the frame it is drawn on, so the preview MP4 shows it too.
- **The storyboard** shows a labelled row's label text beside its number and time range, on the same line, or on the line under them when it doesn't fit, so the agent can check labels without the preview MP4.
- **Opting out.** A user who wants no dates asks for none, and the agent leaves `date` out of the plan.

The thresholds (31 days, 8 s, 1.75 s, the size) are starting values. The size is very small: 1.08% of the short edge, an 11.7 pt font at 1080 with capitals about 8 px tall, and is to be checked on real multi-day and year reels before it is called settled.

**Checked on a real year reel (December 2026, [#59](https://github.com/dfujiwara/photo-collage/issues/59)).** A 45 s portrait reel of 14 clips from one year was watched and found to work, so the starting values stay. It got three month labels (February, May, September). Two things to look at first if the labels feel too sparse or too brief:

- With clips of about 3 s, the 8 s gap holds back most months in a year reel. Seven months went unlabelled, and December missed by about 0.1 s. A shorter gap for month labels would show more of them.
- Over a Live Photo segment under 2 s, a label shrinks in proportion and is on screen for less than 1.75 s.

A multi-day reel, such as a trip, hasn't been checked on its own yet.

## 03 Privacy boundary

Date labels keep the boundary of ADRs 0003 and 0004. Their text is only a date or a month, formatted by `compose-reel` from the capture dates `photos search` already prints. The agent copies those dates and never writes label text, so a label can't carry a place, a name or anything read from the clips. The agent sees labels only on the storyboard, which it already views; the preview MP4 and the final reel stay file paths only.

## 04 Consequences

- Like the reel title, labels don't avoid faces. That is deliberate: a label is small, in a corner and gone within 1.75 s, so briefly covering part of a face is accepted rather than moving the label from clip to clip.
- A plan's dates now matter: an agent that reorders clips for the story gets no labels, and one that edits or drops a date can lose them. The skill tells the agent to copy dates exactly.
- Edit files written by this version can't be rendered by an older `compose-reel`, which reads only version 1.
- The label's look, position and gap are fixed; there is no setting for them.

## 05 Options considered

| Option | Outcome |
|---|---|
| A label only when the date moves on, chosen by the draft from copied dates | **Chosen.** Gives time context without noise; the rules live in one tested place and the text can only be a date. |
| A date stamp on every clip | Rejected. Changes at nearly every cut, repeats the same date, and sits over the video the whole time. |
| An agent-written label per clip | Rejected. Puts free text the agent wrote over the reel, which could carry private details, and leaves the spacing and unit rules to be applied by hand. |
| An on/off flag | Rejected. Leaving dates out of the plan already turns labels off, and the rules already skip reels where they don't fit; a flag would be a second switch that could disagree. |
