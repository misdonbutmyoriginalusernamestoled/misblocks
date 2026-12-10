# MisLua — scripts for blocks

MisLua is a Lua-based mini programming language for the Mis Blocks world.
A script is a separate object in the project: it is stored in the project file
(the `scripts` section) and runs in game mode (offline and over the network —
each client runs scripts locally).

---

## 1. Creating and running a script

A script is an object you can insert **anywhere** in the Explorer tree: inside
a block (then it is bound to that block and `apperance` affects it) or just in
the world. It runs from wherever it is located.

1. **Inside a block:** right-click the block in the Explorer → **Add Element → Script**
   (or **New Script**). The script appears as a child of the block and
   automatically gets its Parent.
2. **In the world:** right-click the **World** root → **Add Element → Script** /
   **New Script**.
3. Clicking the script in the Explorer opens the **Script** tab in the tab bar
   (the editor takes up the whole viewport; next to it is the **View** tab for
   returning to the world, and you close the editor with the **✕** in its
   header). The code is written directly in the large field; actions are in the
   **☰ Script** menu in the editor header:
   - **Save** — save the code (to project memory; to disk via Ctrl+S).
   - **Run** — execute the script immediately, without saving ("in debug").
   - **Delete** — delete the script.
4. Output (`output.print`, errors) is shown in **Output** (Test/Debug →
   Output): when opened, the panel docks at the bottom of the editor — the
   viewport and the Properties panel shrink to make room. All controls are in
   the "⋮" menu on the left: **Dock/Undock** (dock / undock into a separate
   native window), **Auto-scroll**, **Copy All**, **Clear**. Lines are colored by
   level (info/error) and have a timestamp.

## Models, groups, and parent

- **Model/Group** are created via the Explorer context menu →
  "Add Element → Model / Group" and saved to the project JSON in the
  `Entities` section. Name and parent are in the properties panel (Object → Name / Parent).
- **Renaming is inline**: F2, double-click, or the context menu
  "Rename" — a text box appears in place of the name in the Explorer, Enter accepts,
  Esc cancels.
- **Parent** is assigned with the **Pick** button in the properties panel: after
  pressing it, click a block/model/group (Esc cancels). From a script:
  ```lua
  script.parent.parent = "M_1"   -- assign the parent (entity id)
  p = script.parent.parent       -- read it ("" = world)
  ```
- **Selection**: Test/Debug → "Select Whole Model" — clicking a block inside a
  Model selects the whole model (all members outlined, Move moves it as a whole).
  In normal mode — piece by piece (for Group).
5. To make a script run **in the game** — press **Play** (F5). Scripts are
   carried into game mode along with the world and run there, preserving their
   binding to their blocks.

---

## 2. Language

### Variables

```lua
x = 10              -- global variable
local y = "hello"   -- local variable
```

### Conditions and loops

```lua
if x > 5 then
    output.print("greater than five")
elseif x == 5 then
    output.print("exactly five")
else
    output.print("less than five")
end

while x > 0 do
    x = x - 1
end

for i = 1, 10 do          -- from 1 to 10 inclusive
    output.print(i)
end

for i = 0, 10, 2 do       -- with step 2
    total = total + 1
end
```

### Functions

```lua
function add(a, b)
    return a + b
end
c = add(2, 3)   -- c = 5
```

### Tables

```lua
t = {a = 1, "first", [5] = "five"}
x1 = t.a        -- 1
x2 = t[1]       -- "first"
x3 = t[5]       -- "five"
t.b = 2         -- write a new field
n = #t          -- number of elements (4)

-- iteration
for k, v in pairs(t) do
    output.print(k .. " = " .. v)
end

arr = {10, 20, 30}
for i, val in ipairs(arr) do
    sum = sum + val
end
```

### Built-in functions

