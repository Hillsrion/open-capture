# Export As Catalog: Native Evidence And Remaining Work

This is catalog-to-catalog/session-to-catalog graph transfer, NOT rendered-image
export. The Library actions remain disabled until a complete catalog package can
be safely produced. A raw database backup is not a scoped catalog export.

## Verified Native Behaviour

- `LibraryInspectorTool exportCollectionAsCatalog:` (main `0x100f992b4`)
  resolves the context item, falling back to the selected outline item, and
  passes `folderCollection` to `showCatalogExportSheet:`.
- `SessionWindowController showCatalogExportSheet:` (`0x10105484c`) uses
  NSSavePanel, Pictures, the catalog package extension, `Export As:`, and the
  `catExportSaveAccView` accessory. Its original NIB (custom view `3286`)
  contains `Also Include Referenced Originals` and `Include subfolders`, bound
  to `CatalogExportIncludesOriginals` and `CatalogExportIncludesSubfolders`.
  Both NIB cells start on; the sheet can hide/reset the subfolder option.
- `CatalogDocument importCatalog:srcCollection:copyImages:canIncludeSubfolders:`
  (`0x101371cd4`) runs off the main thread. Folder recursion calls
  `syncableFolderCollections:` at `0x101372020` only when subfolders are enabled.
  Non-folder collection traversal calls `childrenCollections:` at
  `0x10137206c` irrespective of that checkbox.
- Its image-collection block (`0x101373138`) gathers each collection's
  `filteredImages`, not the Browser's selected variants. Missing original paths
  are excluded by `fileExistsAtPath:` at `0x101372240`.
- `POCaptureOneCatalogImporter importsPathByReference:userInfo:`
  (`0x101427b34`) returns false for copy-all. Otherwise `isInsideCatalog`
  at `0x101427bf4` decides: managed originals still copy, referenced originals
  remain referenced.
- AppCoreShared `POImporter` (`0x21fb18` to `0x21fb88`) compares the source and
  destination image's variant counts and creates missing destination variants,
  then copies source settings layer-by-layer at `0x21f478` to `0x21f61c`.
  The earlier `0x21f308` call reads DESTINATION variants, not source variants.
  Exporting an album containing one variant still transfers its other variants.
- `+[CatalogDocument insertCollections:into:accumulateInto:]` (`0x101373ca0`)
  creates collections of the same class/name, copies search criteria and smart
  criteria, recursively inserts children, and accumulates a source-row mapping.
  It does NOT copy source sort order, root roles, counters or current selection.
  `CollectionRow init` (`0x5c770`) gives new collections `filename` sort order;
  DocumentContentRow and ProjectCollectionRow initialize their output/increment
  counters to 1 (`0x71afc`, `0x210cb8`).
- The original session's `ZENTITIES` identifies CatalogInternalImagesCollection
  as 39 and CatalogAllImagesCollection as 40. Neither is entity 2 (Album).
- AppCoreShared `POFileManager copySettingsAuxiliariesForImagePath:...`
  (`0x1d8284`) enumerates `_auxilliariesForFileAtPath:useSettingsFolder:`
  and copies individual settings auxiliaries, including masks. Preserving only
  `ZMASKUUID` without those files does not preserve a usable mask.
- Modern local layers are ENT23 rows in `ZVARIANTLAYER`, owned by `ZVARIANT`.
  DataCore migration 802 (`0x429a8`) assigns stack/variant ownership and drops
  the obsolete `ZVARIANTLAYERLOCALADJUSTMENTLINK`; ENT42 in `ZENTITIES` does not
  prove a current junction table. Historical ENT43 was a layer subtype with
  `ZCLONE`, not a separate clone table. Its migration/reload needs separate proof.
- Native `applyLayerByLayerToVariant:` (`0x2646c0`) clones source masks using
  `cloneWithOptions:1` (`0x266350`). ImageProcessing `LocalAdjustmentMask`
  (`0x41ac`) regenerates the mask UUID and compound-submask userdata identities.
  Generic byte copying proves the immediate file operation, NOT native mask import.
- The retouch branch is different: clipboard `0x266648` calls
  `containerByApplyingRetouchingLayersList:masks:` (`0x112250`). It clones the
  variant dictionary/list, but inserts each source retouch mask under its EXISTING
  `uuid` (`0x1123ac` to `0x1123c8`), with no cloneWithOptions call. Do not regenerate
  every archive UUID indiscriminately when implementing local-layer mask cloning.
