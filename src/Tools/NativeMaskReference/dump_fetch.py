"""Log every AutoMaskGetRGB16 call's integer args (the fetch box) and
the buffer/count args, plus the caller's PC, during the auto-mask
stroke. The goal: pin BuildHist's fetch geometry (the padded stroke
bbox?) and the sample counts.

Callbacks must be module-level functions; never call dict() inside.
"""
import lldb

HITS = [0]
MAX = 40


def _r(frame, n):
    reg = frame.FindRegister(n)
    return reg.GetValueAsUnsigned() if reg is not None and reg.IsValid() else None


def on_fetch(frame, bp_loc, dict_):
    if HITS[0] >= MAX:
        return False
    args = {n: _r(frame, n) for n in ("x0", "x1", "x2", "x3", "x4", "x5", "x6")}
    pc = frame.GetPC()
    # the caller
    caller = "?"
    thread = frame.GetThread()
    if thread.GetNumFrames() > 1:
        c = thread.GetFrameAtIndex(1)
        caller = "%s + %d" % (c.GetPCAddress(), c.GetPC() & 0xffffff)
    print("[fetch] #%d box=(%d,%d,%d,%d) buf=0x%x cnt=%d this=0x%x caller~0x%x" % (
        HITS[0], args["x1"], args["x2"], args["x3"], args["x4"],
        args["x5"], args["x6"], args["x0"], pc & 0xffffff))
    HITS[0] += 1
    return False


def on_anchor(frame, bp_loc, dict_):
    target = frame.GetThread().GetProcess().GetTarget()
    bp = target.BreakpointCreateByName("_ZNK8CDrawBuf16AutoMaskGetRGB16EiiiiPti")
    bp.SetScriptCallbackFunction("dump_fetch.on_fetch")
    print("[fetch] armed, %d locations" % bp.GetNumLocations())
    return False


def __lldb_init_module(dbg, dict_):
    pass
