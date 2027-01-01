# Verification

How work by coding agents on this repo is checked, as a companion to the [architecture document](ARCHITECTURE.md). Update it when a check, a script, a test group or a workflow skill changes, or when a rule in the architecture document's ["Rules that hold everywhere"](ARCHITECTURE.md#rules-that-hold-everywhere) changes ("Rules the tests guard" mirrors it). Not for a new test inside an existing group.

## In one screen

Most changes are made by coding agents. A change takes this path:

```
issue labelled ready-for-agent ──▶ implement, test-first with /tdd
                                        │
                                        ▼
                    scripts/lint + swift test + scripts/build
                                        │
                                        ▼
                     /code-review (two axes: standards and spec)
                                        │
                                        ▼
                     PR whose description states the evidence
                                        │
                                        ▼
          (when needed) a real run on the owner's Mac, screen unlocked
                                        │
                                        ▼
                                      merge
```

**Nothing runs automatically.** There is no CI and no pre-commit hook. Every check below runs only when someone runs it, so an agent that skips one has skipped it: nothing else will catch it.

The test suite never touches the real Photos library. Reel tests generate their own clips (`SyntheticClips.swift`) and `PhotosScriptTests` runs `scripts/photos` against a stand-in app. That keeps the tests safe to run anywhere, and it means they can't prove anything about PhotoKit, iCloud downloads or the real library.

## The checks

| Check | What it guards | How | Where | When it runs | Who acts on a failure |
|---|---|---|---|---|---|
| Lint | Swift formatting and `swift format`'s lint rules, set in `.swift-format` | `scripts/lint`: exits 1 on any finding. `scripts/format` fixes what can be fixed automatically | `.swift-format`, `scripts/lint`, `scripts/format` | Someone runs it | The agent making the change |
| Test suite | `CollageCore`: layout, rendering, manifests, layout files, edit files, command lines, exit statuses | `swift test` (Swift Testing, one target) | `Tests/CollageCoreTests/` | Someone runs it | The agent making the change |
| Build | The three tools compile; `photos` is packaged and signed as `Photo Collage.app` | `scripts/build` | `scripts/build`, `macOS/Info.plist` | Someone runs it | The agent making the change |
| `PhotosScriptTests` | `scripts/photos` launches the app and relays stdout, stderr and the exit status | Part of `swift test`, against a stand-in app through `PHOTO_COLLAGE_APP` | `PhotosScriptTests` and `VerifyLibraryUnchangedTests` in `Tests/CollageCoreTests/PhotosScriptTests.swift` | With the test suite | The agent; rerun once if the launch fails ("Could not start Photo Collage") |
| Library fingerprint | A real run left the Photos library as it was | `scripts/verify-library-unchanged save FILE`, then `check FILE`: exits 0 unchanged, 1 changed, 2 invalid command line | `scripts/verify-library-unchanged` | Someone runs it on the Mac, around a real run | The owner |
| `/code-review` | The change follows the repo's standards and matches its issue or spec | Two reviews in parallel: Standards and Spec | User-level skill, not in the repo | The agent runs it before the PR | The agent making the change |
| `/triage` reproduce step | A bug is real, and the brief is sound, before an issue is labelled `ready-for-agent` | Reproduces the bug or checks the PR before labelling | User-level skill; labels in [`docs/agents/triage-labels.md`](agents/triage-labels.md) | Someone runs it on an issue | Whoever triages |
| Docs kept current | The architecture document, ADRs and glossary match the code | Each document's own update trigger, applied by hand | [`ARCHITECTURE.md`](ARCHITECTURE.md), [`docs/adr/`](adr/), [`GLOSSARY.md`](../GLOSSARY.md) | By hand, when a document's update trigger applies | The agent making the change; the reviewer |
| PR evidence | The reader can see what was checked and what wasn't | The PR description states the evidence (see [Definition of done](#definition-of-done)) | The pull request | Every PR | The reviewer |

## The tests by group

All tests are in `Tests/CollageCoreTests/`. Run the group for the area you're changing often, and the full suite before the PR.

