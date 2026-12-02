"""Trace Segment2's zone PAINTING (the rectangles OR'd into the map).

The bp at 0x125d5c4 (the painting loop's setup, run once per
rectangle) dumps: x10/x11 = the row range [w28, w22), x14/x15 = the
x-range [w16, w15). Also traces the inner x-walk's chunks via the
post-sweep 0x125d544 and post-drain 0x125d568 bps.

Callbacks must be module-level functions; never call dict() inside.
"""
import lldb

SLIDE = [None]
RECTS = [0]
INNER = [0]
MAX = 5000

PAINT_SETUP = 0x125d5c4
INNER_POST_SWEEP = 0x125d544
INNER_POST_DRAIN = 0x125d568


def _r(frame, n):
    reg = frame.FindRegister(n)
    return reg.GetValueAsUnsigned() if reg is not None and reg.IsValid() else None


def on_anchor(frame, bp_loc, dict_):
    pc = frame.GetPC()
    slide = pc - 0x125b4d4
    if SLIDE[0] is None:
        SLIDE[0] = slide
        target = frame.GetThread().GetProcess().GetTarget()
        for name, off in (("paint_rect", PAINT_SETUP),
                          ("inner_sweep", INNER_POST_SWEEP),
                          ("inner_drain", INNER_POST_DRAIN),
                          ("post_pass1", 0x125da18)):
            bp = target.BreakpointCreateByAddress(slide + off)
            bp.SetScriptCallbackFunction("dump_paint.on_%s" % name)
            print("[paint] %s at 0x%x" % (name, slide + off))
    return False


def on_paint_rect(frame, bp_loc, dict_):
    if RECTS[0] >= MAX:
        return False
    rows = (_r(frame, "x10"), _r(frame, "x11"))
    xs = (_r(frame, "x14"), _r(frame, "x15"))
    # the fill byte: w20 was dup'd into [sp,0x70]; read the register
    # holding it is gone here - read the first byte of the fill array
    sp = frame.GetSP()
    err = lldb.SBError()
    fill = frame.GetThread().GetProcess().ReadMemory(sp + 0x70, 1, err)
    fillb = fill[0] if err.Success() and fill else -1
    x25 = _r(frame, "x25")
    x12 = _r(frame, "x12")
    print("[paint] RECT rows[%d,%d) x[%d,%d) fill=0x%02x x25=0x%x x12=0x%x" % (
        rows[0], rows[1], xs[0], xs[1], fillb, x25, x12))
    RECTS[0] += 1
    return False


def on_inner_sweep(frame, bp_loc, dict_):
    if INNER[0] >= MAX:
        return False
    print("[paint] IX-SWEEP cross=%d acc=%d thr=%d base=%d" % (
        _r(frame, "x2"), _r(frame, "x5"), _r(frame, "x17"), _r(frame, "x1")))
    INNER[0] += 1
    return False


def on_inner_drain(frame, bp_loc, dict_):
    if INNER[0] >= MAX:
        return False
    print("[paint] IX-DRAIN left=%d w0=%d w1=%d w4=%d" % (
        _r(frame, "x0"), _r(frame, "w0"), _r(frame, "w1"), _r(frame, "w4")))
    INNER[0] += 1
    return False


PASS1_HITS = [0]


def on_post_pass1(frame, bp_loc, dict_):
    """Dump the work map right after pass 1 (base = x19)."""
    if PASS1_HITS[0] >= 2:
        return False
    idx = PASS1_HITS[0]
    PASS1_HITS[0] += 1
    x19 = _r(frame, "x19")
    err = lldb.SBError()
    data = frame.GetThread().GetProcess().ReadMemory(x19, 0x80 + 128 * 75, err)
    if not err.Success() or data is None:
        print("[paint] pass1 map read failed")
        return False
    with open("/tmp/paint-p%d-work-pass1.bin" % idx, "wb") as f:
        f.write(data)
    nz = [i for i, b in enumerate(data) if b]
    print("[paint] pass1 map %d base=0x%x nonzero offsets: %s" % (idx, x19, nz[:20]))
    return False


def __lldb_init_module(dbg, dict_):
    pass
