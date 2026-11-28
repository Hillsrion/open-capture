# Native repair masks

Local repair layers retain a native `.comask` asset. Its compressed Gray8
drawing, ordered Cover arrows and weighted zone map serve different roles:
coverage, source displacement, and selection/mixing of sources. The shared
Gray8 and zone tile packs have independent indices. Import and history
copy only the needed mask graph and rebase its pack references without
changing the arrow-local zone IDs.

The full-resolution pipeline applies supported repair layers before crop
and other geometry. Heal fits exposure correction for each arrow in neutral
sensor axes, on the intersection of occupied drawing tiles, that arrow's
zone box and the image. The saved gain grids are retained for round-trip
fidelity but not used in lieu of fitting the current image. Overlapping
arrows contribute to one normalized color per pixel before layer opacity;
the renderer does not stack independently blended edits.

Source dragging and keyboard nudging preview the native arrow options and,
for supported repairs, the changed pixels without writing the sidecar or
session. During the gesture the renderer uses the new source with no
stale gain and attenuates other Heal arrows where they overlap its source.
On commit it preserves the drawing and zones, drops
the old gains, and records one durable history item. Undo restores the old
asset, including its gain data. A session reopen can bind saved multi-Heal
assets without converting them to synthetic circles or adjustment masks.

Explicit Heal brush strokes write the drawing, arrows and zone weights
together. Gray8 is only the coverage: a stroke over saturated pixels can
change the ownership weights without changing a single drawing byte. Old
gain data is invalidated on a changed stroke; a full overwrite leaves the
earlier arrows in order with empty boxes. Undo and Redo restore whole
assets, and Clear Mask removes the drawing, zones and arrows while keeping
the Heal layer type.

Deleting a single Heal arrow subtracts its original weighted coverage,
renormalizes the survivors and moves the last arrow into the deleted
position. The last deletion does not clear the layer: some drawing bytes
may remain, but they contribute no repair without an active zone. See the
[native deletion evidence](../Tools/NativeMaskReference/NATIVE_REPAIR_DELETE_NOTES.md).

Clone uses the same [weighted geometry](../Tools/NativeMaskReference/NATIVE_ZONED_CLONE_NOTES.md)
without fitting exposure. A stroke can create a map even for the first
Clone arrow, while a placed single Clone with no map keeps the simple
render path. Moving a weighted source previews the other arrows'
attenuation, without changing the saved weights or export settings.

New Clone and Heal layers are created natively: they own a fresh
zero-arrow Cover from the start, and the first stroke inserts its Vec
through the ordinary transaction. See the
[layer-creation evidence](../Tools/NativeMaskReference/NATIVE_REPAIR_LAYER_CREATION_NOTES.md).

See [native zone archives](../Tools/NativeMaskReference/NATIVE_REPAIR_ZONE_ARCHIVE_NOTES.md)
and [native stroke authoring](../Tools/NativeMaskReference/NATIVE_REPAIR_STROKE_ZONE_NOTES.md)
for binary evidence, reference captures and explicit limits. Multiple active
repair layers render through the measured original contract: layers apply in
slot order, each sampling the immutable pre-repair source and blending into
the accumulated output, with inert zero-opacity layers and independent
per-Cover Heal analysis. See the
[multi-layer evidence](../Tools/NativeMaskReference/NATIVE_MULTI_LAYER_NOTES.md).
General RAW camera axes remain separate work; the automatic Heal source
selection, destination movement and the airbrush clock are decoded and
byte-pinned.
