# Architecture

The current shape of the system, as a map. Update it when a tool, a hand-off file or a cross-cutting rule changes, not for new behaviour inside an existing tool: that goes in an [ADR](adr/) or the [glossary](../GLOSSARY.md).

## In one screen

An AI coding agent, following a skill, turns a plain-language request ("a collage of last weekend") into a collage or a reel. It reads the Photos library only through `photos`, a PhotoKit command line packaged as a Mac app. It judges the story from small previews and drafts, writes a plan, and hands the heavy work to two local renderers, `compose-collage` and `compose-reel`, which read only the files they are given. Originals and final outputs stay on the Mac as file paths; the library is never changed.

```
            request
   You ───────────────▶ Agent + skill (.agents/skills/*/SKILL.md)
                          │            ▲
             commands     │            │  JSON, previews, drafts (the only images the model sees)
                          ▼            │
              ┌──────────────────────────────────────────────┐
              │ scripts/photos ─▶ Photo Collage.app (photos)  │──▶ PhotoKit ──▶ Photos library / iCloud
              │   search · thumbnails · albums · metadata     │                  (read-only)
              │   export · export-clips · fingerprint         │
              └──────────────────────────────────────────────┘
                          │ previews, exported originals / clips (files on disk)
                          ▼
              compose-collage  --draft ─▶ draft.jpg + layout file   ── final ─▶ collage.jpg/.pdf + manifest
              compose-reel     --draft ─▶ edit file + storyboard + preview MP4 ── final ─▶ reel.mp4 + manifest
```

Every run follows the same loop: **search → preview → choose → plan → draft → (agent reviews) → final**. The final is drawn exactly from the chosen draft's record, so nothing is re-decided at full resolution.

## Hand-off files

Each step leaves a file the next one reads. The last column is the privacy boundary.

**Collage**

| File | Written by | Read by | Model sees it? |
|---|---|---|---|
| Search results (JSON on stdout) | `photos search` | agent | yes (text) |
| Previews (512 px) + preview list | `photos thumbnails` | agent, `compose-collage --draft` | yes |
| Layout plan (`plan.json`) | agent | `compose-collage --draft` | it wrote it |
| Draft (`draft.jpg`) + layout file (`draft.jpg.layout.json`) | `compose-collage --draft` | agent (draft); final render (layout file) | draft: yes |
| Exported originals + export list | `photos export` | `compose-collage` (final) | **no**, paths only |
| Collage (`.jpg` / `.pdf`) + manifest | `compose-collage --layout-from` | you | **no** |

