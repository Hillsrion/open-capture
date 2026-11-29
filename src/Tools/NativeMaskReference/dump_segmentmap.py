"""LLDB probe for the auto-mask segmentation map decode.

Run (from src/Tools/NativeMaskReference, with the geometry oracle
built):

    fw="/Applications/Capture One 2.app/Contents/Frameworks"
    lldb -b \
      -o "command script import dump_segmentmap.py" \
      -o "breakpoint set -n _ZNK8CDrawBuf16AutoMaskGetRGB16EiiiiPti" \
      -o "breakpoint command add -s python -F dump_segmentmap.on_anchor 1" \
      -o "run" \
      -- ./geometry "$fw/ImageCore.framework/Versions/A/ImageCore" auto-mask-dng

Dumps (NATIVE_AUTO_MASK_NOTES.md, "The Segmentation Map Pipeline"):
per pair and stroke, the two hist args at the AutoMaskSegmentMap entry
(x1 = the region hist, x2 = the reference hist), the work map after
pass 1 / pass 2 / the flood, and the final planes at the caller's
return sites. All callbacks must be module-level functions (closures
never fire) and must not call the Python dict() builtin - LLDB passes
its internal dict as the third callback parameter, which shadows it.

"""
"""Dump AutoMaskSegmentMap's intermediate states (the plane-painting decode).

Anchor: AutoMaskGetRGB16 (0x125b4d4 in the arm64 thin slice) gives the
slide. Then dump SegmentMap's entry args (x0..x5) and, per phase, the
work-map buffer (x19 in SegmentMap's frame) and the scratch (x20).

Callbacks MUST be module-level functions (closures never fire).
"""
import lldb

SLIDE = [None]
ENTRY_HITS = [0]
PAIR = [0]

SEGMAP_ENTRY = 0x125d9d0
POST_PASS1 = 0x125da18
POST_PASS2 = 0x125da2c
POST_FLOOD = 0x125db38

MAX_PAIRS = 6  # all six pairs
MAX_ENTRIES = 12  # two strokes


def _read_bytes(frame, addr, count, path):
    proc = frame.GetThread().GetProcess()
    err = lldb.SBError()
    data = proc.ReadMemory(addr, count, err)
    if not err.Success() or data is None:
        print("[segmap] read FAILED at 0x%x: %s" % (addr, err.GetCString()))
        return None
    with open(path, "wb") as f:
        f.write(data)
    return len(data)


def _regs(frame, names):
    out = {}
    for n in names:
        r = frame.FindRegister(n)
        out[n] = r.GetValueAsUnsigned() if r is not None and r.IsValid() else None
    return out


def on_anchor(frame, bp_loc, dict):
    pc = frame.GetPC()
    slide = pc - 0x125b4d4
    if SLIDE[0] is None:
        SLIDE[0] = slide
        print("[segmap] slide = 0x%x" % slide)
        target = frame.GetThread().GetProcess().GetTarget()
        for name, off in (("segmap_entry", SEGMAP_ENTRY),
                          ("post_pass1", POST_PASS1),
                          ("post_pass2", POST_PASS2),
                          ("post_flood", POST_FLOOD)):
            bp = target.BreakpointCreateByAddress(slide + off)
            bp.SetScriptCallbackFunction("dump_segmentmap.on_%s" % name)
            print("[segmap] %s at 0x%x -> id %d ok=%s" % (
                name, slide + off, bp.GetID(), bp.IsEnabled()))
        set_return_bps(frame.GetThread().GetProcess().GetTarget(), slide)
    return False


