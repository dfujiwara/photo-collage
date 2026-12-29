# Apple Photos × Codex

**Technical design** / Local photo selection and collage generation

Amended by [ADR 0002](0002-collage-layout.md): the collage layout and the draft-then-final workflow. The reel ([ADR 0003](0003-reel-second-product.md)) uses edited versions instead of originals ([ADR 0004](0004-reel-edited-versions.md)).

## 01 Objective

Create a high-resolution photo collage from an iCloud-synced Apple Photos library using natural-language instructions in Codex Desktop. Keep original photographs unchanged and avoid manually exporting the whole library.

## 02 Architecture

| Component | Responsibility |
|---|---|
| Codex Desktop (local session) | Interprets requests, invokes shell commands, selects photos and plans the collage. |
| Swift CLI (`photos`) | Thin wrapper around native PhotoKit APIs; returns JSON and exports image files. |
| PhotoKit / Photos.framework | Authorized access to the macOS system photo library, including iCloud-backed assets. |
| Swift renderer (`compose-collage`) | Composes original photos into a high-resolution JPEG or PDF using Core Graphics and ImageIO; reads HEIC natively, no extra installs. |
| `SKILL.md` | Documents CLI commands and the workflow for Codex. |

```
User prompt → Codex → local shell → Swift CLI → PhotoKit
                                                   ↕
                                     Photos library / iCloud
Selected originals → compose-collage → collage.jpg / collage.pdf
```

## 03 Design choices

Start with a local Swift CLI and a Codex skill, not MCP or a native GUI. The executable runs on demand, with no persistent server or iCloud credentials. MCP can be added later if a structured tool interface is useful.

**Assumption:** the Mac has access to the system Photos library and Codex runs commands locally with the required permissions. Cloud-only execution cannot directly call the Mac's PhotoKit framework.

## 04 Proposed CLI contract

Commands below are a proposed interface, not existing macOS commands. Implement with Swift and optionally Swift Argument Parser.

| Command | Behavior |
|---|---|
| `photos albums` | List albums and stable local identifiers as JSON. |
| `photos search --year 2026 --favorites` | Return matching image metadata; support date, album and limit filters. |
| `photos thumbnails --ids ID1,ID2 --size 512 --output ./previews` | Export small previews for candidate review. |
| `photos export --ids ID1,ID2 --output ./selected` | Export selected full-resolution photos; preserve originals. |
| `photos metadata --id ID1` | Return creation date, dimensions, favorite flag and coordinates, if available. |

Example:

```
photos search --from 2026-01-01 --to 2026-12-31 --limit 100
[{"id":"ABC-123","date":"2026-08-15","width":4032,"height":3024,"favorite":true}]
```

## 05 Native implementation

| PhotoKit API | Use |
|---|---|
| `PHPhotoLibrary` | Request and check authorization. |
| `PHAsset` / `PHFetchOptions` | Fetch assets and filter by supported metadata. |
| `PHAssetCollection` | Enumerate albums. |
| `PHImageManager` | Request previews or rendered images; enable network access when needed. |
| `PHAssetResourceManager` | Export selected original resources; handle iCloud downloads. |

Use a properly configured macOS executable or app host with a Photos usage description. Prototype authorization from both Terminal and Codex before building further. Avoid direct reads of the internal Photos database. Album and asset IDs are local identifiers, not filenames.

## 06 End-to-end workflow

Example request: *"Create a 2026 family collage with 20 photos, diverse events, no duplicates and a minimalist printable layout."*

1. Codex calls `photos search` to narrow the date range and candidate set.
2. CLI exports thumbnails in batches; optional local quality checks reduce the candidate set.
3. Codex reviews available previews, prioritizes variety and selects asset IDs.
4. CLI exports only selected full-resolution images.
5. `compose-collage` applies EXIF orientation, fits or crops images into a grid, and renders the collage.
6. Save the output and a manifest of chosen asset IDs and layout settings for reproducibility.

## 07 Permissions, privacy and failure handling

Request only the access needed for reading; do not implement delete, edit or write-back operations in the MVP. macOS may require read/write authorization for library reads, so read-only behavior is enforced by the tool design, not necessarily by the OS permission scope.

Keep previews and exports in a dedicated local working directory. Photos supplied to the AI for analysis may leave the Mac; local access does not imply local AI inference. Do not send originals to the model when thumbnails suffice. Handle denied access, unavailable assets, network errors and timeouts explicitly; return nonzero exit codes and actionable messages on stderr.

## 08 MVP and validation

| Milestone | Acceptance criteria |
|---|---|
| 1. Access prototype | Authorized command lists a test album and retrieves one thumbnail, including an iCloud-only asset if available. |
| 2. CLI + skill | Codex local session successfully invokes documented commands and parses JSON. |
| 3. Collage pipeline | Select and export 20 images; render a JPEG and printable PDF with correct orientation. |
| 4. Hardening | Test denied permission, offline assets, duplicate filenames and partial exports; verify original library remains unchanged. |

**Open questions:** exact macOS authorization packaging, Codex sandbox permissions, image inspection throughput, and preferred print dimensions. This design is not yet implemented or tested on a Mac.

**Reference:** Apple PhotoKit documentation — https://developer.apple.com/documentation/photokit