| Group | What it guards | Start with |
|---|---|---|
| Collage layout | Where each photo goes for a layout plan and seed: featured photos, the ring and the scatter, scoring candidate layouts, keeping faces and pets in view | `CollageLayoutTests`, `LayoutScoreTests`, `SubjectDetectionTests` |
| Collage render and PDF | The JPEG and PDF pages: sizes, print resolution, title lettering, no source metadata in the PDF | `CollageRenderTests`, `CollagePDFTests`, `TitleLinesTests` |
| Manifests and re-rendering | `compose-collage` from layout plan to draft, layout file, final and manifest; a re-render from a manifest gives the same collage | `ComposeTests`, `CollageManifestTests` |
| Reel draft and segment scoring | Choosing segments and date labels, the edit file, the preview MP4 and the storyboard | `ReelDraftTests`, `SegmentScoringTests` |
| Reel render | `compose-reel` from edit file to video: order, sound, fades, lettering, cropping, HDR, the manifest | `ComposeReelTests` |
| Command lines and exit statuses | Each `photos` command's arguments, help and version; the message and exit status for each kind of failure | `CommandLineTests`, `PhotosFailureTests` |
| Library-access requests | What each `photos` command asks for and prints: search, albums, previews, exports, clips, metadata, and export file names | `SearchTests`, `ThumbnailsTests`, `ExportTests` |
| Scripts against a stand-in app | `scripts/photos` and `scripts/verify-library-unchanged` relay output and exit statuses, run against a stand-in for the app | `PhotosScriptTests`, `VerifyLibraryUnchangedTests` |
| Watchdog and fingerprint | Stuck iCloud downloads time out; the library fingerprint changes with any edit | `WatchdogTests`, `LibraryFingerprintTests` |

## Rules the tests guard

The [architecture document](ARCHITECTURE.md)'s "Rules that hold everywhere", with the tests that fail if a change breaks one. A failing test here means a promise is broken, not just an implementation detail.