| Function | Description |
|---|---|
| `tostring(v)` | converts a value to a string |
| `tonumber(v)` | converts a string to a number (nil if it can't) |
| `type(v)` | value type: `number`, `string`, `boolean`, `table`, `nil`, `function` |
| `pairs(t)` | iterator over all table keys |
| `ipairs(t)` | iterator over numeric keys 1..n |
| `wait(seconds)` | pauses the script for the given time (seconds) |

Example with `wait`:

```lua
output.print("start")
wait(2)
output.print("2 seconds passed")
```

---

## 3. Game API

### `output` — text output

```lua
output.print("text")    -- print a string
output.print(42)        -- numbers are converted automatically
output.clear()          -- clear the output
s = output.pull()       -- get all output as a single string
```

### `apperance` — block appearance

Applies to the script's **parent block** (the Parent field). If the script is
world-level (Parent is empty), `apperance` calls do nothing.

```lua
apperance.col("red")          -- color by name
apperance.col("#ff8800")      -- color by hex
apperance.col("1, 0, 0")      -- or components 0..1 / 0..255
apperance.transperency = 0.5  -- transparency 0..1 (0 = invisible, 1 = opaque)
```

Available colors by name: `red`, `green`, `blue`, `white`, `black`, `yellow`,
`orange`, `purple`, `pink`, `cyan`, `gray`/`grey`, `brown`, `lime`.

### `script.parent` — the block the script is bound to

If the script has a Parent (owning block), the block's properties, coloring, and
movement are available through `script.parent`:

```lua
script.parent.Name                    -- block name
script.parent.col("#ff0000")          -- color the block
script.parent.transperency = 0.5      -- transparency

-- Position (the Position parameter in PropertiesPanel)
x = script.parent.pos.x               -- read: pos = {x=.., y=.., z=..}
y = script.parent.pos.y
z = script.parent.pos.z
script.parent.setpos(10, 20, 30)      -- move (colon form :setpos also works)
script.parent.pos = {x=1, y=2, z=3}   -- or assign with a table

-- Size (the Size parameter in PropertiesPanel)
w = script.parent.size.x              -- read: size = {x=.., y=.., z=..}
h = script.parent.size.y
d = script.parent.size.z
script.parent.setsize(2, 2, 2)        -- change the size (:setsize also works)
script.parent.size = {x=2, y=2, z=2}  -- or assign with a table

-- Rotation (the Rotation parameter in PropertiesPanel; angles in DEGREES)
rx = script.parent.rot.x              -- read: rot = {x=.., y=.., z=..}
script.parent.setrot(0, 90, 0)        -- rotate 90° around Y (:setrot also works)
script.parent.rot = {x=0, y=90, z=0}  -- or assign with a table

-- Surface material (the Material parameter in PropertiesPanel)
m = script.parent.material            -- "Plastic" / "Concrete" / "Metal" / ...
script.parent.material = "Concrete"   -- change the material (doesn't touch color)
```

### `GetChildren()` — walking the tree

Blocks, models, groups, components and scripts support Roblox-style tree
traversal. `GetChildren()` returns a table of **direct children** (1..n), so it
works naturally with `ipairs`:

```lua
local children = script.parent:GetChildren()
output.print("children: " .. #children)

for i, child in ipairs(children) do
    output.print(i .. ": " .. child.Name .. " [" .. child.ClassName .. "]")
end

-- direct children only; for the whole subtree:
for i, child in ipairs(script.parent:GetDescendants()) do
    output.print(child:GetFullName())
end

-- search by name / class (the second argument means recursive)
local part = script.parent:FindFirstChild("Door", true)
local light = script.parent:FindFirstChildOfClass("Light", true)

if part and part:IsA("Block") then
    output.print("found block " .. part.Name)
end
```

Snake_case aliases are available too: `get_children()`, `get_descendants()`,
`find_first_child()`, `find_first_child_of_class()`. The `Name`, `ClassName`
and `parent` properties work with dot access, and methods also accept the colon
form. `parent` returns the parent object (a block or Model/Folder), not its Id,
so `script.parent.parent:FindFirstChild("Engine")` works like in Roblox.
Model/Folder has no `pos` property: use the position of a block (for example,
`Engine` or `PrimaryPart`).
`GetChildren()` does not go deeper: nested children are visible only on
their own parent or through `GetDescendants()`.

Materials: basic ones with textures — `Plastic`, `Concrete`, `Bricks`, `Wood`,
`Grass`, `Wool`, `Granite`, `Dried Mud`, `Platform Edge Line`;
without textures — `Glass`, `Neon`. Textures live in
[`textures/`](../textures/) (simple, homemade).

Textures are projected triangularly in **world coordinates** with a single tile
of ~1×1 m for all blocks (like the stud grid in Roblox Studio): neighboring blocks
show the continuation of the same pattern — there are no seams between blocks.
The texture is **not stretched** on large or asymmetric blocks. The block's
color tints the texture via `col`/Color.

**Bricks (`Bricks`)** — colored brick + neutral mortar. Texture:
`textures/bricks.png` (bricks), mortar mask: `textures/bricks_mortar.png`
(white = mortar, transparent/black = brick). How to make it from Paint.NET:

1. Open your `.pdn` (the "mortar" and "brick" layers).
2. *Mask:* hide the "brick" layer (the eye on the layer), leave "mortar";
   fill the entire mortar with white (#FFFFFF). `File → Save As → PNG` →
   `textures/bricks_mortar.png`.
3. *Texture:* hide the "mortar" layer, show "brick";
   `Save As → PNG` → `textures/bricks.png` (replace the current one).

While `bricks_mortar.png` is missing — the brick is simply tinted as a whole (fallback).

To avoid "repeat seams" on the PNGs themselves, the texture must be **seamless**
(tileable): left edge = right edge, top = bottom. In Paint.NET the classic
method: duplicate the layer, "Effects → Distort → Offset" by −50%
on both axes (Wrap), paint over the visible seams with a brush at the center of the canvas;
repeat until the seams disappear. For bricks this is almost automatic if the
canvas width is a multiple of the brick width and the height is a multiple of the row
height, with rows offset by half a brick (i.e. vertically 2 rows or a multiple
fit).

In the editor, changes to position/size/rotation/color/material are immediately visible in
PropertiesPanel and are saved to the project with Ctrl+S; in game mode the block simply
moves/changes.

---

## 4. Examples

Color a block and make it semi-transparent:

```lua
apperance.col("red")
apperance.transperency = 0.5
output.print("the block is now red and semi-transparent")
```

Blinking block (color changes every 0.5 sec):

```lua
while true do
    apperance.col("red")
    wait(0.5)
    apperance.col("blue")
    wait(0.5)
end
```

Counter:

```lua
local n = 0
while true do
    n = n + 1
    output.print("tick " .. n)
    wait(1)
end
```

Smooth growth and movement of a block — ready-made file
[`examples/grow_and_move.lua`](../examples/grow_and_move.lua): the block smoothly
grows from 1 to 2 (and back) and smoothly moves back and forth along X.
Uses `script.parent.setsize(...)` and `script.parent.setpos(...)` in a loop
with `wait(0.05)`; the "smoothness" is produced by a triangle wave without the math
library.

---

## 5. Object components

Components are created as children of a block or model: **Add Element** in the
toolbar, or right-click in the Explorer/viewport → **Add Element → Light /
Sound / TextLabel / ClickDetector / TouchDetector / Decal / PhysicsMove /
Weld / Value**. A
component must have a parent; it cannot be attached to another component.
Settings are changed in the properties panel and from scripts; the full
description of every element is in the
[editor documentation](editor.md), section “World Elements”.

### Light

A light is attached to a block or model. Panel fields: **Type** (`Point`/
`Spot`), **Range** (0.5..200 m), **Brightness** (0..10), **Color**, **Angle**
(1..89° for Spot), **Facing** (Top/Bottom/Front/Back/Left/Right),
**Rot X / Rot Y** (beam tilt and yaw). Point lights hide the angle/direction
fields. From a script (`script.parent.light`):

```lua
script.parent.light.type = "Spot"
script.parent.light.range = 25
script.parent.light.brightness = 3
script.parent.light.color = "#ffcc00"
script.parent.light.angle = 45
script.parent.light.facing = "Front"
script.parent.light.rotx = -15
script.parent.light.roty = 10
```

### Sound

In the panel: **Browse** copies the file (wav/ogg/mp3) into the `sounds` folder next to the
project, and a relative path is stored in Path (loaded into `.mbproj`).
**Volume** — loudness (0..1), **Range** — distance in meters (0 = audible
everywhere), **Enabled** — on/off, **Looped** — repeat, Play/Stop buttons.

From a script (`script.parent.sound` — only if the object has a Sound):

```lua
script.parent.sound.volume = 0.5     -- volume (0..1)
script.parent.sound.range = 40       -- range (meters)
script.parent.sound.enabled = false  -- turn the sound off/on
script.parent.sound.looped = true    -- loop repeatedly
script.parent.sound.play()           -- play once
script.parent.sound.stop()           -- stop
v = script.parent.sound.volume       -- read properties
p = script.parent.sound.path         -- path in the project (read)
isc = script.parent.sound.playing    -- whether it is playing now
```

### TextLabel

A volumetric label glued to a block or model face. It is not a billboard: the
text rotates with its parent. Panel fields: **Text**, **Face** (Top/Bottom/
Front/Back/Left/Right), **Color**, **Font** (Default/Mono/Serif/Handwritten/
Arial), **Font Size** (8..512), **Bold**, **Align**, **Stretch**,
**AutoScale**, **Border**, **Border Color**, **Offset**, **Rotation** and
**Visible**. Align, Stretch, AutoScale, Border, Border Color and Rotation are
panel-only.

From a script (`script.parent.textlabel`):

```lua
script.parent.textlabel.text = "Hello!"
script.parent.textlabel.face = "Top"          -- side
script.parent.textlabel.font = "mono"         -- font: "default"/"mono"
script.parent.textlabel.fontsize = 64         -- size (8..512)
script.parent.textlabel.color = "#ffcc00"     -- color ("red"/"#hex"/"r,g,b")
script.parent.textlabel.bold = true           -- bold
script.parent.textlabel.italic = false        -- italic
script.parent.textlabel.offset = 0.3          -- distance from the face
script.parent.textlabel.visible = false       -- hide the label
t = script.parent.textlabel.text              -- read
```

### ClickDetector and OnClick / OnTouch / PlayerTouch events

ClickDetector catches clicks on the object in the game. In the panel — which buttons
to track (**Left/Right/Wheel Click**) and **Max Distance**. From a script,
the properties are changed through `script.parent.detect`:

```lua
script.parent.detect.leftclick = true
script.parent.detect.rightclick = false
script.parent.detect.wheelclick = true
script.parent.detect.maxdistance = 20
```

Events arrive as FUNCTIONS of the script itself (the script must be bound to
the block that has the component). A function does not have to exist; each one
is looked up separately:

```lua
function OnClick()
    output.print("object clicked")
end

function OnRightClick()
    output.print("right click")
end

function OnWheelClick()
    output.print("wheel click")
end

-- Touches: a player entered the object's bounds
function OnTouch()
    output.print("touch")
end

-- PlayerTouch(who): who — who touched it:
--   "client" — the player themselves, "any" — anyone, or the nickname of a remote player on the network
function PlayerTouch(who)
    output.print("touched by: " .. who)
end
```

The script keeps running (for example, a loop with `wait()`), while events are executed
in additional frames — handlers are called even when the main thread is
sleeping in `wait()` or has already finished.

### Touched — a moving object's contact

`OnTouch` and `PlayerTouch` fire only when a **player** touches a block. To let a
moving object (a train or a car driven by `PhysicsMove`) know **what it hit**,
use the `Touched(target)` event:

- the script must be attached to the same block or model as the `PhysicsMove`
  (for example, to `TrainController` next to `Engine`);
- the target zone is a block with a `TouchDetector` (or `ClickDetector`), or
  a block with its own script;
- `target` is the block that was hit: it has `Name`, `pos`, `size` and child
  elements (`target:FindFirstChild("Dest")`, etc.);
- the event fires when the body enters the zone, at most once every 2 seconds
  for the same body–zone pair. To fire again, the body must leave the zone and
  enter it again.

```lua
-- Script on the train (next to PhysicsMove)
function Touched(target)
    if target.Name ~= "StationStop" then
        return
    end
    local dest = target:FindFirstChild("Dest")
    local doorLeft = target:FindFirstChild("DoorLeft")
    output.print("Station: " .. (dest and dest.value or "?"))
end
```

Example — a "button": a block with ClickDetector, sound, and a label that changes when
pressed:

```lua
local pressed = false

function OnClick()
    pressed = not pressed
    script.parent.sound.play()
    if pressed then
        script.parent.textlabel.text = "ON"
        script.parent.textlabel.color = "#00ff88"
    else
        script.parent.textlabel.text = "OFF"
        script.parent.textlabel.color = "#ff4444"
    end
end

while true do
    wait(0.2)
end
```

### PhysicsMove

A constant force pulling a block or all blocks of a model. The component does
nothing in the editor — physics starts in the game, and blocks automatically
lose Anchored. Panel fields: **Look X/Y/Z** (direction), **Force** (Newtons),
**Speed** (speed limit, 0 = unlimited), **Enabled**.

```lua
script.parent.physicsmove.lookvector = {x = 0, y = 1, z = 0}
script.parent.physicsmove.force = 80
script.parent.physicsmove.speed = 12
script.parent.physicsmove.enabled = true
```

A negative `force` brakes/reverses (thrust opposite to the direction). Reading
`physicsmove.speed` returns the **current** speed along the direction, while
writing it sets the speed limit; the limit is also available as `maxspeed`:

```lua
script.parent.physicsmove.force = -2600        -- brake
if script.parent.physicsmove.speed < 1 then     -- the train has stopped
    script.parent.physicsmove.enabled = false
end
```

### Weld

Rigidly glues two blocks/models into one physical assembly. It also does
nothing in the editor — only in the game. **C0 (attach to)** is the reference
object, **C1 (attached)** is welded to it; Pick buttons choose them by
clicking. When a Model is selected, all its blocks join the assembly.

```lua
script.parent.weld.c0 = "12_0"
script.parent.weld.c1 = "12_1"
```

### Value

A user value on the parent, with no geometry or physics. **Type** is
`Bool` / `Int` / `String`; **Value** is the value itself. Useful for counters,
flags and settings. From a script:

```lua
script.parent.value.type = "Int"
script.parent.value.value = 10
local n = script.parent.value.value
script.parent.value.value = n + 1
```

### Decal

A picture on a block face from the MisCreate library. Panel fields:
**AssetID** (`astid:900002`), **Face**, **Size**, **Transparency**,
**Visible**. While AssetID is empty a translucent placeholder is shown. Decal
has no script API yet — configure it in Properties.

---

## 6. Notes

- Comments: `-- text to the end of the line`.
- Numbers: integers (`42`) and decimals (`3.14`).
- Hang protection: a script that runs too long
  (an infinite loop) is stopped with the "too many operations" error.
- Script errors (syntax, calling a non-function, etc.) are printed to the Output
  panel (the Run button) and to the console during the game.
- Scripts are saved in the project JSON: `File → Save Project` (Ctrl+S).