- Native new-document keyword cache derives from imported effective metadata,
  not the source's unassigned dictionary. DataCore `GetAllKeywordsFromVariants`
  (`0x49444`) uses its exact layer-effective SQL query, comma splitting, the first
  `||` suffix boundary, then byte-sorted unique paths. Native AddKeyword validates
  pipe-delimited components and ignores invalid paths; save (`0x1754d0`) rebuilds
  the nested-set `ZKEYWORD` table from that cache.
- Mask serialization: AppCoreShared `saveMasks:toPath:` (`0x4d5e8`) calls
  `dataToSaveForMasks:recompress:errorCode:` (`0x4dde8`) and `IC_MaskSave64`
  (`0x4e0b8` call). ImageCore `IC_MaskSave64` (`0x11d8868`) delegates to
  `CDrawBufManager::saveDrawBuf` (`0x126cdf8`) and recursive `writeDrawBufList`
  (`0x126df9c`). `SetUserBlock` (`0x1257000`) stores UUIDs in type-0 `Info`,
  separately from type-1 `Name` metadata. ImageProcessing clone option 1
  (`0x41ac`/`0x4234`) creates fresh parent/submask IDs and recompiles composites
  (`0x44c0`); the container-only codec does not perform that recompilation.

## Implemented Foundation

- `DatabaseSnapshot`: complete independent SQLite snapshot including committed
  WAL and arbitrary native schema/columns/BLOBs/triggers; exclusive destination
  reservation, bounded contention, source-transaction rejection and owned-file
  cleanup. Native file-identity checks reject renamed, unlinked or replaced
  source files instead of accidentally exporting another database at that path.
- `CatalogExportSource`: reads the scoped graph from a private, read-only
  snapshot, removes it afterward and never switches the active document. Relative
  paths resolve against the bound original database, not the staging directory
  or a caller-provided alias from a different folder.
- `CatalogExportGraph`: folder path boundaries and optional descendants;
  collection hierarchy/membership; caller-supplied native filtered image UUIDs;
  all variants, referenced internal/default/adjustment/combined layers, local
  layers and their metadata; original copy/reference policy; missing-original
  reporting. Unknown columns and binary values are read without adjustment-key
  whitelists. Smart/system virtual collections fail unless filteredImages is
  supplied; corrupt relationships fail rather than silently losing edits.
- `DatabaseReader`: full metadata rows, embedded-null text and empty BLOBs are
  preserved. SQL NULL follows the existing omitted-key dictionary convention;
  transfer must not replace these with engine defaults.
- Tests cover source immutability, unrelated-image exclusion, all variants,
  recursion, managed/reference policy, corrupt paths/links, missing originals,
  opaque fields, and every image/variant/layer/metadata row of the native
  92-image session fixture on a disposable copy.
- `CatalogExportDatabase`: constructs a new database from the native schema,
  transfers ONLY selected rows with fresh image/variant/collection/document
  identities and remapped relations, retains exact SQLite NULL/TEXT/BLOB payloads,
  and recreates catalog root/system collections. Source credentials, document
  settings, selection and output history are not transplanted. Known collection
  properties and LCC sidecar records are scoped. Native keyword persistence is
  regenerated from imported metadata paths/ancestors, without cloning unrelated
  source synonyms/descriptions. Populated legacy keyword/junction shapes still
  require migration rather than guessing their relations.
  Schema and data roll back together on failure. Unknown native columns, indexes
  and triggers survive; triggers are installed after row transfer.
- Modern `ZRETOUCHINGLAYER` faces are scoped through `ZVARIANT`, with fresh row
  IDs and remapped owners for every exported image variant. Face/crop strings,
  effect strengths, opacity, eye/skin/blemish mask UUIDs, NULLs and unknown binary
  fields transfer without reinterpretation. Any nonempty `*MASKUUID` field also
  requires the owning image's `.comask` asset, even without local adjustment masks.
  Populated historical face layouts fail until migrated. This preserves SQL/assets;
  it does not implement face rendering in the loader.
