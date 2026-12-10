# MisBlocks Editor

This document describes working in the editor: projects, Explorer, Properties,
world elements, transform tools, undo and saving.

## 1. Project

### 1.1. Creating and Opening

Projects are created and opened from the **File** menu. The `.mbproj` format
is supported, and on Windows the file can be associated with the editor.
Changes in memory are **not written to disk automatically**: save manually with
**Save** or **Ctrl+S**. This lets you move blocks and undo actions freely
without waiting for disk writes.

### 1.2. Project Compatibility

Older projects open automatically: the format is upgraded on load, and legacy
material names and block parameters are converted to current values.

### 1.3. World Loss Protection

Saving is blocked if:

- the scene has 0 blocks, but blocks exist in the project memory or in the file;
- it looks like the "world suddenly became empty" after a crash.

The editor refuses to save a world that unexpectedly became empty and prints a
warning to the console. An empty world can only be saved via New Project /
Save As to a new file. The editor also keeps backups of recent changes.

## 2. Explorer

Explorer shows three kinds of nodes:

1. **Entities** — Model, Folder, Light, Sound and other components;
2. **Blocks** — hierarchy by parent;
3. **MisLua scripts**.

Features:

- single and multiple selection (Ctrl/Shift);
- drag&drop to change the parent;
- inline rename (F2, double-click);
- context menu: Copy/Cut/Paste/Duplicate/Rename/Remove/Copy Parameters,
  Add Element (Script, Model, Light, Sound, TextLabel, ClickDetector,
  TouchDetector, Decal, PhysicsMove, Weld, Value), Group/Ungroup,
  export `.mbmodel`;
- tree search;
- expand/collapse model rows.

Explorer is a view, not the source of truth: data lives in the world and in the
project file.

## 3. Properties

The **Properties** panel is built from sections; each section shows rows only
for the matching object type:

| Section | Purpose |
|---|---|
| Object | name, parent, primary part |
| Appearance | color, transparency, material |
| Behaviour | Anchored, Locked |
| Position / Size / Rotation | block transform |
| Light | type, range, brightness, color, angle, facing |
| Lighting | global time of day |
| Sound | asset, volume, range, Enabled, Looped, Preview/Stop |
| TextLabel | text, face, color, font, size, weight, offset, rotation |
| ClickDetector | Left/Right/Wheel, MaxDistance |
| TouchDetector | touch zone marker (no settings; name and parent) |
| Decal | asset, face, size, transparency, offset |
| PhysicsMove | LookVector, Force, Speed, Enabled |
| Weld | C0/C1 |
| Value | type and value |

Changes are applied to the object in the world immediately and go into the
project when saved. Colour is chosen in the editor palette.

## 4. World Elements

Everything in the Explorer is an **element**: a block, model, script or
component. Add one in any of these ways:

- **Add ▾ toolbar** — block shapes: Cube, Sphere, Cylinder, Wedge, Torus,
  SpawnBlock, SeatBlock;
- **Add Element toolbar** — Model, Script, Light, Sound, TextLabel,
  ClickDetector, TouchDetector, Decal, PhysicsMove, Weld, Value;
- **right-click in the Explorer or viewport** → Add / Add Element.

Components (Light, Sound, TextLabel, ClickDetector, TouchDetector, Decal,
PhysicsMove, Weld, Value) must have a parent — a block or model. With nothing selected the editor
prints a warning to the console and does not create the component. A component
cannot be attached to another component. Change its parent by dragging it in
the Explorer or with the **Pick** button in Properties. Every element is saved
in `.mbproj` and carried into the game on Play.

### 4.1. Blocks and shapes

| Shape | What it is and how to use it |
|---|---|
| `Cube` | Basic 1×1×1 block. The main building block; resize it with Resize. |
| `Sphere` | Sphere; useful for decoration and round objects. |
| `Cylinder` | Cylinder; columns, pipes, wheels. |
| `Wedge` | Wedge; roofs, slopes, ramps. |
| `Torus` | Torus; arches, rings, hoops. |
| `SpawnBlock` | Thin spawn pad (0.1 thick). The player starts on the **first** SpawnBlock in the world. Place it above solid ground; if there is none, a fallback height is used. |
| `SeatBlock` | Seat (0.12 thick). The player sits automatically when standing on the pad and stands up with Space or movement. The seat uses the block's rotation — rotate it with Rotate. |