def on_segmap_entry(frame, bp_loc, dict):
    if ENTRY_HITS[0] >= MAX_ENTRIES:
        return False
    idx = ENTRY_HITS[0] % 6
    args = _regs(frame, ["x0", "x1", "x2", "x3", "x4", "x5"])
    print("[segmap] entry pair %d: %s" % (idx,
          " ".join("%s=0x%x" % (k, v) for k, v in args.items())))
    # dump the candidate int-hist args (38400 bytes) and small previews
    for reg in ("x0", "x1", "x2", "x3", "x4", "x5"):
        addr = args[reg]
        if not addr or addr < 0x1000:
            continue
        n = _read_bytes(frame, addr, 0x200, "/tmp/segmap-p%d-%s-head.bin" % (idx, reg))
        print("[segmap]   %s head read %s bytes" % (reg, n))
    # full dumps of the two hist args for every pair
    for reg in ("x1", "x2"):
        addr = args[reg]
        if not addr or addr < 0x1000:
            continue
        n = _read_bytes(frame, addr, 128 * 75 * 4,
                        "/tmp/segmap-s%d-p%d-%s-full.bin" % (ENTRY_HITS[0] // 6, idx, reg))
        print("[segmap]   %s full read %s bytes" % (reg, n))
    ENTRY_HITS[0] += 1
    return False


def on_post_pass1(frame, bp_loc, dict):
    if PAIR[0] >= MAX_PAIRS:
        return False
    idx = PAIR[0]
    x19 = frame.FindRegister("x19").GetValueAsUnsigned()
    x20 = frame.FindRegister("x20").GetValueAsUnsigned()
    print("[segmap] post-pass1 pair %d: x19=0x%x x20=0x%x" % (idx, x19, x20))
    n = _read_bytes(frame, x19, 0x80 + 128 * 75,
                    "/tmp/segmap-p%d-work-pass1.bin" % idx)
    print("[segmap]   work read %s bytes" % n)
    PAIR[0] += 1
    return False


def on_post_pass2(frame, bp_loc, dict):
    idx = PAIR[0] - 1
    if idx < 0 or idx >= MAX_PAIRS:
        return False
    x19 = frame.FindRegister("x19").GetValueAsUnsigned()
    print("[segmap] post-pass2 pair %d: x19=0x%x" % (idx, x19))
    n = _read_bytes(frame, x19, 0x80 + 128 * 75,
                    "/tmp/segmap-p%d-work-pass2.bin" % idx)
    print("[segmap]   work read %s bytes" % n)
    return False


def on_post_flood(frame, bp_loc, dict):
    idx = PAIR[0] - 1
    if idx < 0 or idx >= MAX_PAIRS:
        return False
    x19 = frame.FindRegister("x19").GetValueAsUnsigned()
    x20 = frame.FindRegister("x20").GetValueAsUnsigned()
    print("[segmap] post-flood pair %d: x19=0x%x x20=0x%x" % (idx, x19, x20))
    n = _read_bytes(frame, x19, 0x80 + 128 * 75,
                    "/tmp/segmap-p%d-work-flood.bin" % idx)
    m = _read_bytes(frame, x20, 0x96d0, "/tmp/segmap-p%d-scratch-flood.bin" % idx)
    print("[segmap]   work %s scratch %s" % (n, m))
    return False


def __lldb_init_module(dbg, dict):
    pass


# --- v2 additions: the caller's return sites (the final planes) ---

RET_SLOTS = {
    0x12510bc: ("BY", 0x78),
    0x12510d8: ("GM", 0x88),
    0x12510f4: ("RC", 0x80),
    0x1251110: ("RG", 0x90),
    0x125112c: ("BG", 0x98),
    0x1251148: ("RB", 0xa0),
}
RET_HITS = [0]


def on_plane_return(frame, bp_loc, dict):
    """After each SegmentMap call: dump the work buffer (the final plane)."""
    # identify which return site fired via the bp location's address
    addr = bp_loc.GetLoadAddress()
    slide = SLIDE[0]
    off = addr - slide
    for ret_off, (pname, slot) in RET_SLOTS.items():
        if off == ret_off:
            sp = frame.GetSP()
            err = lldb.SBError()
            proc = frame.GetThread().GetProcess()
            buf = proc.ReadPointerFromMemory(sp + slot, err)
            if not err.Success():
                print("[segmap] plane %s: SP read failed" % pname)
                return False
            data = proc.ReadMemory(buf, 0x80 + 128 * 75, err)
            if not err.Success() or data is None:
                print("[segmap] plane %s: read at 0x%x failed" % (pname, buf))
                return False
            with open("/tmp/segmap-s%d-plane-%s.bin" % (RET_HITS[0] // 6, pname), "wb") as f:
                f.write(data)
            vals = {}
            for b in data[0x80:0x80+9600]:
                vals[b] = vals.get(b, 0) + 1
            print("[segmap] final plane %s at 0x%x: value histogram %s" % (
                pname, buf, {k: vals[k] for k in sorted(vals)}))
            RET_HITS[0] += 1
            return False
    return False


def set_return_bps(target, slide):
    for off, (pname, slot) in RET_SLOTS.items():
        bp = target.BreakpointCreateByAddress(slide + off)
        bp.SetScriptCallbackFunction("dump_segmentmap.on_plane_return")
        print("[segmap] return %s at 0x%x id %d" % (pname, slide + off, bp.GetID()))
