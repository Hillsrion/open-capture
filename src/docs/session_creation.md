# Session creation and selection after import

[ID-64](https://app.notion.com/p/43b0db11ba3781d5af27d9e4985613bd) covers the single-document route from the welcome window. The [technical specification](https://app.notion.com/p/43b0db11ba378184bbb3ffd6dfa68ba6) links the session, Session Builder and rating scenarios.

## What the sources establish

The local Capture One 16.7 resources in `src/Contents/Resources/en.lproj/COLocalizedStrings.strings` contain the `NEW_SESSION_DIALOG_*` keys. `fr.lproj/NewSession.strings` identifies the four configurable system directories. The local tutorial `yt_downloads/videos/Zi2cas6MEA4.webm` and its [transcript source](https://www.youtube.com/watch?v=Zi2cas6MEA4) establish a separate optional hierarchy under Capture.

| Video time | Observable behavior |
| --- | --- |
| 00:20–01:30 | Enable Add capture folders, enter or paste names, choose a delimiter and use slashes for child directories. |
| 01:35–02:23 | Studio generates names from tokens and separate parent and child counters. The sample shows the first relative path. |
| 02:23–02:39 | Switching to Manual exposes the generated list for editing. |
| 02:39–03:13 | Save and recall a preset, then add several folders to an existing session. [ID-65](https://app.notion.com/p/43b0db11ba3781ad9fc8e103aa533913) tracks this extension. |

The reconstruction accepts bracketed Session Name and one through six Digit Counter tokens, with an independent starting number at each level. The preview limits the product of the counts to 10,000 paths before allocation. This is an OpenC1 resource bound. The original upper limit, token picker, template formats, and exact dialog layout still require comparison.

## Publication and activation

The welcome sheet and the command taking a four-role dictionary both feed `COSessionBuilderController`. Opening or cancelling the sheet leaves the active document intact. `COFileSystemScaffolder` validates relative path components before creating a private staging directory alongside the requested destination. It compares the four directory identities on that volume. A slash in a session name, traversal, an empty component, or two roles pointing at the same directory fail before publication.

A temporary `DataCoreManager` with no notification subscriptions creates the OpenC1 SQLite schema, seeds the document identity and writes the root collection. Each role points to a folder collection with a relative path location. The optional favorite flag controls which folder rows are visible as favorites. The wrapper and database move together via `renamex_np` with `RENAME_EXCL`. A pre-existing file, directory or symbolic link wins a name collision. Only the unpublished staging tree is eligible for cleanup. If a later activation fails, the published project is left intact for inspection or retry.

`openExistingDocument` opens without the create flag. It loads identity, images and collection membership through the candidate reader while retaining the previous connection. Only a complete load transfers ownership and advances the generation. The command then configures the browser and records the document. Closing the final document clears selection, observers and the database connection. Independent active documents and concurrent windows remain under [ID-66](https://app.notion.com/p/43b0db11ba3781cd8763edd2aa9fbdb4). The wrapper is an OpenC1 entry point. Compatibility of newly generated databases with the original application has not been established.

## Metadata and filtering

A pending pixel adjustment used to copy an earlier rating and color from the controller. A change to the browser predicate could trigger that write. The predicate is now outside the adjustment observers. Ratings and colors come from the variant. UI edits use a metadata step in the per-variant history. When a row exists, its default layer links to the metadata row, and SQLite commits before the model and history cursor advance. A failed write leaves both unchanged. Adjustments preserve these fields when restoring a snapshot.

The Filters palette counts all browser items. The browser narrows the visible set, updates navigation order and moves the Viewer off a hidden selection. A selection belonging to a different source is outside the browser's authority.

## Reproduction on macOS

From the repository root, build the testable modules and supply two independent copies of EOS R CR3 files.

```sh
swift build --package-path src
swift test --package-path src -c release --filter 'SessionBuilderTests|NewSessionCommandTests|NewCatalogCrashTests|SessionPathPortabilityTests|ImportPersistenceTests|UndoRedoTests'
proofs=$(mktemp -d)
SESSION_PROOFS="$proofs" src/Tools/SessionWorkflow/run.sh "$copy1" "$copy2"
```

The standalone AppKit process uses its own defaults domain, a temporary workspace directory and an in-process document controller that suppresses macOS recent documents. It copies both inputs again. The script expects the default session workspace at 1,200 × 800 points. It drives New Session, the name field, Done, the five-star filter, the recent row and Open using AppKit events. It supplies the location at window creation and drives scanning, import, ratings, color tags and history through production commands. It checks row identity, filter output, Viewer frame, window teardown, restored metadata and unchanged file contents. The eight optional window captures and two GPU readbacks include private photos and must stay local. AppKit's cached view bitmap may omit the Metal surface. The Viewer check reads its developed frame separately. It validates the visible path, renders a nonuniform 64 × 64 RGBA8 sample in sRGB and compares all 16,384 bytes across the reopen. On a Metal Mac, the host also asks the window’s own COMTRView delegate to draw, waits for its command queue and reads the drawable back in sRGB. It requires a nonuniform red channel and identical RGBA8 results before and after reopening. This compares two OpenC1 results. It does not measure numerical parity with the original RAW developer.

The automated test suite also covers a moved session, the 5 × 7 hierarchy, non-default starts, custom role names, failed publication, missing and unreadable projects, two variants of one image and an injected SQLite write failure. At the base revision 298ac52e the first two builder tests reproduced an empty file, a missing document table and unexpected additions to an occupied directory.
