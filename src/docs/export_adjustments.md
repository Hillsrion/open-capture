# Output adjustments and batch snapshots

## Reference and ownership

The arm64 main executable binds observedRecipe.exportCropMethod at 0x1013aa338 and the six sharpening attributes at 0x1013aa394 through 0x1013aa510. OutputAdjustmentsInspectorTool.nib/designable.nib specifies an amount from 0 to 1000 in increments of 10, a screen radius of 0.2 to 2.5 in increments of 0.1 and a threshold from 0 to 8 in increments of 0.1. Print uses a viewing distance and units instead of an explicit radius. The mapping at 0x100f62f68 associates ExportProcess with the export summary.

OutputRecipe reads imported XML values until a local edit overrides them. The original XML dictionary survives a library save. Crop mode 0 keeps the variant crop and mode 1 clears only the translated geometry. A separate local key lets a user change an imported Ignore Crop back to Respect Crop. The unsupported native path option remains an import warning until an explicit override. ID-48 covers its availability and file representation.

The edited recipe can be unchecked. Its MCRecipe mutations issue an observable change in addition to the model context notification. OutputRecipeManager replaces its subscriptions when the collection changes. Controls bind to the recipe directly, including nested sharpening members, so rapid edits and changes of primary recipe do not depend on deferred local state.

## Dispatch

AppCommandCenter associates queues with documents. The document window, Viewer, live preview and floating tool use that association. A second document must not inherit browser selections or the exporter window of the first. The active browser selection takes precedence over the controller's current variant. A standalone injected controller and queue can also operate independently.

ExportProcessToolView captures enabled recipes in sort order, flushes the current pending adjustment, then adds a job for each variant and recipe pair. BatchQueue evaluates the destination and translates the settings before returning from addJob. A paused queue accepts additions without starting them. The writer uses the captured output profile for EIP packing, and captured geometry, dimensions, format and sharpening for rendered output. Retry creates a new job from current recipe values. The queue does not copy external source or ICC files, so they must remain accessible. Recipe edits do not enter the variant's history.

The file writer extends outer samples before the Lanczos transform, crops to output size, sharpens in final pixel coordinates, then applies the watermark. Extending the edge avoids a false transition against transparent pixels. In the first 64-pixel test, sharpening changed a sample on the uniform right side from 168 to 170.

## Verification

Run the following command in the repository root in Release and again without the configuration option for Debug.

```sh
swift test --package-path src --disable-automatic-resolution -c release --filter 'ExportPanelTests|ToolRegistryTests|ExportEngineTests|NoiseSharpeningTests|WorkspacePresetLoaderTests'
```

ExportPanelTests draws a 256 × 128 edge with two uniform fields. For both widths, the queue is paused and the second recipe is changed after submission. The test samples the red channel near each outer border and on either side of the central transition in the two decoded PNGs. Values below were measured locally with device RGB. The assertions compare the two files on the same machine.

| Width | No output sharpening | Screen, amount 150, radius 1.5 |
| --- | --- | --- |
| 128 | 112, 119, 162, 168 | 112, 107, 175, 168 |
| 64 | 112, 115, 166, 168 | 112, 103, 178, 168 |

For the hosted check, use a temporary workspace directory and an independent copy of a portrait EOS R CR3. Bind a variant with exposure 0.1. Mount OutputAdjustments, ExportProcess and ExportQueue in a 328-point-wide hosting view. Set two PNG recipes to width 512, separate names and a temporary output directory. Set the first to no output sharpening and edit the second from 120 to 700 in screen mode, radius 1.5. Pause the empty queue, click Export and verify two pending jobs. Change the second to JPEG, width 96 and amount 0 before pressing Resume. Decode both outputs, check 512 × 768 PNG and compare their sample arrays. Confirm the original exposure, input digests and disposable workspace isolation afterwards.

This verifies the order of operations and preservation of settings. It does not establish pixel equivalence with the original sharpening kernel. ID-47 covers the destination list and the summary's volume estimate, which still ignores fixed-width scaling. The picker and inspector layouts also require comparison against the native windows.
