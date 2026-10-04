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
  properties and LCC sidecar records are scoped; unsupported populated native
  keyword/junction tables fail closed rather than losing edits or leaking data.
  Schema and data roll back together on failure. Unknown native columns, indexes
  and triggers survive; triggers are installed after row transfer.
- `CatalogExportAuxiliaries`: proven session/catalog settings, mask, XMP,
  proxy/focus-mask and profile inventory, exact full-filename and ZSIDECARPATH
  matching, explicit errors for missing required masks or unproven layouts.
  This identifies source files; it is NOT yet the asset copier.
- Integration tests reopen both managed/referenced target databases through the
  application's image loader and compare every adjustment/metadata payload from
  the native session fixture. These validate SQL transfer, not native rendering
  of external mask assets or opening in the proprietary original application.

## Still Required Before Enabling The UI

- Source folder discovery/synchronization without changing Browser selection,
  and complete native filteredImages evaluation (including nested smart
  collections, arbitrary filter XML, trash rules, project-relative scope).
- Complete scoped keyword ancestor/synonym/junction and native local-layer link
  transfer; remap legacy reconstruction sidecar paths. Verify native folder
  collection materialization and virtual collection/root-role behavior against
  the original import pipeline before exposing the database writer in the UI.
- Copy inventoried native assets into the target catalog's proven layout.
  Resolve remaining catalog ICC/session named-LCC, EIP and transient-storage
  branches. Allocate date/counter original paths with collision-safe filenames;
  the database writer rejects conflicting paths and mismatched copy/reference
  or managed sidecar plans, but does not itself copy any physical assets.
- Native save-panel bindings, progress/cancellation and missing-image feedback.
  Stage the new package privately, verify integrity/reopenability, then publish;
  retain/restore an existing target on any replacement failure.
- Integration tests reopening a scoped exported `.cocatalogdb`, verifying copied
  assets, referenced paths, collection hierarchy, all opaque adjustment fields,
  interrupted transfers and unchanged active source document/connection.
