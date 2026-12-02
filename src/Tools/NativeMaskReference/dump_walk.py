"""Trace AutoMaskSegment2's Y-axis threshold walk (0x125d0fc..0x125d188).

Per iteration: the sweep (0x125d124..0x125d13c) accumulates the row
sums until the threshold; the bp at 0x125d140 (post-sweep, pre-drain)
dumps the state, and the bp at 0x125d168 (post-drain) dumps the
drain's result. The register map (from the disassembly):

  x14 = the sweep index, x16 = the accumulated sum,
  w9  = the threshold, w12/x12 = the drain index (starts start-1),
  w15 = the drain counter (0 - drained), w17 = the sweep counter,
  w21/w10/w11 = the collected edges, w8 = the interval end,
  x21 = the interval start, w11 = the width.

Callbacks must be module-level functions; never call dict() inside.
"""
import lldb

SLIDE = [None]
HITS = [0]
MAX_HITS = 5000

POST_SWEEP = 0x125d140
POST_DRAIN = 0x125d168


def _regs(frame):
    out = {}
    for n in ("x14", "x16", "x9", "x12", "x15", "x17", "x21",
              "x10", "x11", "x13", "x8", "x19"):
        r = frame.FindRegister(n)
        out[n] = r.GetValueAsUnsigned() if r is not None and r.IsValid() else None
    return out


def _fmt(regs):
    return " ".join("%s=%d" % (k, v if v is not None and v < (1 << 31) else v)
                    for k, v in regs.items())


def on_anchor(frame, bp_loc, dict_):
    pc = frame.GetPC()
    slide = pc - 0x125b4d4
    if SLIDE[0] is None:
        SLIDE[0] = slide
        target = frame.GetThread().GetProcess().GetTarget()
        for name, off in (("post_sweep", POST_SWEEP), ("post_drain", POST_DRAIN)):
            bp = target.BreakpointCreateByAddress(slide + off)
            bp.SetScriptCallbackFunction("dump_walk.on_%s" % name)
            print("[walk] %s at 0x%x" % (name, slide + off))
    return False


def on_post_sweep(frame, bp_loc, dict_):
    if HITS[0] >= MAX_HITS:
        return False
    regs = _regs(frame)
    print("[walk] SWEEP #%d %s" % (HITS[0], _fmt(regs)))
    HITS[0] += 1
    return False


def on_post_drain(frame, bp_loc, dict_):
    if HITS[0] >= MAX_HITS:
        return False
    regs = _regs(frame)
    print("[walk] DRAIN #%d %s" % (HITS[0], _fmt(regs)))
    HITS[0] += 1
    return False


def __lldb_init_module(dbg, dict_):
    pass
