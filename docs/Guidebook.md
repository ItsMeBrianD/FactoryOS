# Printed guidebook

Main can print the [Quick reference](Quick-Reference) as an in-game book.

1. Attach a **printer** to main (touching it or on a wired modem).
2. Put **paper** and a **dye** (ink) in it. Each page uses one of each. The whole book is
   about 13 pages.
3. On main's terminal open **Y System > P Print guidebook**.
   - **A** prints every page.
   - **R** prints some pages: `5`, `3-7` or `12-` (page 12 to the end).
   - **C** continues a print that was stopped.
4. If paper or ink runs out, or the output tray is full, printing pauses and says what to
   fix. It carries on by itself once fixed, or when you press a key or click Resume.
   Backspace stops.
5. Bind it: put the printed pages and a **string** in a crafting grid to get Printed Pages,
   then add **leather** for a Printed Book. A book holds at most 16 pages.

The cover shows the factory name, the FactoryOS version and commit, and the day it was
printed, so you can tell when a book is out of date. Then come the contents and page
numbers on every page.

**Keeping it in sync:** the book is generated from the wiki pages listed in
`docs/guidebook.txt` (only player pages). After editing one, run
`lua scripts/build-guide.lua` from the repo root. `test/guidebook_test.lua` fails if the
generated `factoryos/guide/guide.lua` is out of date, if the book grows past 16 pages, or if
the Quick reference's main-menu keys don't match the real menu. Text between
`<!-- print:skip -->` and `<!-- /print:skip -->` stays on the wiki only.
