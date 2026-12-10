# MisBlocks — Overview

## What MisBlocks Is

MisBlocks is a platform for creating and publishing block games. You place
blocks, build models from them, add behaviour and sound, test the world with
the **Play** button, publish it on the site, and play alone or with friends
over the network.

Everything happens in the editor — there is no engine code to learn first.

## What It Consists Of

| Part | Purpose |
|---|---|
| **Editor** | Creating worlds: blocks, models, components, scripts and settings. |
| **Game client** | Signing in, choosing a game, hosting or joining, and playing. |
| **Website** | Accounts, game publishing, clans, assets and build downloads. |

The editor and the game client are two separate applications downloaded from
the site.

## Getting Started

1. Download the **editor** from the downloads page and launch it.
2. Create a new project or open an existing world.
3. Add blocks and build a model from them.
4. Add behaviour: a light source, sound, text, a button, physics or a
   **MisLua** script.
5. Press **Play** to test the world.
6. Save the project and publish the game on the site.
7. Launch the **game client**, pick the game and play — alone or with friends
   over the network.

## Key Concepts

- **Block** — the basic world element: cube, sphere, cylinder, wedge, torus and
  other shapes.
- **Model** — a container for blocks and components. A model moves, rotates and
  scales as a whole while its blocks keep their positions.
- **Folder** — a folder for keeping Explorer tidy.
- **Component** — behaviour attached to a block or model: Light, Sound,
  TextLabel, ClickDetector, TouchDetector, Decal, PhysicsMove, Weld or Value.
- **MisLua script** — code that brings blocks and models to life.
- **`.mbproj` project** — the world file. Changes are saved manually with
  **Save** or **Ctrl+S**.
- **Whole Model** — a mode where a viewport click selects the whole model
  instead of a single block.
- **Snap** — snapping blocks to the grid and to neighbouring objects.

## What Next

- [Editor](editor.md) — panels, world elements, tools, undo and Play.
- [MisLua scripting](mislua.md) — syntax, game API and examples.
