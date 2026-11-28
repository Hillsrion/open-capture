# Token Consumption Log

## Session 2026-03-07T01:30 (Initial Reconstruction)
- **Tool Call Inputs:** ~120k tokens.
- **Tool Call Outputs:** ~3.2M tokens.
- **Outcome:** Partial disassembly achieved, but hit resource limits (Killed: 9).

## Session 2026-03-07T03:40 (Disassembly Infrastructure Fix)
- **Tool Call Inputs:** ~250k tokens (multiple script iterations and manual tests).
- **Tool Call Outputs:** ~5M tokens (Full metadata extraction and verification).
- **Files Generated on Disk:** ~8GB total (Reconstructed source and assembly).
- **Optimization:** Shifted to `objdump` and architecture-specific thinning to avoid process termination. Use of `git notes` for auditable tracking.

## Session 2026-11-23 (Weighted Heal)
- **Usage:** Approximately 641k additional tokens in the goal counter, including subagent contexts. Tool prompts were on the order of 15k tokens and displayed tool output on the order of 50k tokens; the counter does not report an exact split.
- **Context:** Three bounded disassembly audits; output narrowed to named functions and filtered test totals. Native probes ran only on synthetic DNGs in temporary directories.
- **Outcome:** Decoded stored weighted zones, verified source moves, and validated the joint Heal compositor. An independent probe distinguished the painted pixel rectangle from the 64x64 drawing tile bounds used during gain analysis.

## Sessions 2026-11-23/24 (Heal source preview)
- **Usage:** Approximately 532k additional tokens in the goal counter, including a subagent context. Tool prompts were on the order of 15k tokens and displayed tool output on the order of 35k tokens; exact per-tool totals are not exposed.
- **Context:** A bounded Viewer ownership audit and synthetic source-placement captures. Native samples were frozen before attaching the preview renderer and its publication tests.
- **Outcome:** The Viewer renders mode-1 source moves with the measured overlap attenuation, independently of committed render settings, and drops superseded samples.

## Sessions 2026-11-24/28 (Weighted Clone and handoff)
- **Usage:** About 230k additional tokens in the goal counter between the Clone checkpoint and handoff, including context and a bounded subagent audit. Tool inputs were on the order of 10k tokens and visible outputs on the order of 20k tokens; the counter does not expose an exact split.
- **Context:** Local disassembly and isolated synthetic DNG captures; narrow output windows and focused XCTest logs. Stable references are checked in rather than passed through temporary files.
- **Outcome:** Weighted Clone Viewer/export, exact native brush and arrow edits, and durable session history. 91 focused tests and the opt-in original reload passed. The cross-agent handoff records the remaining full-suite run and next native stack experiment.