**Reel: how it differs.** Clips are exported (`photos export-clips`, with the user's Photos edits applied, [ADR 0004](adr/0004-reel-edited-versions.md)) *before* the draft, because the draft must look at real motion to pick segments. The agent writes a **reel plan**; `compose-reel --draft` chooses segments and date labels and writes an **edit file**, a **storyboard** (what the agent views) and a **preview MP4** (what you watch). The final `compose-reel --edit-from` renders `reel.mp4` and a manifest. The agent never sees clips, the preview MP4 or the reel.

## The parts

**Agent skills**: `.agents/skills/photo-collage/SKILL.md`, `.agents/skills/photo-reel/SKILL.md` (symlinked into `.claude/skills/`). The workflow, step by step, and the privacy boundary the agent must tell the user. All judgement (which photos, which featured, the title, clip order) lives here; the tools make none of it.

**`photos`** (`Sources/PhotosTool/`, request types in `CollageCore`). The only code that touches PhotoKit. `scripts/build` puts it inside `Photo Collage.app` (`macOS/Info.plist`) so macOS can tie Photos consent to an app; `scripts/photos` launches the app with `open` and relays stdout, stderr and the exit status. Reads only: search, previews, albums, metadata, export of originals or clips, and a library fingerprint. iCloud downloads go through `Watchdog`, so a stalled one fails instead of hanging.

**`compose-collage`** (`Sources/ComposeCollage/main.swift`, logic in `CollageCore`). Two modes: `--draft` arranges the plan's photos from previews and records every placement in a layout file; the final mode (`--layout-from`) redraws that layout at print resolution from the originals, as JPEG or PDF. It can also re-render from a manifest. Runs directly, not in the app, because it never opens the library.

**`compose-reel`** (`Sources/ComposeReel/main.swift`, logic in `CollageCore`). `--draft` scores frames to choose each clip's segment, picks date labels, fits clips to the canvas, and writes the edit file, storyboard and preview MP4. The final mode (`--edit-from`) renders the edit file at full quality with the title, date labels and end fade.

**`CollageCore`** (`Sources/CollageCore/`). One library shared by all three tools, so the command lines stay thin and the logic is testable (`Tests/CollageCoreTests/`).

| Group | What it does | Start with |
|---|---|---|
| Command lines | Parse each tool's arguments into a request, read `--inputs` lists, run the compose tools | `Invocation.swift`, `Compose.swift`, `ComposeReel.swift`, `InputList.swift`, `ToolRunner.swift` |
| Library access | Requests and results for the `photos` commands | `Search.swift`, `Thumbnails.swift`, `Export.swift`, `ClipExport.swift`, `Metadata.swift` |
| Collage layout | Arrange photos, score candidate layouts, protect faces and pets | `CollageLayout.swift` (then `FeaturedCluster.swift`, `LayoutRing.swift`, `LayoutScatter.swift`), `LayoutScore.swift`, `SubjectDetection.swift`, `TurnedFrame.swift` |
| Collage files | Plan in, layout file and manifest out | `LayoutPlan.swift`, `RecordedLayout.swift`, `CollageManifest.swift` |
| Collage render | Draw the page as JPEG or PDF | `CollageRender.swift`, `TitleLettering.swift`, `TitleLines.swift` |
| Reel draft | Choose segments and date labels, write the storyboard | `ReelDraft.swift`, `ReelSegmentChoice.swift`, `SegmentScoring.swift`, `ReelDateLabelChoice.swift`, `ReelStoryboard.swift` |
| Reel render | Edit file in, video out, with lettering | `ReelEdit.swift`, `ReelRender.swift`, `ReelLettering.swift` |
| Shared | JSON output, failures and exit statuses, timeouts, fingerprint | `JSONOutput.swift`, `PhotosFailure.swift`, `PhotoResult.swift`, `Watchdog.swift`, `LibraryFingerprint.swift` |

## Platform, build and tests

- **Apple frameworks only, no third-party packages.** macOS 13+, Swift 5.10+. PhotoKit (`Photos`) is imported only in `PhotosTool`; the collage draws with Core Graphics, ImageIO and CoreText; the reel uses AVFoundation and Core Image; Vision finds faces and pets and scores frames.
- **Build.** `scripts/build` puts `photos` inside `.build/Photo Collage.app`, ad-hoc signed so macOS can grant it Photos access, and copies `compose-collage` and `compose-reel` to `.build/`. The `scripts/*` wrappers are the only entry points the agent uses; each says "not built" if its binary is missing.
- **Tests.** One target, `Tests/CollageCoreTests/`, covers `CollageCore`, which never imports PhotoKit. Reel tests generate their own clips (`SyntheticClips.swift`); `PhotosScriptTests` runs `scripts/photos` against a stand-in app through `PHOTO_COLLAGE_APP`. No test touches the real Photos library.

## Rules that hold everywhere

- **The library is read-only.** No code calls PhotoKit's change APIs (`performChanges`); exports never overwrite a file (`ExportNaming` in `Export.swift`). `scripts/verify-library-unchanged` compares fingerprints taken before and after a run.
- **Only previews and drafts reach the model.** The renderers read only the files they are given; the skills treat originals, clips and final outputs as paths. Titles come from dates and general themes; date labels are written by `compose-reel` from capture dates, never by the agent ([ADR 0005](adr/0005-reel-date-labels.md)).
- **The final follows the draft.** A final render reads the draft's layout file or edit file, never the plan, so what the agent approved is what gets drawn ([ADR 0002](adr/0002-collage-layout.md)).
- **Same inputs, same output.** A collage draft is fixed by its plan and `--seed`: the agent renders seeds 1–3 as real alternatives and picks one, and the final, or a later re-render from its manifest, reproduces that choice exactly. A reel's edit file plays the same part.
- **One working folder per run** (`~/Pictures/Collages/…`, `~/Movies/Reels/…`), cleaned at the end down to the output and its manifest. Owned by the skills.
- **Machine-readable output.** Every tool prints JSON on stdout (sorted keys, `JSONOutput.swift`) and, on failure, an actionable message on stderr with a fixed exit status: 1 failed, 2 invalid input, 3 no Photos access, 4 partial success (`PhotosFailure.swift`).
- **Local only.** The tools need the Mac's own Photos library and screen session; a cloud agent can't run them.

## Further reading

- Why it is built this way: [ADR 0001](adr/0001-apple-photos-codex.md) (overall approach), [0002](adr/0002-collage-layout.md) (collage layout and drafts), [0003](adr/0003-reel-second-product.md) (the reel), [0004](adr/0004-reel-edited-versions.md) (edited versions), [0005](adr/0005-reel-date-labels.md) (date labels).
- How changes are checked: [`VERIFICATION.md`](VERIFICATION.md).
- Terms: [`GLOSSARY.md`](../GLOSSARY.md).
- Workflows: the two `SKILL.md` files above.
- Setup, privacy summary and tests: [`README.md`](../README.md).
