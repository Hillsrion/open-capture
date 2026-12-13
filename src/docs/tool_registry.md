# Verifying tool availability

The preset stores palette definitions independently from the tabConfiguration list that determines which palettes appear initially. DefaultWorkspacePresetLoader.makeWorkspace preserves the selected tab order. Its allPalettes query also reads the other fixed and scrolled definitions. For example, the session ExportToolTab contains OutputAdjustments and ExportProcess even when neither appears at launch.

ToolRegistry.support describes the factory. The SwiftUI hierarchy produced by the factory also has to agree. UnavailableToolView publishes its identifier with a preference on the outer section. This survives AnyView, nested containers and collapsed sections. Missing selection is a separate state. The annotations and layer inspectors observe the current variant and show a selection prompt until a variant is available.

## Reproduction

Run `swift test --package-path src --disable-automatic-resolution -c release --filter 'ToolRegistryTests|WorkspacePresetLoaderTests'`. The registry suite mounts each occurrence in a hosting view with a bound variant. It checks declared support against the published identifiers and verifies the known set of missing panels. Two nested placeholder views and an unknown identifier serve as positive controls. A text label alone cannot trigger the check. A missing first layout fails the test.

The test sets a disposable workspace directory before creating any inspector. Mounting triggers onAppear handlers. In particular, the initial audit found that ImporterFilters saved the workspace five times without user input. This also happened in the first runs before the directory override was added. The isolated reproduction uses RegistryFixture and is tracked under ID-43.

## Coverage at ID-22

The selected preset has 58 distinct tools in visible palettes and 70 including hidden palettes. Six identifiers returned placeholders while claiming support. CameraFocus occurred three times, bringing the number of conflicting placements to eight. They remain in the preset as unavailable until their implementations are connected.

| IDs | Follow-up |
| --- | --- |
| CameraFocus | ID-26 |
| LivePreviewAdjustments, LivePreviewComposition, LivePreviewInfoTool | ID-27 |
| OutputAdjustments, ExportProcess | ID-28 |

The preset used here comes from src/Contents version 16.5.9.7. The local 16.7.4.24 application adds a RetouchingToolTab to the default session. The old loader only accepts the earlier six-tab order. ID-44 tracks selection of the correct version and compatibility with saved workspaces. This registry check establishes the type of panel shown. Each tool's actual controls, data path and persistence need their own tests.

## Reading and editing importer filters

The ImporterFilters panel operates on POImporter.settings. Each toggle binds to a specific field. The binding setter ignores identical values, stores the one changed workspace key and requests discovery for the current source. Choosing a duplicate policy stores its raw value and updates the importer without rescanning. This distinction matters because a completed scan selects every visible file.

When the inspector first appears with no source, it restores valid saved values to the importer in memory. An invalid or missing value leaves the corresponding live setting intact. When a folder is already selected, those live values describe the current list and take precedence. Closing and reopening the panel must leave that list and its picks intact. The registry check rejects any workspace file created while simply mounting panels.

For an interactive check, redirect COWorkspaceManager.persistenceDirectoryOverride to a fresh temporary directory before constructing the view. Set the active workspace to a disposable session preset. Supply a temporary folder with four supported RAW copies, an EIP and a supported PSB with a composite. Check the following steps.

1. Mount ImporterFiltersToolView. Check that the directory contains no workspace file, then scan the folder. All six items should be picked.
2. Deselect one RAW, remount the panel and verify five picks and no save. Turning RAW off should leave only the PSB visible and picked.
3. Choose Rename for duplicates. Reload the temporary workspace and mount the inspector with a new importer that has no source. Confirm RAW remains off and Rename is selected.
4. Repeat with a previously saved workspace. Check the bytes and modification time after opening and after assigning the same values. A control belonging to another tool should survive the edits.

This check covers the inspector registered under ImporterFilters. The standalone ImportDialog has its own controls and needs separate validation.

## Export inspectors after ID-28

The mounted registry check now expects four unavailable identifiers. OutputAdjustments uses the primary OutputRecipe. ExportProcess uses the enabled recipes and the queue for its document. The two factories share their views with the standalone exporter. See [output adjustments and batch snapshots](export_adjustments.md) for the controls and output checks.
