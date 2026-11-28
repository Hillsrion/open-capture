# Deleting a native Heal arrow

The Viewer key handler (0x100f10f40) deletes the selected runtime ID and
clears the selection. AppCoreShared at 0x1f842c replaces the layer's mask
with the result of ImageProcessing `maskByDeletingArrowWithID:error:`
(0x6d84), whose helper calls `IC_MaskCoverArrowsDelete` (0xa660) without
fitting again before publication. ImageCore copies the drawing, resolves
the public ID to its ordinal and calls `CZoneMap::RemoveZone` for zoned
Covers. Unzoned deletion instead shifts Vecs and leaves Gray8 alone.

The zoned operation in the pinned arm64 binary is:

1. Use the deleted ordinal's **old** box and half-resolution quadrant
   weights as a cropped Gray8 image. Upsample by 2 with a zero halo
   and nearest-byte rounding (`GetZoneMask`, 0x1296050).
2. In that rectangle, subtract the coverage assigned to it:
   `G - ((257 * G * D + 0x8080) >> 16)`, where G is the drawing
   and D the upsampled deleted weight (0x1295f90). Do not erase the
   whole rectangle or derive coverage from the remaining weights.
3. Remove its slot from each affected cell. If A or B was deleted,
   move the implicit C into that slot. Per lane with a nonzero sum,
   set `B = trunc(Float32(255 / sum) * Float32(B))`, then `A = 255 - B`.
   Zero-sum lanes keep zero for both explicit slots (0x1295990–0x1295adc).
4. Move the last Vec and BBox into the deleted ordinal, pop the tail
   and change its cell IDs to the vacated ID (0x1295ae0–0x1295c2c).
   Do not shift intermediate ordinals. Repack and drop all old gains.

The final deletion is not Clear Mask: the halo can leave nonzero drawing
residue without a Vec or ZoneMap. Deleting the only occupied box when
other empty Vecs remain produces a ZoneMap of zero references **without**
a ZoneBlk. No pixel repair is applied by either graph. Deleting an
already-empty box can still change Vec order/IDs, without changing Gray8.

`geometry ... heal-delete-dng` captures disjoint, overlapping and triple
cases (each possible ordinal), the final deletion and optional refitted
controls. `heal-stroke-zones-dng` captures deletion where existing boxes
were entirely covered by a later stroke. The `delete-heal-*.comask`
fixtures in ImageCoreTests are first guard placements. XCTest compares
all Gray8 bytes, packed-cell semantics, bounds and raw Vec records; it also
checks preservation of an independent sibling root and a session reopen
with Undo/Redo. The optional ImageProcessing oracle additionally reloads
and resaves Swift-authored append, deletion and no-block zone archives
without changing their decoded coverage, weights or vectors. Automatic
source choice and destination placement remain separate contracts.
The same removal geometry applies to homogeneous Clone; see
[the type-1 captures](NATIVE_ZONED_CLONE_NOTES.md).
