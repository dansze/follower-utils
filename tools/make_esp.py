#!/usr/bin/env python3
"""Generate FollowerUtils.esp — a minimal TES3 (Morrowind-era) content file.

Creates four dialogue topics:
  * "Follower Stats" — two responses: FollowerStatsInfo (condition global
    `FUFollowerTarget >= 1`, triggers the auto-calc stats report) and
    FollowerStatsRefusal (unconditional fallback).
  * "Tell me about yourself" / "Teach me a spell" / "Fund my training" — one
    response each, gated on global `FUFollowerTarget >= 1` with no fallback.
  * GLOB record `FUFollowerTarget` (short, 0) — runtime gate toggled by the
    Lua mod (global.lua onActivate) from Follower Detection Util state when
    the player activates an NPC. Topic conditions are re-evaluated every time
    the topic list is built, so the toggle takes effect per conversation.

Layout verified against Morrowind.esm and OpenMW's esm3 loaders
(loaddial.cpp / loadinfo.cpp / dialoguecondition.cpp / variantimp.cpp).

Usage: python3 tools/make_esp.py [OUTPUT.esp] [--master NAME] [--master-size N]
"""
import argparse
import os
import struct

# Runtime gate: 1 while the player is talking to a detected follower.
GLOBAL_ID = "FUFollowerTarget"

TOPIC_ID = "Follower Stats"
INFO_REPORT = "FollowerStatsInfo"
INFO_REFUSAL = "FollowerStatsRefusal"
REPORT_TEXT = "You ask me about my abilities."
REFUSAL_TEXT = "I am not your companion."

# New feature topics: (topic text, INFO id, NPC line). Each is a single INFO
# gated on global FUFollowerTarget Ge 1, no fallback — the topic only shows
# while the gate is set (player talking to a detected follower).
FEATURE_TOPICS = [
    ("Tell me about yourself", "FollowerUtilsInspect", "You ask about your companion."),
    ("Teach me a spell", "FollowerUtilsTeach", "You offer to teach the companion a spell."),
    ("Fund my training", "FollowerUtilsTrain", "You offer to fund the companion's training."),
]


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


def target_condition():
    """SCVR rule (Global FUFollowerTarget Ge 1) + INTV value.

    Rule bytes: index '0', function '2' (global var), type 's' (short),
    marker 'X', comparison '3' (Ge) — per esm3/dialoguecondition.cpp.
    """
    return sub("SCVR", b"02sX3" + GLOBAL_ID.encode("ascii")) + sub("INTV", struct.pack("<i", 1))


def glob_record():
    """GLOB record: NAME + FNAM type marker + FLTV value.

    OpenMW's esm3 loader (loadglob.cpp / variant.cpp) reads globals as a
    typed variant: FNAM HString ('s'/'l'/'f') then the value in FLTV as a
    float — not the legacy TES3 DATA subrecord.
    """
    return record(
        "GLOB",
        sub("NAME", s(GLOBAL_ID)),
        sub("FNAM", b"s\x00"),
        sub("FLTV", struct.pack("<f", 0.0)),
    )


def build(master, master_size):
    data12 = struct.pack("<iibbbx", 0, 0, -1, -1, -1)  # type=0, disp=0, rank/gender/pcrank=-1
    n_records = 1 + 1 + 2 + len(FEATURE_TOPICS) * 2 + 1  # TES3 + DIAL_ + 2x INFO + per topic + GLOB

    # --- TES3 header record: HEDR + MAST/DATA ---
    hedr = struct.pack("<fI", 1.6, 0)  # version, type (0=ESP, 1=ESM)
    hedr += b"Follower Utils".ljust(32, b"\x00")
    hedr += b"Adds companion dialogue topics for the Follower Utils mod.".ljust(256, b"\x00")
    hedr += struct.pack("<I", n_records)
    # MAST DATA is 8 bytes in vanilla-format files (u32 size + u32 zero)
    tes3 = record("TES3", sub("HEDR", hedr), sub("MAST", s(master)), sub("DATA", struct.pack("<II", master_size, 0)))

    # --- DIAL_: "Follower Stats" topic, type 0 ---
    dial = record("DIAL", sub("NAME", s(TOPIC_ID)), sub("DATA", b"\x00"))

    # --- INFO: report, gated on Local companion >= 1 ---
    info_report = record(
        "INFO",
        sub("INAM", s(INFO_REPORT)),
        sub("PNAM", s(TOPIC_ID)),
        sub("NNAM", s(INFO_REFUSAL)),
        sub("DATA", data12),
        sub("NAME", s(REPORT_TEXT)),
        target_condition(),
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

    out = tes3 + dial + info_report + info_refusal
    for topic, info_id, text in FEATURE_TOPICS:
        out += record("DIAL", sub("NAME", s(topic)), sub("DATA", b"\x00"))
        out += record(
            "INFO",
            sub("INAM", s(info_id)),
            sub("PNAM", s(topic)),
            sub("NNAM", b"\x00"),  # end of chain
            sub("DATA", data12),
            sub("NAME", s(text)),
            target_condition(),
        )
    out += glob_record()
    return out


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

    n = len(FEATURE_TOPICS)
    expected = ["TES3", "DIAL", "INFO", "INFO"] + [x for _ in FEATURE_TOPICS for x in ("DIAL", "INFO")] + ["GLOB"]
    assert [r[0] for r in recs] == expected, recs
    assert recs[1][1] == ["NAME", "DATA"]
    assert recs[2][1] == ["INAM", "PNAM", "NNAM", "DATA", "NAME", "SCVR", "INTV"]
    assert recs[3][1] == ["INAM", "PNAM", "NNAM", "DATA", "NAME"]
    for k in range(n):
        assert recs[4 + 2 * k][1] == ["NAME", "DATA"]
        assert recs[5 + 2 * k][1] == ["INAM", "PNAM", "NNAM", "DATA", "NAME", "SCVR", "INTV"]
    # HEDR record count matches (subheader 8 + version 4 + type 4 + name 32 + desc 256)
    assert struct.unpack_from("<I", blob, blob.find(b"HEDR") + 8 + 4 + 4 + 32 + 256)[0] == len(recs)
    # SCVR rule + INTV value sanity: rule then INTV 4CC + u32 size + i32 value
    rule = b"02sX3" + GLOBAL_ID.encode("ascii")
    assert blob.count(rule) == n + 1, "missing target condition rules"
    i = blob.find(rule)
    assert blob[i + len(rule) : i + len(rule) + 4] == b"INTV", "INTV must follow the SCVR rule"
    assert struct.unpack_from("<i", blob, i + len(rule) + 8)[0] == 1, "INTV value must be 1"
    # GLOB record: short type marker, zero float value
    g = recs[-1]
    assert g[0] == "GLOB" and g[1] == ["NAME", "FNAM", "FLTV"], g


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
