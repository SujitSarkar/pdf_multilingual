# Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
"""Builds the synthetic CFF test fonts used by test/pdf.

  test/fonts/TestCFF-Regular.otf     name-keyed CFF, local + global subrs
  test/fonts/TestCFFCID-Regular.otf  CID-keyed CFF (ROS, FDArray, FDSelect)
                                     whose charset maps GID n -> CID n + 100,
                                     so CID != GID in the source font
  test/fonts/TestCFF2-Regular.otf    CFF2 outlines (non-variable)

All glyphs are simple geometric shapes drawn here; the fonts are our own
work. Run with a Python that has fontTools:

  $(head -1 $(which ttx) | cut -c3-) tool/make_cff_fixture.py
"""

import os
import sys

from fontTools.cffLib import (
    CharStrings,
    FDArrayIndex,
    FDSelect,
    FontDict,
    GlobalSubrsIndex,
    SubrsIndex,
)
from fontTools.cffLib.CFF2ToCFF import convertCFF2ToCFF
from fontTools.fontBuilder import FontBuilder
from fontTools.misc.psCharStrings import T2CharString
from fontTools.pens.t2CharStringPen import T2CharStringPen

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "test", "fonts")

UPEM = 1000
ASC = 800
DESC = -200

# glyph name -> (advance, list of polygons)
SHAPES = {
    ".notdef": (500, [[(50, 0), (450, 0), (450, 700), (50, 700)],
                      [(100, 50), (100, 650), (400, 650), (400, 50)]]),
    "space": (250, []),
    "A": (600, [[(20, 0), (300, 700), (580, 0)]]),
    "B": (600, [[(60, 0), (540, 0), (540, 700), (60, 700)]]),
    "C": (600, [[(60, 0), (540, 0), (540, 150), (210, 150), (210, 550),
                 (540, 550), (540, 700), (60, 700)]]),
    "D": (600, [[(60, 0), (400, 0), (540, 350), (400, 700), (60, 700)]]),
    "H": (600, [[(60, 0), (180, 0), (180, 300), (420, 300), (420, 0),
                 (540, 0), (540, 700), (420, 700), (420, 420), (180, 420),
                 (180, 700), (60, 700)]]),
    "O": (650, [[(60, 350), (325, 0), (590, 350), (325, 700)]]),
    "acute": (0, [[(-250, 750), (-150, 750), (-50, 900), (-150, 900)]]),
}
# Glyphs whose outlines are built from subroutines instead of the pen.
SUBR_GLYPHS = ["E", "F"]
CMAP = {
    0x20: "space", 0x41: "A", 0x42: "B", 0x43: "C", 0x44: "D", 0x45: "E",
    0x46: "F", 0x48: "H", 0x4F: "O", 0x301: "acute",
}
GLYPH_ORDER = [".notdef", "space", "A", "B", "C", "D", "E", "F", "H", "O",
               "acute"]


def draw(polys, advance, cff2=False):
    pen = T2CharStringPen(None if cff2 else advance, None, CFF2=cff2)
    for poly in polys:
        pen.moveTo(poly[0])
        for p in poly[1:]:
            pen.lineTo(p)
        pen.closePath()
    return pen.getCharString()


def subr_programs():
    # local subr 0: a 300x300 square at the current point (ends with return)
    local = [300, 0, "rlineto", 0, 300, "rlineto", -300, 0, "rlineto",
             "return"]
    # global subr 0: a 300x100 bar, then endchar
    glob = [300, 0, "rlineto", 0, 100, "rlineto", -300, 0, "rlineto",
            "endchar"]
    # bias for fewer than 1240 subrs is 107
    e = [600, 150, 200, "rmoveto", -107, "callsubr", "endchar"]  # E
    f = [600, 150, 300, "rmoveto", -107, "callgsubr"]  # F
    return local, glob, e, f


def base_builder(family, cff2=False):
    fb = FontBuilder(UPEM, isTTF=False)
    fb.setupGlyphOrder(GLYPH_ORDER)
    fb.setupCharacterMap(CMAP)
    advances = {}
    charstrings = {}
    for name in GLYPH_ORDER:
        if name in SUBR_GLYPHS:
            advances[name] = 600
            continue
        adv, polys = SHAPES[name]
        advances[name] = adv
        charstrings[name] = draw(polys, adv, cff2)
    return fb, advances, charstrings


