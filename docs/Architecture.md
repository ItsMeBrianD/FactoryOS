# Architecture

```
install.lua                 one-line GitHub installer for main (not installed itself)
startup.lua                 pocket -> apps/pocket.lua, else update boot guard + apps/main.lua
factoryos/
  apps/
    main.lua                main computer: services, monitors, network, terminal menu
    pocket.lua              pocket remote
    glasses.lua             smart glasses overlay (same file set as the pocket)
    pocket_update.lua       pocket recovery: re-fetch code from main
    node.lua                building node
    gps_host.lua            GPS host
    vein.lua                vein mining turtle: screen, reports to main
    miner.lua               tracked miner: drives it, reports to main
  core/
    app.lua                 event loop: on(event), every(s), after(s), invalidate
    auth.lua                factory key, sign / verify, "Not paired" screen
    sha256.lua              pure-Lua SHA-256 + HMAC
    config.lua              /factoryos/config/<name>.cfg load/save with defaults
    devices.lua             peripheral auto-detect (kinds + scoring)
    log.lua                 levelled file logger
    net.lua                 rednet Server / Client (hello, sub, signing)
    protocol.lua            message shapes + the op / topic reference
    nodefiles.lua           node / GPS / miner file set, manifests, checksums
    pocketfiles.lua         pocket file set (FILES + require closure)
    nodesync.lua            pull changed code from main (sets node / pocket)
    pocketlink.lua          pocket heartbeat + code sync
    position.lua            GPS / typed position with offset
    updater.lua             VERSION watcher -> reboot
    ghupdate.lua            GitHub update files: which repo paths install, stage, swap, roll back
    util.lua                helpers
  adapters/                 thin wrappers over mod peripherals (METHODS tables)
    stock_ticker.lua  requester.lua  kinetic.lua  speaker.lua  clipboard.lua  glasses.lua
  services/                 state + logic, no drawing
    stock.lua               snapshots + trends
    history.lua             tiered stock history on disk
    actions.lua             actions, address book, runs, orders
    craft.lua               recipe helpers for craft actions
    alerts.lua              low-stock thresholds
    sound.lua               named cues
    health.lua              gauge polling, lines, alerts
    gps.lua                 GPS hosts, non-blocking locate, status
    nodes.lua               building registry + remote gauges
    building.lua            node side: gauges, ticker, packagers
    flow.lua                node side: per-minute in/out buckets
    fuel.lua                node side: fuel tanks, time left
    generators.lua          node side: switches generators by network stress
    map.lua                 map entities
    block_finder.lua        smart glasses: ores and other blocks from a Geo Scanner
    prospector.lua          smart glasses: ore-rich chunks (counts per chunk)
    remotes.lua             pocket remote registry
    provision.lua           installer floppies + pocket installs
    codeserver.lua          serves code.manifest / code.file
    miners.lua              main: miners and their reports
    vein_miner.lua          vein miner: the job, depot, digging, restarts
    vein_map.lua            vein miner: known blocks, what may be dug, where next, ways
    vein_body.lua           vein miner: moves the turtle and keeps track of where it is
    miner_drive.lua         miner: controls -> track and drill speeds
    miner_motors.lua        miner: speed controllers, gearshifts with track brakes, clutch, transmission
    miner_controls.lua      miner: cable bus inputs
    miner_sensors.lua       miner: cargo, fuel, stress, tilt, warnings
    tunnel_hold.lua         miner: steering that stays on the block grid
    suspension.lua          miner: suspension advice
    github.lua              main: check GitHub for new commits, download, apply
    reset.lua               reset all data + node reset token
    api.lua                 binds services to network ops
  ui/                       drawing + input
    screen.lua              double-buffered monitor/terminal, hit-testing
    scale.lua               auto text scale
    theme.lua  tabs.lua  list.lua  chart.lua  map_draw.lua  node_status.lua
    pages.lua               monitor page registry
    displays.lua            multi-monitor manager, picker, identify, display.* ops
    menu.lua                terminal menu widgets (page, confirm, prompt, message)
    menu_registry.lua       terminal menu sections / entries
    factory_menu.lua  remotes_menu.lua  map_menu.lua  github_menu.lua   registered menu sections
    action_editor.lua  alert_editor.lua  health_editor.lua  gps_editor.lua
    picker.lua  number_field.lua  recipe_grid.lua          editor widgets
    pocket_shell.lua  pocket_menu.lua  pocket_pages.lua    pocket frame, menu, page registry
    vein_setup.lua          vein miner: setup page
    miner_setup.lua         miner: setup page, tracks, drill and desk controls
    generator_setup.lua     node: generator setup page
    hud.lua                 smart glasses: corner display + markers (what to show)
    overlay.lua             smart glasses: sends only changes to the Overlay Module
    glasses_settings.lua    smart glasses: settings on their own screen
    glasses_finder.lua      smart glasses: block finder page (what to look for, colors, glow)
    glasses_prospect.lua    smart glasses: prospecting page (which ores, how rich)
  views/
    pages.lua               registers the monitor pages
    stock_view  actions_view  health_view  buildings_view  map_view  miners_view  chart_view  system_view
    term_menu.lua           main's terminal menu (built-in sections)
    pocket_pages.lua        registers the pocket pages
    pocket_stock  pocket_order  pocket_actions  pocket_runlist  pocket_buildings
    pocket_map  pocket_health  pocket_alerts  pocket_net
    pocket_runs.lua         pocket send bar / run tracking (not a page)
  installer/disk_startup.lua  network installer written to floppies
  tools/probe.lua  tools/clipboard.lua  diagnostics
```

Conventions:
- Modules load with `require("core.devices")`. Each app sets `package.path` from its own
  location.
- Never hard-code sides. Register a kind in `core/devices.lua` and call
  `devices.find(kind, cfg.override)`.
- Use `false` for "auto" in config defaults.
