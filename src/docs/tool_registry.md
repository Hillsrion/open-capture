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

Four tool identifiers are unavailable. CameraFocus and the three live preview tools are tracked by ID-26 and ID-27. RetouchSelector provides [per-face targeting](portrait_selection.md) (ID-50). The hidden NegativeScanToolTab contains [LCC](lens_cast_calibration.md) (ID-51). It measures an EOS R reference, provides independent color and uniform-light controls, and exposes the profile to the clipboard. Dust removal is disabled pending ID-61. Unavailable panels have no adjustment actions.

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

## Choosing and saving a workspace · ID-53

In the macOS 16.7.4.24 executable, WorkspaceManager.defaultWorkspacesSortOrder at 0x10116f8b4 loads eight entries from 0x101b14210. The menu at 0x101170b68 separates bundled entries from sorted user entries. Validation at 0x10116fdf8 uses the represented object. WorkspaceSavePanel.nib contains an editable name selector. KT5Qfqsn7zk, 03:57–04:24, shows the distinction between resuming an edit and saving a named workspace.

| Menu order | Selected tab | Width (pt) | Session tabs | Toolbar slots |
| --- | --- | ---: | ---: | ---: |
| Default | Library | 434 | 7 | 21 |
| Default (Legacy) | Adjust | 458 | 9 | 21 |
| Simplified | Adjust | 305 | 4 | 21 |
| Wedding | Composition | 418 | 8 | 20 |
| Migration | Adjust | 380 | 6 | 22 |
| Dual Monitor - Large Browser | Adjust | 333 | 8 | 21 |
| Dual Monitor - Large Viewer | Adjust | 475 | 8 | 21 |
| Film Negative | Library | 434 | 5 | 21 |

The session toolbar counts include spacers and exclude an empty identifier in Simplified. Migration uses the list browser below the image and tools on the right. Both dual monitor definitions hide the main Viewer. Physical placement and automatic opening of the second display remain unverified. Viewer and Live View have separate palette selections. The production session uses CullingView. The independent culling configuration is checked at the loader boundary.

### Reproducing the inventory

Run the following check from the repository root. It compares all eight shipped dictionaries and hashes the two ordered lists per palette, including custom and hidden tabs. A missing window inherits both zones. A tab with no definition in either zone inherits the matching Default lists. This reconstructs the five Film Negative tabs. A zone explicitly set to empty stays empty.

```python
from hashlib import sha256
from pathlib import Path
import plistlib

def definitions(zone):
    items = {k: v for k, v in zone.items()
             if isinstance(v, list) and k not in ("tabConfiguration", "tool-windows")}
    items.update(zone.get("customTabs", {}))
    return {k: v[0] if v else [] for k, v in items.items()}

base = Path("Capture One.app/Contents/Resources/Workspaces")
copies = Path("src/Sources/AppCoreShared/Resources/Workspaces")
default = plistlib.loads((base / "Default.plist").read_bytes())
rows = []
for file in base.glob("*.plist"):
    root = plistlib.loads(file.read_bytes())
    assert root == plistlib.loads((copies / file.name).read_bytes())
    for key in (k for k in default if k.endswith(".tools")):
        scroll = key + ".scrolled"
        window = root if key in root else default
        fixed = definitions(window[key])
        moved = definitions(window.get(scroll, {}))
        for tab in window[key].get("tabConfiguration", []):
            if tab not in fixed and tab not in moved:
                fixed[tab] = definitions(default[key]).get(tab, [])
                moved[tab] = definitions(default[scroll]).get(tab, [])
        for tab in fixed.keys() | moved.keys():
            rows.append("|".join([file.stem, key, tab, ",".join(fixed.get(tab, [])),
                                  ",".join(moved.get(tab, []))]))
print(len(rows), sha256("\n".join(sorted(rows)).encode()).hexdigest())
```

Expected 213 rows and `9fcc42492eb3d5cb69f3571ba60a6dc624124336b5bb78f7701b6bfea1b24d27`. There are 79 unique identifiers. ToolRegistryTests mounts the four additional panels. CaptureOneLive uses the existing sharing panel. Process adapts the summary table from ProcessInspectorTool.nib and has the estimate limitations tracked by ID-47. ImageServer (Capture Pilot, ID-56) and LivePreviewFocusMeterTool (ID-57) remain unavailable along with the four listed for Default.

### Document and persistence checks

Run `swift test --package-path src -c release --filter 'Workspace|ToolRegistryTests|ViewerExposureWarningTests'`. For a hosted run set COWorkspaceManager.persistenceDirectoryOverride to a fresh temporary directory before the singleton or any view is accessed. Use the isolated executable and copied RAW described above. Perform each NSMenu action in order. Verify a single checkmark, the selected tab, toolbar identifiers and the warning action. Switch from Wedding to Frequent. Cancel Save Workspace, then save a named copy. Select Composition, restore in a fresh manager and reselect the saved copy. Resume must select Composition and the named copy must select Frequent. Compare the saved bytes, the legacy workspace bytes and the RAW digest before and after.

Repeat the eight choices in a document window via COWindowManager. On a fresh RAW wait for the pending adjustment timers and check the same variant UUID, zero adjustment fields, no modification flag and no undo entry after each choice. Before the focus fix, leaving Migration could write 145 fields. The AppKit regression test also focuses a 5100.375 K field with zero display decimals, leaves it untouched and then enters 5321. Only the explicit edit should reach the binding.

OpenC1 reads user plist and legacy coworkspace files in the Capture One and CaptureOne workspace directories without editing them. Its own files live under Application Support/OpenC1/Workspaces. A named plist is a snapshot. Window changes update .current.json independently. Unreadable resume data is backed up before replacement. The editable name prompt rejects collisions. Other versions of Capture One reading OpenC1-specific state, full toolbar customization, numerical agreement of every tool and physical dual-display behavior require separate verification.
