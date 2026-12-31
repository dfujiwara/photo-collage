# Photo Collage

Turn a stretch of time in your Apple Photos library into something to keep or share:

- a **collage**: one high-resolution JPEG (and, if you want, a printable PDF) laying out 1–20 photos on a paper background, with a few featured photos, a ring of tilted prints and a title card. The layout works to keep detected faces, cats and dogs whole and uncovered, and to leave at least 60% of every photo showing. Each of its three drafts is the best of several tries;
- a **reel**: a 30–90 second highlight video of the period's videos and Live Photos, joined with hard cuts. When the clips run in date order over more than one day, small date labels mark where the date moves on: a day such as "Dec 24", or a month such as "March" when the clips span more than 31 days.

You ask an AI coding agent in plain language, for example *"make a collage of last weekend"* or *"a 45-second reel of our December, portrait"*. The agent finds candidates, judges the story from small previews and writes a plan. Local Swift tools then do the geometry, timing and rendering. Nothing in the Photos library is ever changed.

## How it works

```
You ──▶ agent (skill) ──▶ scripts/photos ──▶ PhotoKit ──▶ Photos library / iCloud
                 │
                 ├─ views 512 px previews and low-res drafts, writes a plan
                 ▼
        scripts/compose-collage ──▶ collage.jpg / collage.pdf + manifest
        scripts/compose-reel    ──▶ reel.mp4 + manifest
```

| Tool | What it does |
|---|---|
| `photos` | A thin PhotoKit command line wrapped in a small Mac app (`Photo Collage.app`), so macOS can grant it Photos access. It searches, lists albums, writes previews, exports originals or clips and fingerprints the library. Every command prints JSON. |
| `compose-collage` | Renders a collage from a layout plan: first cheap drafts from the previews, then the final 300 dpi collage drawn exactly like the chosen draft. It reads only the files you give it. |
| `compose-reel` | Picks each clip's segment, fits the clips to the canvas, and renders a draft (a storyboard plus a preview MP4) and then the final reel. It reads only the files you give it. |

The agent workflows are in [`.agents/skills/photo-collage/SKILL.md`](.agents/skills/photo-collage/SKILL.md) and [`.agents/skills/photo-reel/SKILL.md`](.agents/skills/photo-reel/SKILL.md). They are symlinked into `.claude/skills/` for Claude Code.

## Privacy

- **Only previews and drafts reach the AI service.** The agent sees 512 px previews (for a reel, one frame per clip) and low-resolution drafts or storyboards. These leave your Mac when the agent views them: running the tools locally doesn't make the AI local.
- **Originals and the final outputs never reach the model.** The agent handles exported originals, clips, the final collage or reel, and their manifests only as file paths. You open the result yourself.
- **Titles carry no private details.** They are written from dates and general themes, never from names, places or text read from photos. A reel's date labels hold only a date or month, taken from capture dates (see [ADR 0005](docs/adr/0005-reel-date-labels.md)).
- **The library is read-only.** Exports never overwrite files. `scripts/verify-library-unchanged` can prove that a run left the library as it was.
- Working files go in one folder per run (`~/Pictures/Collages/…` or `~/Movies/Reels/…`). The agent deletes them at the end and keeps only the output and its manifest.

## Requirements

- macOS 13 or later, run in a local session (the tools need the Mac's own Photos library, so a cloud session won't work)
- Xcode with Swift 5.10 or later
- An agent that can run local shell commands and load skills, such as Claude Code or Codex

## Setup

```sh
./scripts/build
```

This builds the three tools. It packages `photos` as an ad-hoc-signed `.build/Photo Collage.app` and copies the two renderers to `.build/`. The first command that reads the library asks for Photos access, which you grant to **Photo Collage**.

If `xcode-select` points at the Command Line Tools rather than Xcode, the build fails with "Unknown error parsing property list". Point it at Xcode for the build:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/build
```

## Usage

Open the project in your agent and ask for a collage or a reel:

> Make a printable collage of my favorites from 2026.
>
> A one-minute landscape reel of October 10–11, 2026.

Supported filters are date ranges (a day, a weekend, a range, a year), favorites and albums. Places, people and keywords are not supported; the agent says so instead of quietly dropping the filter.

You can also run the tools by hand. Each one prints its full usage:

```sh
./scripts/photos --help
./scripts/compose-collage --help
./scripts/compose-reel --help
```

```sh
./scripts/photos search --year 2026 --favorites --limit 40
./scripts/photos thumbnails --ids ID1,ID2 --size 512 --output /tmp/previews
```

All three tools use the same exit statuses: `0` success, `1` failed, `2` invalid command line or plan, `3` no Photos access, `4` some items failed (the JSON gives each one's reason).

To check that a run changed nothing:

```sh
./scripts/verify-library-unchanged save /tmp/before.json
# … make a collage or reel …
./scripts/verify-library-unchanged check /tmp/before.json
```

## Development

```
Sources/CollageCore/      shared library: search, export, layout, rendering, reel editing
Sources/PhotosTool/       the photos command
Sources/ComposeCollage/   the compose-collage command
Sources/ComposeReel/      the compose-reel command
Tests/CollageCoreTests/   Swift Testing suites
macOS/Info.plist          the Photo Collage.app bundle
scripts/                  build script and wrappers
```

Run the tests (pass `DEVELOPER_DIR` as above if needed):

```sh
swift test
```

The suite runs in parallel. `PhotosScriptTests` starts a stand-in app through `scripts/photos` and can occasionally fail with "Could not start Photo Collage"; rerun before suspecting a change.

Domain terms (preview, draft, layout plan, featured photo, segment, edit file and so on) are defined in [`GLOSSARY.md`](GLOSSARY.md). Design decisions are recorded in [`docs/adr/`](docs/adr/):

1. [Apple Photos × Codex](docs/adr/0001-apple-photos-codex.md): the overall architecture
2. [Collage layout](docs/adr/0002-collage-layout.md): the featured photos, the ring of prints and the draft-then-final workflow, amended for the featured photos' share of the page, the 60% visible share, pets and best-of-several drafts
3. [Reel as a second product](docs/adr/0003-reel-second-product.md)
4. [Reel uses edited versions](docs/adr/0004-reel-edited-versions.md)
5. [Date labels in reels](docs/adr/0005-reel-date-labels.md)

Issues are tracked in [GitHub Issues](https://github.com/dfujiwara/photo-collage/issues).

## License

[MIT](LICENSE)