- `CatalogExportMaskBindings`: explicit per-local-layer UUID replacements, including
  distinct clones when layers within/across variants share a source mask. Exact
  coverage, unique fresh destination IDs, supported ENT23 ownership and canonical
  UUID references are validated; retouch source UUIDs are reserved and unchanged.
  The raw SQL writer checks UUIDs, variant/image ownership and the same frozen source revision before creating schema,
  rewrites only local `ZMASKUUID` slots and exposes the replacements in its result.
  This binding boundary alone does not certify that a cloned mask file was written.
- `NativeMaskArchive`: structural parsing and exact round-trip of the proven
  little-endian version-3 XCon mask pack; fresh UUID userdata for both masks and
  compound submasks, preserving raster/metadata/unknown chunk payloads. Selective
  cloning produces separate ordered root/submask maps even for repeated source
  requests, retains retouch roots/IDs once, removes unused top-level roots, and
  rebuilds native counts, indices, alignment and lengths. A 2,303-byte output
  matches an independent native-writer golden exactly; native XCon also accepted
  empty, retained-only and 7,744-byte outputs. Exact round-trip preserves source padding;
  rebuilt variable-length outputs follow native writer alignment instead.
  Truncation, invalid counts/indices/UUIDs, references, duplicate IDs and unsupported
  formats fail closed. Compound fixtures remain native-writer XCon containers,
  not full raster/render fixtures. Additional genuine IC_MaskSave64 goldens now
  cover 8x8 empty/filled masks (315/327 bytes). The original IC_MaskLoad64 reloads
  both repeated clones plus retained roots (627/655 bytes), with the expected
  ordered UUIDs, constant values and all 64 pixel samples checked for each root.
  The optional isolated Tools/NativeMaskReference oracle is reproducible and
  rejects wrong expected UUIDs; normal tests/app do not depend on the private binary.
  A genuine 128x128 nonconstant bitmap additionally saves as 11,519 bytes with
  four Delta-compressed tiles; its two clones plus retained source use 11,855
  bytes and share the unchanged block table. The original loader verifies all
  16,384 pixel samples per root, not just the container or representative pixels.
  This does NOT prove gradients, face masks or compounds.
  A separate genuine 65x70 patterned save (3,726 bytes) covers non-square
  dimensions, one-column and partial-height tiles, unequal block lengths and
  edge clipping. Both engines compare all 4,550 pixels, including cloned roots
  and both published package layouts reopened by DatabaseImageLoader.
  `NativeMaskArchive.raster(for:)` now independently decodes native Gray8 drawing
  roots, constant/sequential/explicit block map entries, and raw/RLE/Delta 64x64
  blocks. Swift restores every pixel of the real patterned golden before and
  after repeated cloning. Delta uses the native 16/4/1-lane bit planes, run
  baselines, inverse 4x4 traversal, first-row horizontal/remaining-row vertical
  differences and optional transpose. Sizes, references and byte consumption
  are bounded; unknown formats/categories fail explicitly instead of becoming
  empty masks. Parametric/compound/face effects and Delta categories 6...14 still
  need native goldens; the decoder is not a composite generator or mask writer.
  `DatabaseImageLoader` now uses this decoder at session/catalog reopen, resolves
  exact current session full-filename Settings1674 masks or persisted nested
  catalog LAM sidecar paths, and binds Gray8/255 Float coverage plus dimensions
  to local layers by ZMASKUUID. One source archive load is shared across variants.
  `VariantProcessSettingsBuilder` supplies the restored pixels to RawImageEngine.
  Missing, corrupt, unsupported or unsafe packs do not prevent Browser hydration
  or change stored visibility/controls; they remain unrendered with a runtime
  diagnostic shown by LayerInspector, never a filled/guessed replacement.
  Offline tests cover these paths and render settings; opt-in package tests also
  reopen every cloned patterned layer and compare the application's pixels.
  Older settings priorities, temporary mirrors, EIP members, parametric/composite/
  face effects and clone/heal payload decoding remain
  explicitly pending. Loading drawing masks is not full original RAW rendering.
  The native drawing writer now creates packs and changes/adds individual roots
  while retaining unrelated roots, UUIDs, metadata and compressed block references.
  Empty/filled 8x8 output matches IC_MaskSave64 byte-for-byte; the original engine
  also checks Swift-written patterned/nonsquare packs and added roots pixel-by-pixel.
  Raw and native CompressTile RLE encoding are implemented with constant tiles and
  cross-root block reuse. Delta candidate selection/encoding and safe unreachable
  block collection remain pending; writing coverage is not compression byte parity.
  `LayerStackPersistence` now publishes edited drawing assets before their SQL
  UUID bindings commit, with Gray8 quantization and per-layer copy-on-write roots.
  Other variants, retouch references and undo snapshots keep their old UUID/pixels;
  old roots remain valid even if the process stops between file publication and
  SQL COMMIT. Descriptor-bound staging, exclusive creation/atomic swaps, directory
  fsync, metadata preservation and guarded rollback avoid truncating source packs
  or overwriting intervening files. Joined transactions, read-only/corrupt/unsafe
  sources, unknown dimensions and unproven cross-resolution changes fail explicitly.
  Standard brush stroke completion, Fill/Invert and Refine/Feather use this commit
  boundary before history groups close. Real interaction tests reopen stroke pixels
  and persist Undo/Redo; injected SQL failures restore the old file and bindings.
  The original engine verifies a published 128x128 edited pack against reopened SQL.
  Failed brush gestures restore the pre-stroke model and do not append a successful
  post-operation history item. Stroke commits capture the active database generation;
  reopening even the same database during a gesture invalidates it rather than
  writing an old variant into a new document run. Orphan mouse drags are ignored.
  Refine/Feather requests now carry immutable source samples and a main-thread
  preview owner. Only the latest request can update the same live layer; Apply
  freezes requests and checks the captured database generation before history or
  publication. Dismissal invalidates pending Apply/preview completions. Cancellation
  clears only an owned preview, never a replaced layer or another edit's mask.
  Tests cover reopening the same database, dismissal, out-of-order completion,
  failed SQL Apply, persisted Undo/Redo and avoiding cumulative preview refinement.
  Feather now reconstructs CDrawBuf's integrated Gaussian, piecewise radius/sigma,
  native CNumUtil::erfcx approximation and cancellation selection, Float kernel
  normalization, two separately rounded Gray16 passes, single edge reflection,
  and Gray16-to-Gray8 conversion bias. Seventeen genuine offline pixel hashes
  include 513x513 random masks crossing the native tile boundary; an isolated
  opt-in IC_MaskFeather oracle compares every pixel at additional fractional radii
  and requires unchanged source coverage. A genuine nonsquare 9x5 golden also traverses
  Preview/Apply, persisted UUIDs, Undo/Redo and database close/reopen. This is
  tested Gray8 drawing-mask parity, not proof for all native formats or radii.
  Native sparse 512x512 scheduling/parallel performance, Gray16/Float document
  formats and RAW-guided Refine remain pending. The original Feather dialog reads
  POSliderControl.value.floatValue directly into requestedFeatherAmount, widens it
  to Double and passes it unchanged to ImageCoreCommandManager; its operation
  casts directly back to Float. There is no intervening image-size/radius scaling
  on this proven dialog path (0x100f152cc..0x100f15488, 0x27c498).
  Its original nib specifies Radius 0...100 and one fractional digit. The UI now
  accepts fractional slider/text entry, starts at the original default 10 (native
  NSNumber at 0x101b0b1f0), previews immediately and remembers successfully applied
  Float radii under kPOFeatheringInitialValueKey. Failed/obsolete saves and Cancel
  do not change that preference. Display Mask can temporarily hide an Always-visible
  mask, preserves grayscale when re-enabled and restores the prior mode on dismissal.
  Settings tests use isolated preferences suites. Original modal-window layout and
  POSliderControl keyboard/Shift increments remain pending. Refine's original
  0...300 range/preference is documented in code, not enabled against an unproven
  RAW-guided amount mapping.
  Temporary dialog display also snapshots the actual showMaskOverlay state:
  restoring OnlyWhenBrushing must not leave a dialog's overlay active. Cleanup
  is idempotent, does not overwrite a distinct intervening mode/overlay state and
  rejects late changes after variant replacement or reopening the same database
  (a new generation). Concurrent nonmodal windows with identical display values
  still need shared display ownership; the original modal window excludes this race.
  Original-engine Feather pixel comparisons additionally pass in optimized Release
  builds; the reconstructed runtime does not load the original framework.
  Refine/Feather preview samples are now separate viewer-only data, not mutations
  of a layer's canonical mask. The viewer and overlay explicitly opt in; immutable
  process/export settings, history/clipboard snapshots and durable writes use only
  the canonical mask. An unrelated opacity save during preview cannot publish its
  temporary pixels. Owner-specific cleanup cannot clear another session's preview;
  canonical mask/UUID changes invalidate transient data. An actual background
  completion after dismissal is tested in addition to deterministic request ordering.
  Unreachable history-root collection, parametric/composite/face/clone/heal formats,
  broader interaction wiring and exact native Delta compression remain pending.
  Submask promotion is unsupported;
  native composite recomputation and global Blk/ZoneBlk garbage collection remain
  unimplemented. Existing compiled buffers/global data are preserved, not recomputed.
