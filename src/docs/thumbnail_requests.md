# Thumbnail requests during import

## Reproduction

In a temporary session, create a file called frame.NEF containing the three ASCII bytes raw. Use this deliberately unreadable fixture to count failed Quick Look requests. Mount a COViewerView in an NSHostingView with a fresh AdjustmentToolController, an ImageBase pointing at the file and a VariantBase with exposure 0. Wait for the first load to finish. Count objectWillChange events and thumbnail failures across a single refreshToolValues call. After the run loop settles, separately issue 120 requests of size 512 × 512 for the same file within one main queue turn. Check the number of callbacks as well as the number of extractions.

On 65b8173e the refresh emitted 153 change events and produced 153 failed extractions at 2000 × 2000. All 120 direct requests also initiated a separate extraction. The full Release suite reported 2,695 failures on 29 distinct paths, including 180 attempts for one imported test file. Count paths independently of the localized error messages.

```sh
grep 'Thumbnail extraction failed for' "$LOG" | sed -E 's/.*failed for //; s/: .*//' | sort | uniq -c | sort -rn
swift test --package-path src --disable-automatic-resolution -c release --filter 'ThumbnailManagerTests|ViewerRenderCoalescerTests|ViewerRenderPublicationTests|PhotoshopImportTests|POImporterEIPIntegrationTests'
```

## Delivery and invalidation

The Viewer schedules one model read at the end of the current main queue turn. The forced frame records its viewport, so a later settings refresh does not initiate a second display pass for a fictitious pan. A genuine viewport change still triggers an interactive frame and a final render. Frame publication checks the selected variant, document generation and path.

The thumbnail manager groups concurrent requests by path, physical file version and exact dimensions. It checks volume, file number, modification time and byte count again before delivery. A replacement gets a distinct request, and the previous consumers receive nil when the old operation finishes. No image is kept in the cache after a decoding failure. A new request may retry immediately, including from the callback. A late duplicate completion cannot consume the next group. One Quick Look representation or one ImageIO decode is distributed to all waiting consumers on the main queue. A successful cache hit remains synchronous for UI callers.

The manager shares only an unadjusted file representation. Viewer and Browser clients independently guard their document generation. Quick Look can still fail for an unsupported or missing original. The diagnostic remains visible for each actual failed extraction.

## Observations after the change

The three-byte test now produces one failed extraction per refresh and one for the burst of 120 callers. To check a successful decode, queue twelve 512 × 512 requests for a temporary portrait CR3 and mount the Viewer. Before returning to the main loop, switch the session, atomically replace the file with a different portrait and queue another 120 requests. Twelve callbacks received nil. The 120 later callbacks shared a single NSImage, followed by a synchronous cache hit. The old Viewer request published no inspection frame. Refreshing the new session produced an inspection frame and a rendered image. Both originals were read from disposable copies.
