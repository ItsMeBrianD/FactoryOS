# Actions and craft actions

## Actions
An action sends items from the Stock Ticker's network to a package address, for example
64 cobblestone to `crusher` (`services/actions.lua`, `config/actions.cfg`).
- Run one from a monitor (**Send**), the pocket (Actions), or the terminal editor (**R**).
  Set `every` to run it on a timer.
- Fields: `item`, `count`, `address`, `label`, `via`, `keep`, `every`.
  - `via`: `"ticker"` uses Stock Ticker `requestFiltered`, `"requester"` uses the first Redstone
    Requester, or give a requester's peripheral name.
  - `keep`: never take stock below this.
  - `every`: seconds between automatic runs. 0 = manual only.
- A send is done when the count stops falling for 12 s, or after 45 s if no drop is ever seen.
  Results show for 10 s (done) or 30 s (failed).
- Afterwards the ticker / requester is pointed back at `defaultAddress`, unless that is `false`.
- Hand edits to `actions.cfg` are picked up within about 3 s.

## Craft actions
`kind = "craft"`: a Redstone Requester orders a 3x3 recipe's ingredients as one package
that carries the recipe, so packager-fed Mechanical Crafters at `address` make the output
(`services/craft.lua`, `adapters/requester.lua`).
- Fields: `recipe` (9 slots, row by row, item id or `false`), `crafts` (1-256), `output`
  (display only), `address`, `label`, `via` (requester only), `every`.
- On run, the requester gets `setAddress`, then `setConfiguration("strict")`, then
  `setCraftingRequest(crafts, slots...)`, then `request()`. If stock shows an ingredient short,
  the action fails before sending ("need 12 Iron Ingot, have 3").
- Editor: Actions > New > Kind = craft > Recipe. This opens a clickable 3x3 grid
  (`ui/recipe_grid.lua`):
  - Pick a slot's item: click the slot, or press 1-9.
  - Clear a slot: right-click it, press X then 1-9, or press Delete on the highlighted slot.
  - F fills every slot, C clears all.
  - Enter = Done, Backspace = Cancel.
- Monitor rows read `Craft 4x Piston -> crafter` with a **Make** button.