- `CatalogExportMasks` connects the codec to real package copying and SQL binding.
  Native-default plans clone each local-layer root independently and retain retouch
  roots, even when the same source UUID serves both roles. An owned writable file
  descriptor remains open through private mask transformation; original read-only
  permissions are applied afterward. All required archives must be written before
  the frozen SQL transfer accepts bindings. Unsupported/missing masks, inconsistent
  UUID coverage or cancellation leave no published package or source modification.
  `preserveOpaque` remains an explicitly requested diagnostic policy, not a fallback.
  An opt-in end-to-end test starts with genuine native empty/filled/patterned masks, exports
  managed AND referenced packages, reopens the target SQL, then asks the original
  engine to verify the published archive against those persisted UUIDs and all
  pixels. Three local clones and one retained retouch root reload correctly;
  source database/archive bytes remain unchanged. Retaining a retouch root
  does not establish face-effect rendering or compound-mask recomputation.
- `CatalogExportAuxiliaries`: proven session/catalog settings, mask, XMP,
  proxy/focus-mask and profile inventory, exact full-filename and ZSIDECARPATH
  matching, explicit errors for missing required masks or unproven layouts.
  This identifies source files; `CatalogExportAssets` now maps resolved inventories
  to the final package and `CatalogExportPackage` performs physical copies.
