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

See [native zone archives](../Tools/NativeMaskReference/NATIVE_REPAIR_ZONE_ARCHIVE_NOTES.md)
and [native rendering](../Tools/NativeMaskReference/NATIVE_REPAIR_RENDER_NOTES.md)
for binary evidence, reference captures and explicit limits. General RAW
camera axes, fresh weighted zone generation, zoned Clone,
and inter-layer repair ordering remain separate work.