Common block properties live in **Object / Appearance / Behaviour / Position /
Size / Rotation**:

- **Name** — the Explorer name, used by scripts (`FindFirstChild`).
- **Color / Transparency / Material** — appearance. Materials: `Plastic`,
  `Concrete`, `Bricks`, `Wood`, `Grass`, `Wool`, `Granite`, `Dried Mud`, `Platform Edge Line`, `Glass`, `Neon` (plus legacy
  values read from old projects). `Granite` and `Dried Mud` repeat roughly every
  2 m; `Platform Edge Line` roughly every 2.9 m.
- **Anchored** — `true`: the block is static; `false`: it has physics
  (RigidBody3D). PhysicsMove and Weld unanchor blocks where needed.
- **Locked** — prevents accidental editing in the editor.
- **Position / Size / Rotation** — transform; Size is the scale of the unit
  mesh, and for thin SpawnBlock/SeatBlock it accounts for their thickness.
- **ParentId** — parent model/folder. The **Pick** button assigns a parent by
  clicking an object.

Snap modes attach blocks to the grid and neighbouring surfaces; Move, Resize
and Rotate work with one block, a model or a multi-selection.

**Edge snapping** is on by default: while dragging with the mouse a block
snaps edge-to-edge against the nearest neighbour, so the joint stays flush
even when the block size is not a multiple of the grid step. The tolerance
is at least half the grid step. Turn it off in **Edit → Settings → Snap to
objects**.

Clicking a child block in the **Explorer** always selects that block, even with
**Whole Model** enabled. Whole Model only affects viewport clicks: there a click
on a block selects the whole model. This lets you select and edit an object
inside a model from the Explorer, while the model row still edits the model.

### 4.2. Model and Folder

**Model** is a container for blocks and other elements. A model moves, rotates
and scales as a whole while its blocks keep local positions. This is useful for
doors, vehicles, mechanisms and the player model.

Dragging a model resize handle scales it **uniformly on all axes**; hold
**Ctrl** to stretch only the dragged axis. The opposite face stays in place and
the size change snaps to the grid step; **Shift** enables a finer step for
precise adjustment.

- **Model** is created with Add Element → Model.
- **Group** (Ctrl+G) collects selected blocks into a new Model; **Group to
  Folder** (Ctrl+Shift+G) creates a Folder for Explorer organisation.
- **Ungroup** (Ctrl+U) moves the contents back out.
- **PrimaryPart** in Properties sets the reference block for the model's
  pivot; when empty the geometric centre is used.
- **Folder** is organisation only, with no geometry or transform.
- The legacy `Group` type is converted to `Model` on load; use Model in new
  projects.

### 4.3. Script

**Script** is a MisLua program. Create it with Add Element → Script. Fields:
`Name`, `ParentId`, `Source`, `Enabled`. With a ParentId the script is bound to
a block/model and receives `script.parent`; without a parent it is a world
script. Run executes it in the editor, Play (F5) in the game. The events
`OnClick`, `OnRightClick`, `OnWheelClick`, `OnTouch` and `PlayerTouch(who)` are
called on a script bound to an object with a ClickDetector. Full syntax and API
are in the [MisLua documentation](mislua.md).

### 4.4. Light

A light component attached to a block or model. In Properties:

- **Type** — `Point` (shines in all directions) or `Spot` (cone).
- **Range** — distance 0.5…200 m.
- **Brightness** — 0…10.
- **Color** — light colour.
- **Angle** — Spot cone angle, 1…89°.
- **Facing** — which parent face the Spot beam points at: Top/Bottom/Front/
  Back/Left/Right. The light follows the parent's rotation.
- **Rot X / Rot Y** — extra beam tilt and yaw in degrees.

For Point lights the Angle/Facing/Rot fields are hidden and have no effect.
Shadows are disabled in the current version. Script access is
`script.parent.light`:

```lua
script.parent.light.type = "Spot"
script.parent.light.range = 25
script.parent.light.brightness = 3
script.parent.light.color = "#ffcc00"
script.parent.light.angle = 45
script.parent.light.facing = "Front"
script.parent.light.rotx = -15
```