def finish(fb, advances, family, style="Regular"):
    metrics = {}
    for name in GLYPH_ORDER:
        metrics[name] = (advances[name], 0)
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=ASC, descent=DESC)
    fb.setupNameTable({"familyName": family, "styleName": style})
    fb.setupOS2(sTypoAscender=ASC, sTypoDescender=DESC, usWinAscent=ASC,
                usWinDescent=-DESC, sCapHeight=700, sxHeight=500)
    fb.setupPost()


def make_name_keyed(path):
    family = "TestCFF"
    fb, advances, charstrings = base_builder(family)
    local, glob, e, f = subr_programs()
    charstrings["E"] = T2CharString(program=e)
    charstrings["F"] = T2CharString(program=f)
    fb.setupCFF(family + "-Regular", {"FullName": family + " Regular"},
                charstrings, {})
    cff = fb.font["CFF "].cff
    top = cff.topDictIndex[0]
    subrs = SubrsIndex()
    subrs.append(T2CharString(program=local))
    top.Private.Subrs = subrs
    gsubrs = cff.GlobalSubrs
    gsubrs.append(T2CharString(program=glob))
    # Make the charstrings see the subrs when fontTools recalculates bounds.
    for name in SUBR_GLYPHS:
        cs = top.CharStrings[name]
        cs.private = top.Private
        cs.globalSubrs = gsubrs
    finish(fb, advances, family)
    fb.save(path)


def make_cff2(path, two_fds=False):
    family = "TestCFF2"
    fb, advances, charstrings = base_builder(family, cff2=True)
    # CFF2 charstrings carry no width and no endchar.
    charstrings["E"] = draw([[(150, 200), (450, 200), (450, 500),
                              (150, 500)]], 600, True)
    charstrings["F"] = draw([[(150, 300), (450, 300), (450, 400),
                              (150, 400)]], 600, True)
    if two_fds:
        fb.setupCFF2(charstrings, fdArrayList=[{}, {"BlueValues": [0, 10]}])
        top = fb.font["CFF2"].cff.topDictIndex[0]
        sel = FDSelect()
        # Odd GIDs use Font DICT 1, even ones Font DICT 0.
        sel.gidArray = [n % 2 for n in range(len(GLYPH_ORDER))]
        top.FDSelect = sel
        top.CharStrings.fdSelect = sel
    else:
        fb.setupCFF2(charstrings)
    finish(fb, advances, family)
    fb.save(path)


def make_cid_keyed(path, tmp_path):
    from fontTools.ttLib import TTFont

    family = "TestCFFCID"
    make_cff2(tmp_path, two_fds=True)
    font = TTFont(tmp_path)
    font.ensureDecompiled()
    names_before = font.getGlyphOrder()
    cmap_before = {k: v for k, v in font.getBestCmap().items()}
    metrics_before = dict(font["hmtx"].metrics)
    convertCFF2ToCFF(font)
    cff = font["CFF "].cff
    top = cff.topDictIndex[0]
    assert hasattr(top, "ROS"), "conversion did not produce a CID-keyed CFF"
    # Give glyphs CIDs that differ from their GIDs (GID n -> CID n + 100),
    # so a consumer that confuses the two renders the wrong glyphs.
    order = top.charset
    new_names = [".notdef"] + ["cid%05d" % (n + 100) for n in range(1, len(order))]
    rename = dict(zip(order, new_names))
    by_gid = dict(zip(names_before, new_names))
    cs = top.CharStrings
    cs.charStrings = {rename[k]: v for k, v in cs.charStrings.items()}
    top.charset = new_names
    top.CIDCount = len(order) + 100
    font.setGlyphOrder(new_names)
    font["post"].formatType = 3.0
    for sub in font["cmap"].tables:
        sub.cmap = {k: by_gid[v] for k, v in cmap_before.items()}
    font["hmtx"].metrics = {by_gid[k]: v for k, v in metrics_before.items()}
    cff.fontNames = [family + "-Regular"]
    for rec in font["name"].names:
        rec.string = rec.toUnicode().replace("TestCFF2", family)
    font.save(path)
    os.remove(tmp_path)


def main():
    os.makedirs(OUT, exist_ok=True)
    make_name_keyed(os.path.join(OUT, "TestCFF-Regular.otf"))
    cff2 = os.path.join(OUT, "TestCFF2-Regular.otf")
    make_cff2(cff2)
    make_cid_keyed(os.path.join(OUT, "TestCFFCID-Regular.otf"),
                   os.path.join(OUT, "_tmp_cid_source.otf"))
    print("wrote fixtures to", os.path.normpath(OUT))


if __name__ == "__main__":
    sys.exit(main())
