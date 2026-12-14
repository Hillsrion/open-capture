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

The ID-22 audit ran against the six-tab preset in src/Contents version 16.5.9.7. These counts describe the old loader. Each tool's actual controls, data path and persistence need their own tests.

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

## The 16.7 default workspace · ID-44

AppCoreShared ships the 16.7.4.24 default configuration under Resources/Workspaces. The loader reads its module bundle. It no longer searches the build machine's checkout or requires exactly six tabs. The independent src/Contents tree retains its 16.5.9.7 data. Existing JSON workspaces still decode directly, including their tab order, width, pinned tools and selection. There is no load-time merge with the new default.

| Window | Initially visible tabs | Defined palettes | Tool placements |
| --- | ---: | ---: | ---: |
| Session | 7 | 16 | 127 |
| Viewer | 7 | 11 | 44 |
| Culling | 1 | 1 | 4 |
| Live preview | 2 | 2 | 9 |

The four windows have 62 distinct tool identifiers in their visible palettes and 75 across all palettes. Retouch sits between Adjust and Refine. The labels follow the TOOL_TAB entries of LocalizableStrings.xml. The icons use system symbols. The label threshold of 48 points per tab is an OpenC1 layout choice. The tab strip keeps all seven icons visible down to the 200-point sidebar minimum. When the actions cannot fit beside a tool title, the options menu contains the commands.

The fixed selector is separate from the skin tool. The scrolled panels use RetouchFaceSkin, RetouchTeethWhitening and RetouchEyeBrightening. The two latter panels also accept RetouchTeeth and RetouchEyes for saved configurations. Each header retains its actual configuration ID for pinning and collapse. A tool reset previously left teeth brightness at 35, changed exposure from 0.75 to zero and cleared the crop. ToolRegistryTests now exercises the three resets, undo and redo with unrelated adjustments. ID-52 covers per-face rendering and native persistence.

Six tool identifiers are unavailable. CameraFocus and the three live preview tools are tracked by ID-26 and ID-27. RetouchSelector requires per-face targeting (ID-50). LCC appears in the hidden NegativeScanToolTab. Its earlier standalone view only changed a temporary menu selection and logged a creation request (ID-51). Unavailable panels have no adjustment actions.

### Independent layout check

Run the following from the repository root with the reference bundle present. The unit test stores the digest so subsequent tests can run without the reference application.

```python
from hashlib import sha256
from pathlib import Path
import plistlib

def read(directory):
    return plistlib.loads((Path(directory) / "Workspaces/Default.plist").read_bytes())

root = read("Capture One.app/Contents/Resources")
assert root == read("src/Sources/AppCoreShared/Resources")
rows = []
for key, fixed in root.items():
    if not key.endswith(".tools"):
        continue
    scrolled = root[key + ".scrolled"]
    for tab in (fixed.keys() | scrolled.keys()) - {"tabConfiguration", "tool-windows"}:
        def tools(zone):
            value = zone.get(tab)
            return ",".join(value[0]) if value else ""
        rows.append("|".join([key, tab, tools(fixed), tools(scrolled)]))
print(len(rows), sha256("\n".join(sorted(rows)).encode()).hexdigest())
```

The expected result is 30 rows and `19e241b678eb0fff8b55f568bc4dfbed8656e30eb072140fb1511f1939fc1c14`. The loader tests check visible order separately. The registry suite mounts all 184 occurrences, including the hidden tabs.

For the hosted check, place the executable and CaptureOneReconstructed_AppCoreShared.bundle in an isolated directory and check the resolved bundle URL. Set the workspace directory override **before** creating any views. Load a copy of a previously saved six-tab workspace and compare its decoded palettes, state, file bytes and modification date. Mount CullingView with the new session preset and a copied RAW in a 1200 × 800 window. Verify no file appears on mount. At the default width of 434 points, select Retouch, collapse the eye tool, load the saved workspace again and verify both states. At 200 points, select Refine then Retouch and check both the labels and the sliders inside the panel. Check the original six-tab copy again. The session window uses CullingView as its document surface. The separate culling preset is tested by the loader and the registry.