Global time of day is configured by the **Lighting** Explorer section and in
Settings (day/night cycle), not as a separate Light element.

### 4.5. Sound

A sound component. **Browse** copies a wav/ogg/mp3 into the project's `sounds`
folder and stores a relative path in `Path`. Settings:

- **Volume** — 0…1;
- **Range** — distance in metres, `0` = audible everywhere;
- **Enabled** — on/off;
- **Looped** — repeat continuously;
- **Preview / Stop** — listen in the editor (does not affect the game).

In the game the sound starts automatically when `Enabled`. Script access:

```lua
script.parent.sound.play()
script.parent.sound.stop()
script.parent.sound.volume = 0.5
script.parent.sound.range = 40
script.parent.sound.enabled = true
script.parent.sound.looped = true
p = script.parent.sound.path
playing = script.parent.sound.playing
```

### 4.6. TextLabel

A 3D label glued to a block/model face (not a billboard: the text rotates with
its parent). Properties: **Text**, **Face** (Top/Bottom/Front/Back/Left/
Right), **Color**, **Font** (Default/Mono/Serif/Handwritten/Arial),
**Font Size** (8…512), **Bold**, **Align** (Left/Center/Right), **Stretch**,
**AutoScale**, **Border**, **Border Color**, **Offset**, **Rotation**
(around the face normal) and **Visible**.

Some settings (Align, Stretch, AutoScale, Border, Border Color, Rotation) are
panel-only. Script access:

```lua
script.parent.textlabel.text = "Hello"
script.parent.textlabel.face = "Front"
script.parent.textlabel.color = "#ffcc00"
script.parent.textlabel.font = "mono"      -- default/mono/serif/hand
script.parent.textlabel.fontsize = 64
script.parent.textlabel.bold = true
script.parent.textlabel.italic = true
script.parent.textlabel.offset = 0.05
script.parent.textlabel.visible = true
```

### 4.7. ClickDetector and TouchDetector

Catches clicks on the parent block/model in the game. Properties: **Left
Click**, **Right Click**, **Wheel Click**, **Max Distance** (1…500 m). The
script must be bound to the same object; handlers are ordinary script
functions:

```lua
function OnClick()
    output.print("left click")
end

function OnRightClick()
    output.print("right click")
end

function OnWheelClick()
    output.print("wheel click")
end
```

Change settings from a script through `script.parent.detect`:

```lua
script.parent.detect.leftclick = true
script.parent.detect.rightclick = false
script.parent.detect.wheelclick = true
script.parent.detect.maxdistance = 20
```

**TouchDetector** is a separate marker component: it catches no mouse input and
has no settings — it simply marks a block or a model (and all its blocks) as a
touch zone. On such a zone `Touched(target)` fires for an incoming body, and
`OnTouch` / `PlayerTouch(who)` fire for the zone's scripts. Use `TouchDetector`
for stations, lava and touch buttons; `ClickDetector` is only needed where
mouse clicks matter.

Touches arrive through `OnTouch()` and `PlayerTouch(who)` (see the MisLua
documentation).

### 4.8. Decal

A picture on a block/model face that does not change the block itself.
Properties:

- **AssetID** — an approved MisCreate asset reference, e.g. `astid:900002`;
- **Face** — Top/Bottom/Front/Back/Left/Right;
- **Size** — fraction of the face, 0.05…1 (image proportions are preserved);
- **Transparency** — 0…1;
- **Visible** — show or hide.

While AssetID is empty a translucent placeholder is shown on the face. Decal
has no script API yet — configure it in Properties. MisCreate images pass
moderation and are available by `astid`.

### 4.9. PhysicsMove

A constant force that pulls a block or all blocks of a model in a direction.
In the editor the component deliberately does nothing — physics starts in the
game. Parameters:

- **Look X/Y/Z** — direction vector, normalised automatically;
- **Force** — force in Newtons (−100000…100000); a negative force
  brakes/pulls in the opposite direction;
- **Speed** — speed limit along the direction, `0` = unlimited;
- **Enabled** — on/off.

Blocks automatically lose Anchored, otherwise the force could not move a
static object. If a block is anchored again, PhysicsMove does not unanchor it
until its settings are changed next time. Script access is
`script.parent.physicsmove`:

