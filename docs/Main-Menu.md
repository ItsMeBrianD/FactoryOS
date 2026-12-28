# Main computer terminal menu

The main computer's own screen is a colour menu (`views/term_menu.lua`). It runs
alongside the monitors, so the factory keeps running while you use it. You can click
rows and buttons, use Up/Down + Enter, press a row's letter, or go back with Backspace
or `< Back`. The top menu, in order:

| Key | Section | What it does |
|---|---|---|
| **S** | Status | Live overview: computer id/label, version, uptime, modem + rednet, GPS, monitors, stock ticker, devices, buildings online/offline, low-stock count, machine health |
| **F** | Factory | Name, factory id, key fingerprint, protocol, dropped messages. **N** rename (nothing needs re-pairing), **K** new key (asks first) |
| **C** | Config | **H** Health gauges, **L** Low-stock alerts + sound, **A** Actions, **D** Addresses |
| **B** | Buildings | Every node with online state and when it was last seen. Pick one for details or **Forget**. Rename a building on the node itself (N). Miners are listed below the buildings; pick one to forget it. |
| **P** | Remotes | Pocket remotes: name, id, last seen, version. Pick one to **N** rename (the pocket relabels itself on its next check-in) or **F** forget. |
| **I** | Installer disk | Each drive and what's in it. Pick one to (re)write the installer, or to (re)install a pocket remote. |
| **M** | Monitors | Each monitor's page, size and text scale. Pick one to change its page, or use **+** / **-** / **A** for the text size and **I** to identify it. **I** on the list identifies all. |
| **G** | GPS | **H** GPS hosts: remove a host by clicking it or with **R**, or by id with **#**. **E** Map entities. **P** Main position (with offset). |
| **R** | Data | **Reset all data**. It asks twice. It is *only* here, not on monitors, the pocket or the network. |
| **O** | Logs | `logs/latest.log`, scrollable and live |
| **X** | Peripherals | Add-on mods (Advanced Peripherals, Tom's Peripherals): installed or not and how it was found (pick to cycle Auto / On / Off), attached blocks, optional features (pick to switch off / on). **R** rescan, **F** forget detected mods, **T** test chat message. See [Advanced Peripherals](Advanced-Peripherals). |
| **Y** | System | **U** check for update, **G** GitHub updates, **P** print the [guidebook](Guidebook), **R** reboot, **X** exit to shell (asks first) |

**A**, **D**, **H** and **L** also work straight from the top menu. The auto-updater
waits while an editor is open, for at most 5 minutes.

**Editors** (`ui/*_editor.lua`) are mouse-first. Lists of items, addresses or gauges open a
type-to-filter **picker** (`ui/picker.lua`). Numbers open a **number field**
(`ui/number_field.lua`): type digits, click - / +, use the scroll wheel, Enter = OK,
Backspace = cancel.
- **Actions:** click a row to edit. **N** new, **R** run, **E** edit, **D** delete, **U**/**J** move.
  In the form, click a field or press its letter: K kind, I item, N count/crafts, R recipe,
  O output, A address, L label, V via, P keep, E every. **S** saves, **X** cancels.
- **Addresses:** **A** add, **R** rename, **D** delete, **F** toggle default, **I** import
  from a Create clipboard in a chest touching main. Lines starting with `#` are used if any.
- **Alerts:** **A** add, **E** edit, **D** delete, **M** mute/unmute, **T** test sound.
  A threshold of 0 removes the alert.
- **Health:** click a line for its page: name, ignore, always on, min RPM, link with another
  gauge, unlink, forget. On the list: **R** rename, **S** min RPM, **L** link,
  **T** test sound, and the keys **I** ignore, **W** always on, **U** unlink, **F** forget.

More on each area: [Actions](Actions), [Alerts and sound](Alerts-and-Sound), [Health and GPS](Health-and-GPS), [Monitors](Monitors), [Reset all data](Reset-All-Data), [Install and updates](Updates).
