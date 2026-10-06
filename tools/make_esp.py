#!/usr/bin/env python3
"""Generate FollowerUtils.esp — a minimal TES3 (Morrowind-era) content file.

Creates one dialogue topic, "Follower Stats", with two responses:
  * FollowerStatsInfo    — condition `Local companion >= 1`; when it fires, the
                           Lua mod (scripts/follower-utils/player.lua) shows the
                           auto-calc stats report.
  * FollowerStatsRefusal — unconditional fallback line for non-companions.

Layout verified against Morrowind.esm and OpenMW's esm3 loaders
(loaddial.cpp / loadinfo.cpp / dialoguecondition.cpp / variantimp.cpp).

Usage: python3 tools/make_esp.py [OUTPUT.esp] [--master NAME] [--master-size N]
"""
import argparse
import os
import struct

TOPIC_ID = "Follower Stats"
INFO_REPORT = "FollowerStatsInfo"
INFO_REFUSAL = "FollowerStatsRefusal"
REPORT_TEXT = "You ask me about my abilities."
REFUSAL_TEXT = "I am not your companion."


def sub(name, payload):
    """Subrecord: 4CC + u32 size + payload (vanilla files have no padding)."""
    return name.encode("ascii") + struct.pack("<I", len(payload)) + payload


def s(text):
    """NUL-terminated string payload (vanilla string convention)."""
    return text.encode("utf-8") + b"\x00"


def record(name, *subs):
    """Record: 4CC + u32 size + u32(0) + u32 flags(0) + subrecords."""
    body = b"".join(subs)
    return name.encode("ascii") + struct.pack("<III", len(body), 0, 0) + body


def build(master, master_size):
    # --- TES3 header record: HEDR + MAST/DATA ---
    hedr = struct.pack("<fI", 1.6, 0)  # version, type (0=ESP, 1=ESM)
    hedr += b"Follower Utils".ljust(32, b"\x00")
    hedr += b"Adds a Follower Stats topic to companion dialogue.".ljust(256, b"\x00")
    hedr += struct.pack("<I", 3)  # record count (DIAL_ + 2x INFO)
    # MAST DATA is 8 bytes in vanilla-format files (u32 size + u32 zero)
    tes3 = record("TES3", sub("HEDR", hedr), sub("MAST", s(master)), sub("DATA", struct.pack("<II", master_size, 0)))

    # --- DIAL_: topic, type 0 ---
    dial = record("DIAL", sub("NAME", s(TOPIC_ID)), sub("DATA", b"\x00"))

    data12 = struct.pack("<iibbbx", 0, 0, -1, -1, -1)  # type=0, disp=0, rank/gender/pcrank=-1

    # --- INFO: report, gated on Local companion >= 1 ---
    info_report = record(
        "INFO",
        sub("INAM", s(INFO_REPORT)),
        sub("PNAM", s(TOPIC_ID)),
        sub("NNAM", s(INFO_REFUSAL)),
        sub("DATA", data12),
        sub("NAME", s(REPORT_TEXT)),
        sub("SCVR", b"03sX3companion"),  # index 0, Local, short, Ge(3), var "companion"
        sub("INTV", struct.pack("<i", 1)),
    )

    # --- INFO: refusal, unconditional fallback ---
    info_refusal = record(
        "INFO",
        sub("INAM", s(INFO_REFUSAL)),
        sub("PNAM", s(TOPIC_ID)),
        sub("NNAM", b"\x00"),  # end of chain
        sub("DATA", data12),
        sub("NAME", s(REFUSAL_TEXT)),
    )

    return tes3 + dial + info_report + info_refusal


def verify(blob):
    """Structural self-check: walk records/subs, assert expected shape."""
    off = 0
    recs = []
    while off < len(blob):
        name = blob[off : off + 4].decode("ascii")
        size = struct.unpack_from("<I", blob, off + 4)[0]
        assert struct.unpack_from("<II", blob, off + 8) == (0, 0), "bad record header"
        subs = []
        o = off + 16
        end = o + size
        while o < end:
            sn = blob[o : o + 4].decode("ascii")
            ss = struct.unpack_from("<I", blob, o + 4)[0]
            assert o + 8 + ss <= end, f"sub {sn} overruns record"
            subs.append(sn)
            o += 8 + ss
        assert o == end, f"record {name} size mismatch"
        recs.append((name, subs))
        off = end

    assert [r[0] for r in recs] == ["TES3", "DIAL", "INFO", "INFO"], recs
    assert recs[1][1] == ["NAME", "DATA"]
    assert recs[2][1] == ["INAM", "PNAM", "NNAM", "DATA", "NAME", "SCVR", "INTV"]
    assert recs[3][1] == ["INAM", "PNAM", "NNAM", "DATA", "NAME"]
    # SCVR rule + INTV value sanity: rule(14) then INTV 4CC + u32 size + i32 value
    i = blob.find(b"03sX3companion")
    assert i != -1, "missing companion condition rule"
    assert blob[i + 14 : i + 18] == b"INTV", "INTV must follow the SCVR rule"
    assert struct.unpack_from("<i", blob, i + 22)[0] == 1, "INTV value must be 1"


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("output", nargs="?", default="FollowerUtils.esp")
    ap.add_argument("--master", default="Morrowind.esm")
    ap.add_argument("--master-size", type=int, default=None, help="bytes; probed from common locations if omitted")
    args = ap.parse_args()

    size = args.master_size
    if size is None:
        for cand in (
            os.path.expandvars(r"%PROGRAMFILES%\Bethesda Softworks\Morrowind\Data Files\%s"),
            os.path.expanduser("~/.local/share/Steam/steamapps/common/Morrowind/Data Files/%s") % args.master,
            os.path.expanduser("~/Morrowind/Data Files/%s") % args.master,
        ):
            if os.path.isfile(cand):
                size = os.path.getsize(cand)
                break
        size = size or 0

    blob = build(args.master, size)
    verify(blob)
    with open(args.output, "wb") as f:
        f.write(blob)
    print(f"wrote {args.output} ({len(blob)} bytes, master={args.master!r} size={size})")


if __name__ == "__main__":
    main()