- `CatalogExportProfiles` resolves named LCC and custom ICC files using the native
  settings-folder priority. For a registered correction, pass the export
  snapshot reader through `registrations`. The selection uses the layer's
  ZLENSLCC key and the type 1 ZSIDECAR row with that ZNAME. The reader checks
  ZFILEHASH against SHA-1 of the complete profile and ZLENSLCCBITMAPHASH
  against RAW/hash in the decoded calibration. A missing ID cannot be inferred
  from either digest. The destination keeps the registration key for its
  filename and the display name for the UI. The SQL transfer includes only
  referenced registrations. The staged package is reopened and checked again
  before publication. This preserves two IDs with the same label. If multiple
  session originals share a registration, the structured asset planner copies
  a single profile after comparing the source bytes.
- The scoped LCC tests in `LCCPersistenceTests` start from OpenC1 sessions.
  They export a new managed catalog, reopen it through DatabaseImageLoader,
  check active and disabled corrections and reject a replaced source or a
  false bitmap hash. The current native 16.1 sample contains no ZSIDECAR rows.
  A direct two-application comparison, historical hash-only keys, profiles
  packed in an EIP during catalog export and native destination rebinding
  remain unverified. These tests exercise the package backend. The two
  Library commands remain tracked in ID-23.
- Name-only references and ICC classification require explicit getter values.
  Resolution binds layer classifications to one frozen graph including image
  owners and original URLs. Built-in ICCs require no copy. Custom ICCs require
  exact filenames. Changed rows, foreign owners and substituted inventories
  fail validation. The legacy image-level assertion cannot certify a mixed
  ICC graph.
- `CatalogExportPathPlanner`: native UTC `YYYY/MM/dd/<counter>` paths (native
  locale/calendar week-year rules, not ISO-calendar assumptions); managed batch
  starts at counter 0, references independently increment the counter before
  keeping the original filename. RAW collisions append ` N` to the unchanged
  stem, with an extension only when present. Conservative case/Unicode aliases
  are reserved; unproved reference/orphan-cache collisions fail without deleting
  source files. Main `0x10137398c`, framework `0x1a7ff0`, `0x1d71a8`, `0x144df8`.
