"""LLDB probe for the native drawing-tile compressor (NATIVE_TILE_COMPRESSION_NOTES.md).

Breaks on Compress64x64Delta (the save's method-2 candidate) and
CompressDeltaFindRunSequence: prints the level word, stride, limit and
slide per call, dumps the source tiles and the FindRun inputs. Run:

  fw="/Applications/Capture One 2.app/Contents/Frameworks"
  lldb -b -o "command script import dump_compress.py" \\
    -o "breakpoint set -n _ZN16CDrawBufCompress18Compress64x64DeltaEimPKhPhm" \\
    -o "breakpoint command add -s python -F dump_compress.on_delta 1" \\
    -o "breakpoint set -n _ZN16CDrawBufCompress28CompressDeltaFindRunSequenceEiPKaiPtPhS3_" \\
    -o "breakpoint command add -s python -F dump_compress.on_findrun 2" -o "run" \\
    -- ./geometry "$fw/ImageCore.framework/Versions/A/ImageCore" mixed-vec-dng

The FindRun input is buffer+1 (the seed occupies byte 0); read x1-1
for the full traversed buffer. To capture the pre-traversal diff,
break at slide+0x126b034 (right after Compress64x64Diff_REF).
"""
import lldb

RUN = [0]
DELTA_CALLS = [0]
FINDRUN_CALLS = [0]

def slide_of(frame, static_addr):
    return frame.GetPCAddress().GetLoadAddress(lldb.LLDB_INVALID_PROCESS_ID) - static_addr if False else None

def on_delta(frame, bp_loc, dict):
    # static address of Compress64x64Delta = 0x126aeb0
    slide = frame.GetPC() - 0x126aeb0
    tid = frame.GetThread().GetProcess().GetSelectedThread().GetThreadID()
    x0 = frame.FindRegister("x0").GetValueAsUnsigned()
    x1 = frame.FindRegister("x1").GetValueAsUnsigned()
    x2 = frame.FindRegister("x2").GetValueAsUnsigned()
    x3 = frame.FindRegister("x3").GetValueAsUnsigned()
    x4 = frame.FindRegister("x4").GetValueAsUnsigned()
    line = "DELTA level=%d stride=%d src=0x%x dst=0x%x limit=%d slide=0x%x" % (
        x0 & 0xffffffff, x1, x2, x3, x4, slide)
    # the profile/globals (static 0x20caec8..0x20caee0)
    proc = frame.GetThread().GetProcess()
    globs = []
    for off in (0xec8, 0xecc, 0xed0, 0xed4, 0xed8, 0xedc, 0xee0):
        addr = slide + 0x20ca000 + off
        err = lldb.SBError()
        val = proc.ReadUnsignedFromMemory(addr, 4, err)
        globs.append("%x=%d" % (off, val if err.Success() else -1))
    print("PROBE " + line + " globals[" + " ".join(globs) + "]")
    # dump the source tile (64 rows of stride x1) for the first calls
    if DELTA_CALLS[0] < 6:
        err = lldb.SBError()
        rows = []
        for r in range(64):
            data = proc.ReadMemory(x2 + r * x1, 64, err)
            if not err.Success():
                break
            rows.append(data.hex())
        with open("/tmp/delta-src-%d.bin.hex" % DELTA_CALLS[0], "w") as f:
            f.write("\n".join(rows))
        print("PROBE src tile %d dumped" % DELTA_CALLS[0])
    DELTA_CALLS[0] += 1
    return False

def on_findrun(frame, bp_loc, dict):
    slide = frame.GetPC() - 0x126abc0
    proc = frame.GetThread().GetProcess()
    w0 = frame.FindRegister("x0").GetValueAsUnsigned() & 0xffffffff
    x1 = frame.FindRegister("x1").GetValueAsUnsigned()
    if FINDRUN_CALLS[0] < 6:
        err = lldb.SBError()
        data = proc.ReadMemory(x1, 4096, err)
        with open("/tmp/findrun-diff-%d.bin" % FINDRUN_CALLS[0], "wb") as f:
            f.write(data if err.Success() else b"")
        print("PROBE FINDRUN level=%d diff@0x%x slide=0x%x dumped call %d" % (
            w0, x1, slide, FINDRUN_CALLS[0]))
    FINDRUN_CALLS[0] += 1
    return False

def __lldb_init_module(debugger, dict):
    print("PROBE script loaded")
