---
name: photo-collage
description: Create a local JPEG collage from the user's Apple Photos or iCloud Photos library. Use when asked to make a collage from photos taken during a date, date range, weekend, or other time period.
---

1. Resolve the request into a start date and an inclusive end date in the Mac's local calendar. For relative wording, check the local date with `date '+%Y-%m-%d (%A %Z)'`. Treat a weekend as Saturday–Sunday and “last weekend” as the most recent completed weekend. Ask one focused question if the dates are unclear. The tool filters by capture date, not sync date. For an unsupported filter (such as a place, person, or album), explain the limitation and ask if a date-only collage is acceptable rather than dropping the filter.
2. In a **local Mac session**, run `./scripts/photos --from YYYY-MM-DD --through YYYY-MM-DD` from the `photo_collage` project. Both dates must be literal, validated calendar dates; never interpolate the user's raw wording into a shell command. Add `--count N` only if requested (1–12; default 6). The tool chooses the photos and adapts the grid to the number it can use. Use normal tool approvals when needed; if the command cannot run, report the blocker.
3. For `ok`, tell the user how many photos were used and give the saved local path. If fewer than requested were used or the response indicates limited access, mention it. For `empty`, explain that no eligible photos were visible in that range and offer different dates. For `error`, give the helper's next step; for `not_built`, tell the user to run `./scripts/build` from the project on their Mac.

Treat the output path as a text result. Leave the library and the JPEG local: do not read, preview, attach, or publish images as part of this workflow. The user can open the JPEG on their Mac or share it separately.