| Rule | Tests that catch a break |
|---|---|
| The library is read-only | Exports never overwrite: `ExportTests.sharedFileNamesGetDistinctNumberedNames`, `ClipExportTests.sharedClipNamesGetNumberedNames`. That the library stays unchanged: nothing automatic; see [Not verified](#not-verified). The fingerprint tests (`LibraryFingerprintTests.anyEditChangesTheDigest`, `VerifyLibraryUnchangedTests.aChangedLibraryFailsAndShowsTheDifference`) only prove the checking tool works |
| Only previews and drafts reach the model | Nothing automatic; see [Not verified](#not-verified). The date labels coming from capture dates: `ReelDraftTests.aMultiDayPlanInDateOrderLabelsTheClipsWhereTheDateMovesOnButNeverTheOpeningClip` |
| The final follows the draft | `ComposeTests.theFinalFromADraftsLayoutFilePlacesEveryPhotoExactlyAsTheDraftDid`, `ComposeTests.aLayoutFileWhosePhotosDoNotMatchTheInputsIsAUsageError`, `ReelDraftTests.theFinalReelRenderedFromTheDraftsEditFilePlaysItsSegmentsExactly` |
| Same inputs, same output | `ComposeTests.theSeedIsRecordedInTheManifestAndReRenderingReproducesTheCollage`, `ComposeTests.aPDFFromTheManifestReusesTheRecordedPlacementsWithoutDetection`, `CollageManifestTests.writingAndReadingBackReproducesThePlan` |
| One working folder per run | Nothing automatic; see [Not verified](#not-verified) |
| Machine-readable output | One test per exit status: `PhotosFailureTests.otherFailuresExitWithOne`, `PhotosFailureTests.usageErrorsExitWithTwo`, `PhotosFailureTests.deniedAccessPointsToSystemSettings`, `PhotosFailureTests.partialExportsExitWithFourAndPointToTheJSON`, `ClipExportTests.someClipsFailingExitsWithFourAndCountsClips`. Partial success in the compose tools: `ComposeTests.skippedPhotosExitWithFourAfterWritingTheCollage`, `ComposeReelTests.unreadableClipsAndSegmentsPastTheirClipAreLeftOutAndExitWithFour`. Sorted keys: `ExportTests.jsonMapsEveryIDToAFileOrAReasonInRequestOrder`. Relayed by the wrapper: `PhotosScriptTests.keepsTheToolsExitStatusAndMessage` |
| Local only | Nothing automatic; see [Not verified](#not-verified) |

## Workflow skills

These skills are used on this repo but live in the owner's `~/.claude/skills/`, **not in the repo**. A contributor without them won't have the commands.

| Skill | Its part in verification |
|---|---|
| `/to-spec` | Turns a discussion into a spec issue with user stories, decisions and testing decisions |
| `/to-tickets` | Splits a spec into issues, each with acceptance criteria |
| `/triage` | Reproduces a bug, or checks a PR, before labelling an issue `ready-for-agent` |
| `/implement` | Implements one issue |
| `/implement-spec` | Implements a spec's issues on an integration branch, one worktree each |
| `/tdd` | Red-green at seams agreed before coding |
| `/code-review` | Reviews the change on two axes: Standards and Spec. The repo has no coding-standards file (`CODING_STANDARDS.md` or `CONTRIBUTING.md`), so Standards falls back to its general code-smell checklist |
| `/retro` | After a session, suggests automated checks or standards to add |

## What needs a human run

Tests can't check these, so a change that touches them isn't verified until the owner runs it on the Mac:

- the `photos` tool (`Sources/PhotosTool/`), or anything else that uses PhotoKit;
- iCloud downloads and the `Watchdog` around them;
- how a collage or reel looks.

The Mac's screen must be unlocked: the `photos` tool hangs while it is locked. Build with `scripts/build` as in the README's [Setup](../README.md#setup). Then, as in its [Usage](../README.md#usage), save a fingerprint with `scripts/verify-library-unchanged save`, try `scripts/photos search`, ask the agent for a real collage or reel, and run `scripts/verify-library-unchanged check` against the saved fingerprint.

An agent that can't do this run says so in the PR and asks the owner, instead of calling the change verified.

## Definition of done

Before opening a PR:

1. `scripts/lint` passes. Run `scripts/format` first. Silence a rule only where it is wrong about the code, with a `// swift-format-ignore: RuleName` comment and the reason.
2. `swift test` passes. If `PhotosScriptTests` fails with "Could not start Photo Collage", rerun it once before treating it as a regression.
3. `scripts/build` succeeds.
4. A behaviour change comes with a test at a seam agreed before coding.
5. The [architecture document](ARCHITECTURE.md), an [ADR](adr/) or the [glossary](../GLOSSARY.md) is updated when its own update trigger applies.
6. The PR description states the evidence:
   - the test count ("All N tests pass", with the number `swift test` reports);
   - the build result (for example, `--version` after `scripts/build`);
   - for a pure refactor, any mechanical no-behaviour-change check and its result (for example, comparing the old and new files' lines as sorted sets);
   - any human run still needed, and why.

## Not verified

Known gaps, documented only:

- **No CI.** No check runs on a push or a PR.
- **No pre-commit hook.**
- **No coding-standards file.** `scripts/lint` covers formatting and a fixed set of Swift rules only; beyond that `/code-review`'s Standards axis uses its general checklist.
- **No evals for the skills.** Changes to the photo-collage and photo-reel `SKILL.md` files are checked only by reading them.
- **No automatic check against PhotoKit's change APIs.** Nothing searches for `performChanges`; the library stays read-only by care, and `scripts/verify-library-unchanged` checks it only when someone runs it.
- **No automatic check on the privacy boundary.** That only previews and drafts reach the model is held by the skills' wording alone.
- **No check on the working folder.** That each run uses one folder and cleans it down to the output and its manifest is held by the skills alone.
- **No check that a run is local.** It is a fact about where the tools can run, not something code checks. Nothing stops a cloud agent from trying the tools; it simply has no Photos library or screen session.
- **A flaky stand-in-app launch.** `PhotosScriptTests` sometimes fails to start its stand-in app.
