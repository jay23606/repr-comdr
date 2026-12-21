# Board data 250469: CERN Open Hardware Licence v1.2

The files in this folder (`pads.json`, `copper.json`) are derived from **C64C 250469 KiCAD Replica** by **bwack**:

- Source: https://github.com/bwack/C64C-250469-KiCAD-Replica
  (`C64-250469-KiCad.kicad_pcb`, "Replica of 250469 REV.4", rev 1.1, 2023-05-17)
- Licence: CERN Open Hardware Licence v1.2,
  https://ohwr.org/cernohl (full text in the source repository's `LICENSE`)

Modifications: geometry extracted with `tools/kicad_board.py` (board outline,
footprint positions, pads with drills and net names; copper tracks with arcs
cut into straight pieces, filled zones, vias; coordinates moved to the
game's board frame, origin at the top-left corner of the outline). No other
change to the design.

These files are distributed under the CERN OHL v1.2, unlike the rest of the
repository (MIT). Anyone who modifies and distributes them must keep this
notice, state the changes and share the result under the CERN OHL v1.2.
