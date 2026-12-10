# MisBlocks

MisBlocks is an open-source 3D block-building editor and multiplayer game
client built with **Godot 4.7** and **GDScript**. It is the desktop/Android
side of the MisBlocks platform: players create worlds in the editor, publish
them through the website, and explore them together in the native client.

> **Status: alpha.** The project is under active development. Formats, APIs
> and gameplay behaviour may change between releases.

## Features

- Block editor with cube, wedge, sphere, cylinder and torus shapes.
- Materials, transparency, grouping, models, folders and a scene tree.
- Move / resize / rotate tools, snapping, Curve Maker, GapFill and CSG-style
  union/negate/separate operations.
- Undo/redo history and protection against saving an empty world over a
  non-empty project.
- **MisLua** scripting: a small Lua-like language with a game API for blocks,
  lights, sounds, text labels, click/touch detectors, physics, welds and values.
  Scripts can run locally on every client or only on the host/server.
- Play mode, chat, player list and multiplayer sessions (host/join and relay).
- Customizable avatar with hats, glasses, masks and back accessories.
- Native client for Windows, Linux and macOS, plus an Android MVP with touch
  controls, virtual joystick and deep links (`misblocks://`).
- Built-in update checks for the editor and the client.
- Distance/size-based LOD and adaptive 3D resolution for weaker devices.

The website and backend (accounts, publishing, moderation, economy and
payments) live in a separate repository and are not required for offline
editing.

## Requirements

- [Godot 4.7](https://godotengine.org/) (standard build, not .NET) for running
  the project from source.
- Windows, Linux or macOS for the desktop editor/client.
- Android SDK, JDK 17 and the Godot Android export templates for Android
  builds. Before the first Gradle export, run **Project → Install Android
  Build Template** in the Godot editor; the generated `android/build/`
  directory is not committed.

## Quick start

```bash
git clone <repository-url> MisBlocks
cd MisBlocks

# Open the editor
godot --path .

# Open the native client instead
godot --path . -- --client
```

The main scene is `Bootstrap.tscn`; it chooses the editor or the client based
on the `--client` argument.

### Exporting

Export presets are defined in `export_presets.cfg`:

- `GodotEngine` — Windows editor.
- `MisBlocks Linux`, `MisBlocks macOS` — editor packages.
- `MisBlocks Client`, `MisBlocks Client Linux`, `MisBlocks Client macOS` —
  native clients.
- `MisBlocks Client Android` — Android client.
- `MisBlocks Client Web` — web client.

Example:

```bash
godot --headless --path . --export-release "GodotEngine" build/windows/MisBlocks.exe
```

Windows installer sources are in `installer/` (WiX). Linux helpers are in
`scripts/`.

## Project layout

| Path | Purpose |
|---|---|
| `Bootstrap.gd`, `Bootstrap.tscn` | Entry point; selects editor or client. |
| `EditorUIBuilder.gd`, `EditorMenu.gd` | Editor UI, menus, toolbars and tooltips. |
| `GameMain.gd`, `GameRoot.gd` | Editor state/actions and runtime game logic. |
| `WorldBuilder.gd` | Loads worlds and builds/reuses block geometry with LOD. |
| `Player.gd`, `RemotePlayer.gd`, `AvatarRig.gd` | Local/remote avatars and accessories. |
| `client/` | Native client UI, session, updates, chat and mobile controls. |
| `mislua/` | MisLua lexer, parser, runtime, API and script editor. |
| `mbproj/` | Accessory projects rendered on avatars; each embeds locked player-guide blocks for fitting. |
| `items/` | Worn T-shirt print textures. |
| `icons/`, `textures/`, `sounds/`, `misc/` | Art and audio assets. |
| `docs/` | Russian documentation; English documentation is in `docs/en/`. |
| `installer/`, `deploy/`, `scripts/` | Packaging and deployment helpers. |

## Documentation

- [English documentation](docs/en/README.md)
  - [Overview](docs/en/overview.md)
  - [Editor guide](docs/en/editor.md)
  - [MisLua guide](docs/en/mislua.md)
- [Документация на русском](docs/README.md)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Bug reports and pull requests are
welcome. Please do not commit credentials, access tokens, build artifacts or
personal world files.

## Security

See [SECURITY.md](SECURITY.md) for reporting vulnerabilities and handling
secrets.

## License and third-party assets

MisBlocks is released under the [MIT License](LICENSE).

Third-party assets and libraries are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). In particular, the bundled
Kevin MacLeod track is licensed under Creative Commons BY 4.0 and requires
attribution when redistributed.