- `CatalogExportKeywordLibrary`: scoped native effective-keyword extraction,
  complete-payload ASCII trimming, native C-string NUL boundary, comma/`||`
  parsing, case-sensitive raw-byte ordering/identities, path validation and
  fresh ENT44 nested-set rows with NULL root parents/default exportability.
  Invalid paths are ignored for the cache but their metadata remains untouched;
  embedded-NUL/invalid-UTF8 metadata bytes still transfer exactly. Source dictionary
  rows, unused synonyms, export flags and descriptions are not blindly cloned
  into an otherwise new catalog's derived cache.
- `CatalogExportAssets`: scoped inventories must match every original. Required
  masks cannot disappear, and nonempty layer LCC/ICC references require an explicit
  native resolver certification (built-in ICC profiles need no physical copy).
  Final masks use `Adjustments/LAM/<sidecarPath>.comask`, proxies use
  `Cache/Previews/<sidecarPath>.cop`, and focus masks retain the native nested
  `<sidecarPath>/<final original filename>.cof` layout. Copied session `.cos`
  settings remain adjacent to managed originals in `CaptureOne/Settings1674`;
  referenced originals/settings/XMP are never modified. Catalog adjustments
  themselves live in the transferred SQL rows.
- `CatalogExportPackage`: real backend integration keeps one immutable SQL
  snapshot while resolving assets, copies originals/auxiliaries into a private
  sibling package, transfers the scoped database, reopens its complete image
  graph, checks source-file identity again and publishes by exclusive atomic
  rename. Interrupted copying, invalid paths, vanished/changed files, conflicting
  names, SQL failure or an intervening destination leave no exposed partial
  catalog. An existing catalog/symlink is never replaced. Cleanup is bound to the
  original destination directory and owned workspace inode, not a replacement
  path. Files are independent copies including bytes, permissions, dates, xattrs
  and ACLs; cancellation is checked within large-file copy loops.
- Integration tests reopen both managed/referenced target databases through the
  application's image loader and compare every adjustment/metadata payload from
  the native session fixture. These validate SQL transfer, not native rendering
  of external mask assets or opening in the proprietary original application.
- Package integration tests cover copied/referenced same-name originals,
  native collision names and distinct masks, full settings/cache/XMP mapping,
  explicit profile names, opaque mask bytes, extended file metadata, cancellation
  during a multi-megabyte original, source replacement, protected existing targets,
  destination-parent replacement and source immutability after a SQL failure.
  These do NOT certify proprietary mask reload/render across fresh variant UUIDs.

## Still Required Before Enabling The UI

- Source folder discovery/synchronization without changing Browser selection,
  and complete native filteredImages evaluation (including nested smart
  collections, arbitrary filter XML, trash rules, project-relative scope).
- Migrate populated legacy keyword and historical ENT42/43 shapes before accepting
  them; current native local ownership/metadata already transfers in the layer
  graph. Remap legacy reconstruction sidecar paths. Verify native folder
  collection materialization and virtual collection/root-role behavior against
  the original import pipeline before exposing the database writer in the UI.
- Automatic native SQL-to-profile decoding, destination key rebinding and
  string decoding/SidecarManager hash registration; EIP and transient-storage
  branches. Explicit profile destinations are supported but adjacent-prefix
  filenames are never assumed to be catalog profile identities. Prove later
  .comask raster serialization/composite recompilation beyond the proven XCon subset,
  submask promotion, fresh empty-mask fallback for missing sources, and original-
  engine patterned/compound mask reload/render (constant mask reload is verified).
  Default package exports now clone local-mask identities
  and bind matching SQL. Explicit diagnostic opaque copying preserves source IDs
  and is NOT native clone semantics.
  Verify whether native
  import removes the redundant copied session `.cos` beside managed originals.
- Native save-panel bindings, progress/cancellation and missing-image feedback.
  The backend exposes file progress/cancellation and missing-image results; the
  UI is not yet wired. Implement native overwrite approval/`.backup` restoration
  without weakening current exclusive publication, and crash/power-loss recovery.
- Full native-engine validation (actual RAW rendering, external masks/profiles,
  supported relation-table closure) beyond the current SQL/package integration
  tests, plus UI-level unchanged Browser/document selection during export.
