#!/usr/bin/env python3
"""Build Demo_Framebuffer_Memory.mif from a 20x10 character welcome message.

Each character is one 12-byte glyph from font2mif/ter-u12n.raw, stored as a
96-bit little-endian value in the low bits of the 108-bit ROM word.
"""

import argparse
from pathlib import Path

WIDTH = 108
DEPTH = 256
ROWS = 20
COLS = 10

DEFAULT_WELCOME = """\
  WELCOME
   TO THE
   ONFI
  COMMAND
  DISPLAY
   DEMO

   PAGE
    UP
   DOWN

   DRAW
   RESET

   FONT
 TER U12N

   2026


"""


def main():
    script_dir = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-i", "--input",
        type=Path,
        default=script_dir.parent / "font2mif" / "ter-u12n.raw",
        help="raw 8x12 font file",
    )
    parser.add_argument(
        "-o", "--output",
        type=Path,
        default=script_dir / "Demo_Framebuffer_Memory.mif",
        help="output MIF file",
    )
    parser.add_argument(
        "-m", "--message",
        default=DEFAULT_WELCOME,
        help="welcome message: 20 lines of 10 characters",
    )
    args = parser.parse_args()

    lines = args.message.splitlines()
    if len(lines) != ROWS or any(len(line) != COLS for line in lines):
        parser.error(f"welcome message must be exactly {ROWS} lines of {COLS} characters")

    raw = args.input.read_bytes()
    glyphs = []
    for row in lines:
        for char in row:
            code = ord(char)
            if not 0x20 <= code <= 0x7E:
                parser.error(f"unsupported character {char!r}")
            index = code - 31
            slice_ = raw[index * 12 : (index + 1) * 12]
            if len(slice_) != 12:
                parser.error(f"font has no glyph for {char!r}")
            glyphs.append(int.from_bytes(slice_, "little"))

    with args.output.open("w") as out:
        print(
            f"""\
WIDTH={WIDTH};
DEPTH={DEPTH};
ADDRESS_RADIX=DEC;
DATA_RADIX=HEX;

CONTENT BEGIN
""",
            file=out,
        )
        for addr, glyph in enumerate(glyphs):
            print(f"    {addr:03d} : {glyph:024X};", file=out)
        print(file=out)
        print(f"    [{len(glyphs)}..{DEPTH - 1}] : 0;", file=out)
        print(file=out)
        print("END;", file=out)


if __name__ == "__main__":
    main()