```lua
script.parent.physicsmove.lookvector = {x = 0, y = 1, z = 0}
script.parent.physicsmove.force = 80
script.parent.physicsmove.speed = 12      -- speed limit
script.parent.physicsmove.enabled = true

-- Braking: negative force. Reading speed gives the current speed.
script.parent.physicsmove.force = -2600
if script.parent.physicsmove.speed < 1 then
    script.parent.physicsmove.enabled = false
end
```

### 4.10. Weld

Rigidly glues two blocks or models into one physical assembly: parts do not
move relative to each other and the whole assembly gets one RigidBody3D. Weld
also does nothing in the editor — only in the game.

- **C0 (attach to)** — reference block or model.
- **C1 (attached)** — the object welded to C0.
- **Pick** buttons choose C0/C1 by clicking an object.
- When a Model is selected, all its blocks join the assembly.
- At least two blocks are required; empty C0/C1 do nothing.
- Two Welds covering an overlapping set share one body; deleting a Weld
  detaches the assembly.

Script access is `script.parent.weld.c0` and `.c1` (block/model ids):

```lua
script.parent.weld.c0 = "12_0"
script.parent.weld.c1 = "12_1"
```

### 4.11. Value

A user value stored on the parent with no geometry or physics. Useful for
counters, flags and settings that must survive Play and be saved in the
project.

- **Type** — `Bool`, `Int` or `String`;
- **Value** — the value itself (checkbox, number or string).

Changing the type converts the value. Script access:

```lua
script.parent.value.type = "Int"
script.parent.value.value = 10

local n = script.parent.value.value
if script.parent.value.type == "Int" then
    n = n + 1
end
script.parent.value.value = n
```

If an object has several Values, `script.parent.value` returns the first one;
use `FindFirstChild("ValueName")` by name for more.

### 4.12. What works together

| Task | Elements |
|---|---|
| Door | Model + Weld (hinge/base) + PhysicsMove or a script |
| Button | Block + ClickDetector + TextLabel + Sound |
| Sign | Block + TextLabel (+ Decal for an image) |
| Lamp | Block + Light (+ Sound for a click) |
| Vehicle | Model + Weld + PhysicsMove |
| Spawn point | SpawnBlock on the floor |
| Chair | SeatBlock with the desired rotation |
| Counter/flag | Value + Script |

## 5. Transform Tools

The **Move**, **Resize** and **Rotate** tools are enabled from the transform
bar and show gizmos around the selected block or model:

- **Move** — arrows along the X/Y/Z axes;
- **Resize** — cube handles on faces and corners;
- **Rotate** — rings around the axes.

Gizmos work with the current selection, and changes are committed on mouse
release and enter the undo history.

Snap modes snap blocks to the grid step and to neighbours: by edges (enabled by
default), by slopes and by length. The grid step is set in the transform bar.

In the viewport you can:

- select by click (with Ctrl/Shift and Whole Model);
- select with a rectangle;
- drag blocks with the mouse;
- open the context menu;
- jump to the selected block in Explorer.

### Curve Maker

The **Curve** button in Other Tools builds an arc from copies of the selected
block or model. The panel is split into collapsible sections.

**Direction** — which side the pivot sits on:

- `Object` — along the model's local axis (local -Z);
- `Front` / `Back` / `Left` / `Right` — world axes -Z / +Z / -X / +X;
- `Custom` — manual X/Y/Z coordinates (shown in the Shape section).

If a model was generated sideways and its local “front” points the wrong way,
pick a world side — the arc no longer depends on the model's orientation.

**Angle** — rotation step 0…180°. Drag the ring or type a number. `0°` makes
a copy without rotation — useful with `Up/Down` for a straight chain. The
**Build all** button shows how many copies make a full circle (360° / angle).

**Axis** — which axis to rotate around: `Y` (horizontal turn), `X` (pitch
up/down) or `Z` (side roll).

**Control**:

- **Flip axis** — reverse the arc direction;
- **Swap sides** — move the pivot to the opposite side;
- **Preview** — show the translucent copy before building;
- **Whole model** — curve the nearest whole model when a child block is
  selected (same as the toolbar toggle);
- **Alignment** — `Outside` (pivot beyond the chosen face), `Inside`
  (opposite side) or `Center` (bounds centre);
- **Amount** — how many copies one Build adds (1…64);
- **Auto distance** — picks Distance so segments meet without gaps.

**Shape**:

- **Distance** — distance from the chosen side to the pivot;
- **Up/Down** — vertical offset per copy: a spiral or staircase;
- **Custom pivot** — X/Y/Z fields for Custom mode.

**Build** adds Amount copies and selects the last one, so the next press
continues the chain. **Build all [N]** fills the whole 360° arc. The orange
preview marker shows the rotation point. After building, the copy is snapped
towards the source selection to close the wedge-shaped gap.

Curve respects the **Whole Model** toggle (in the panel and toolbar): when it
is on and a block inside a model is selected, the whole nearest model is
curved; when it is off, only the block. Model copies are created at the top
level and never land inside another model. Ctrl+D with Whole Model on
duplicates the whole model, not just its blocks.

The pivot and angle are locked for the whole chain: later copies rotate around
the **same** point instead of recomputing it from the already-rotated model.
That keeps complex models from drifting into a spiral. Changing the direction,
angle, Alignment or Distance starts a new chain.

## 6. Undo / Redo

The model is a **pair of snapshots per action**:

```
step = { before: {blocks, entities, scripts}, after: {...}, label: "move" }
```

History keeps up to **50** recent actions. Move, resize, rotate, create,
delete, duplicate, property changes and other history-aware operations can be
undone.

Limitations:

- history stores world snapshots and uses noticeable memory on large projects;
- camera and selection state are not restored;
- some service actions may not enter history.

## 7. Hotkeys

| Keys | Action |
|---|---|
| `Ctrl+Z` | Undo |
| `Ctrl+Shift+Z`, `Ctrl+Y` | Redo |
| `Ctrl+C` / `Ctrl+V` / `Ctrl+X` | Copy / paste / cut |
| `Ctrl+D` | Duplicate |
| `Delete` | Delete selection |
| `F2` | Rename |
| `F` | Focus the camera on the selection |
| `Ctrl+R` | Rotate 90° around Y |
| `Ctrl+T` | Rotate 90° around X |
| `Ctrl+G` | Group into a model |
| `Ctrl+Shift+G` | Group into a folder |
| `Ctrl+U` | Ungroup |
| `Esc` | Cancel parent / primary part selection |

`Backspace` deliberately does **not** delete objects: it is used in text
fields. Key-repeat while holding is filtered out via `event.echo`.

## 8. Assets, Scripts, Console

### AssetBox

The left panel with the site asset catalogue: models, sounds, images and
scripts. Assets can be searched and uploaded via MisCreate; a selected asset is
inserted into a component as an `astid:<id>` reference.

### Script Editor

Clicking a script in Explorer opens the **Script** tab. Buttons:

- **Save** — save to the project memory (to disk — Ctrl+S);
- **Run** — execute without saving;
- **Stop** — stop;
- **Delete** — delete the script.

Scripts are saved in the project together with the world. Language details —
in the [MisLua documentation](mislua.md).

### Output / Console

The **Output** panel shows `output.print` and errors with level and time. It can
be docked at the bottom or opened as a separate window, with autoscroll,
copy all and clear.

## 9. Settings

Settings are stored in the user profile and applied immediately. Main options:

| Key | Meaning |
|---|---|
| `fps_counter` | Show FPS |
| `discord_presence` | Rich Presence |
| `day_cycle` | Enable day/night cycle |
| `day_cycle_length` | Cycle length in seconds (240) |
| `master_volume` | Master volume 0…1 |
| `camera_sensitivity` | Camera sensitivity (1.0 = default) |
| `camera_invert_x` | Invert horizontal axis |
| `camera_invert_y` | Invert vertical axis |
| `ui_scale` | UI scale (default 100%, -1 = auto) |
| `terms_accepted` | Whether the Terms of Service were accepted |
| `terms_version` | Version of the accepted rules |

`SettingsWindow` changes these values; every save is written immediately.
The **Camera** section sets sensitivity and axis inversion; the same settings
are available in the game client menu (Esc).

## 10. Play from the Editor

The **Play** button runs the current world. If a standalone client is available
next to the editor, the game opens in a separate process; otherwise the game
scene runs inside the editor. A snapshot is taken before launch and unsaved
changes are restored on return.
