# MisLua — скрипты для блоков

MisLua — это мини-язык программирования на основе Lua для мира Mis Blocks.
Скрипт — отдельный объект в проекте: он хранится в файле проекта (секция
`scripts`) и выполняется в игровом режиме (офлайн и по сети — каждый
клиент выполняет скрипты локально).

---

## 1. Создание и запуск скрипта

Скрипт — это объект, который можно вставить **куда угодно** в дереве
Explorer: внутрь блока (тогда он привязан к этому блоку и `apperance`
действует на него) или просто в мир. Он работает оттуда, где находится.

1. **Внутрь блока:** ПКМ по блоку в Explorer → **Add Element → Script**
   (или **New Script**). Скрипт появится как ребёнок блока и автоматически
   получит его Parent.
2. **В мир:** ПКМ по корню **World** → **Add Element → Script** /
   **New Script**.
3. Клик по скрипту в Explorer открывает вкладку **Script** в табаре
   (редактор занимает весь вьюпорт; рядом — вкладка **View** для возврата
   к миру, закрыть редактор — крестиком **✕** в его шапке). Код пишется
   прямо в большое поле; действия — в меню **☰ Script** в шапке редактора:
   - **Save** — сохранить код (в память проекта; на диск — через Ctrl+S).
   - **Run** — выполнить скрипт сразу, без сохранения («in debug»).
   - **Delete** — удалить скрипт.
4. Вывод (`output.print`, ошибки) показывается в **Output** (Test/Debug →
   Output): при открытии панель прикрепляется снизу редактора — вьюпорт и
   панель Properties ужимаются, уступая ей место. Всё управление в меню
   «⋮» слева: **Dock/Undock** (прикрепить / открепить в отдельное нативное
   окно), **Auto-scroll**, **Copy All**, **Clear**. Строки имеют цвет по
   уровню (инфо/ошибка) и таймстамп.

## Модели, группы и родитель

- **Model/Group** создаются через контекстное меню Explorer →
  «Add Element → Model / Group» и сохраняются в JSON проекта в секции
  `Entities`. Имя и родитель — в панели свойств (Object → Name / Parent).
- **Переименование — инлайн**: F2, двойной клик или контекстное меню
  «Rename» — вместо имени в Explorer появляется текстбокс, Enter — принять,
  Esc — отмена.
- **Родитель** назначается кнопкой **Pick** в панели свойств: после нажатия
  кликните по блоку/модели/группе (Esc — отмена). Из скрипта:
  ```lua
  script.parent.parent = "M_1"   -- назначить родителя (ид сущности)
  p = script.parent.parent       -- прочитать ("" = мир)
  ```
- **Выделение**: Test/Debug → «Select Whole Model» — клик по блоку внутри
  Model выделяет всю модель (обводка всех членов, Move двигает её целиком).
  В обычном режиме — по кусочкам (для Group).
5. Чтобы скрипт работал **в игре** — нажмите **Play** (F5). Скрипты
   переносятся в игровой режим вместе с миром и выполняются там,
   сохраняя привязку к своим блокам.

---

## 2. Язык

### Переменные

```lua
x = 10              -- глобальная переменная
local y = "привет"  -- локальная переменная
```

### Условия и циклы

```lua
if x > 5 then
    output.print("больше пяти")
elseif x == 5 then
    output.print("ровно пять")
else
    output.print("меньше пяти")
end

while x > 0 do
    x = x - 1
end

for i = 1, 10 do          -- от 1 до 10 включительно
    output.print(i)
end

for i = 0, 10, 2 do       -- с шагом 2
    total = total + 1
end
```

### Функции

```lua
function add(a, b)
    return a + b
end
c = add(2, 3)   -- c = 5
```

### Таблицы

```lua
t = {a = 1, "первый", [5] = "пять"}
x1 = t.a        -- 1
x2 = t[1]       -- "первый"
x3 = t[5]       -- "пять"
t.b = 2         -- запись нового поля
n = #t          -- количество элементов (4)

-- перебор
for k, v in pairs(t) do
    output.print(k .. " = " .. v)
end

arr = {10, 20, 30}
for i, val in ipairs(arr) do
    sum = sum + val
end
```

### Встроенные функции

| Функция | Описание |
|---|---|
| `tostring(v)` | превращает значение в строку |
| `tonumber(v)` | превращает строку в число (nil, если нельзя) |
| `type(v)` | тип значения: `number`, `string`, `boolean`, `table`, `nil`, `function` |
| `pairs(t)` | итератор по всем ключам таблицы |
| `ipairs(t)` | итератор по числовым ключам 1..n |
| `wait(сек)` | приостанавливает скрипт на указанное время (секунды) |

Пример с `wait`:

```lua
output.print("старт")
wait(2)
output.print("прошло 2 секунды")
```

---

## 3. Игровой API

### `output` — вывод текста

```lua
output.print("текст")   -- печать строки
output.print(42)        -- числа конвертируются сами
output.clear()          -- очистить вывод
s = output.pull()       -- получить весь вывод одной строкой
```

### `apperance` — внешний вид блока

Применяется к **родительскому блоку** скрипта (поле Parent). Если скрипт
мировой (Parent пуст) — вызовы `apperance` ничего не делают.

```lua
apperance.col("red")          -- цвет по имени
apperance.col("#ff8800")      -- цвет по hex
apperance.col("1, 0, 0")      -- или компоненты 0..1 / 0..255
apperance.transperency = 0.5  -- прозрачность 0..1 (0 = невидим, 1 = непрозрачен)
```

Доступные цвета по имени: `red`, `green`, `blue`, `white`, `black`, `yellow`,
`orange`, `purple`, `pink`, `cyan`, `gray`/`grey`, `brown`, `lime`.

### `script.parent` — блок, к которому привязан скрипт

Если у скрипта задан Parent (блок-владелец), через `script.parent` доступны
свойства блока, покраска и перемещение:

```lua
script.parent.Name                    -- имя блока
script.parent.col("#ff0000")          -- покрасить блок
script.parent.transperency = 0.5      -- прозрачность

-- Позиция (параметр Position в PropertiesPanel)
x = script.parent.pos.x               -- чтение: pos = {x=.., y=.., z=..}
y = script.parent.pos.y
z = script.parent.pos.z
script.parent.setpos(10, 20, 30)      -- переместить (можно и двоеточием :setpos)
script.parent.pos = {x=1, y=2, z=3}   -- или запись таблицей

-- Размер (параметр Size в PropertiesPanel)
w = script.parent.size.x              -- чтение: size = {x=.., y=.., z=..}
h = script.parent.size.y
d = script.parent.size.z
script.parent.setsize(2, 2, 2)        -- изменить размер (:setsize тоже работает)
script.parent.size = {x=2, y=2, z=2}  -- или запись таблицей

-- Поворот (параметр Rotation в PropertiesPanel; углы в ГРАДУСАХ)
rx = script.parent.rot.x              -- чтение: rot = {x=.., y=.., z=..}
script.parent.setrot(0, 90, 0)        -- повернуть на 90° вокруг Y (:setrot тоже)
script.parent.rot = {x=0, y=90, z=0}  -- или запись таблицей

-- Материал поверхности (параметр Material в PropertiesPanel)
m = script.parent.material            -- "Plastic" / "Concrete" / "Metal" / ...
script.parent.material = "Concrete"   -- сменить материал (цвет не трогает)
```

Материалы: базовые с текстурами — `Plastic`, `Concrete`, `Bricks`, `Wood`,
`Grass`, `Wool`; без текстур — `Glass`, `Neon`. Текстуры лежат в
[`textures/`](../textures/) (простые, самодельные).

Текстуры проецируются триангулярно в **мировых координатах** с единым тайлом
~1×1 м для всех блоков (как сетка студа в Roblox Studio): соседние блоки
показывают продолжение одного и того же узора — швов между блоками нет.
Текстура **не растягивается** на больших и несимметричных блоках. Цвет
блока тинтует текстуру через `col`/Color.

**Кирпич (`Bricks`)** — цветной кирпич + нейтральный раствор. Текстура:
`textures/bricks.png` (кирпичи), маска раствора: `textures/bricks_mortar.png`
(белое = раствор, прозрачное/чёрное = кирпич). Как сделать из Paint.NET:

1. Откройте свой `.pdn` (слои «раствор» и «кирпич»).
2. *Маска:* скройте слой «кирпич» (глаз на слое), оставьте «раствор»;
   залейте весь раствор белым (#FFFFFF). `Файл → Сохранить как → PNG` →
   `textures/bricks_mortar.png`.
3. *Текстура:* скройте слой «раствор», покажите «кирпич»;
   `Сохранить как → PNG` → `textures/bricks.png` (замените текущий).

Пока `bricks_mortar.png` нет — кирпич просто тинтуется целиком (fallback).

Чтобы на самих PNG не было «швов повтора», текстура должна быть **бесшовной**
(tileable): левый край = правый край, верх = низ. В Paint.NET классический
способ: продублируйте слой, «Эффекты → Искажение → Смещение» (Offset) на −50%
по обеим осям (Wrap), закрасьте видимые стыки кистью по центру холста;
повторяйте, пока швы не исчезнут. Для кирпича это почти автоматически, если
ширина холста кратна ширине кирпича, а высота — высоте ряда, при этом ряды
смещены на половину кирпича (т.е. по вертикали укладываются 2 ряда или их
кратное).

В редакторе изменения позиции/размера/поворота/цвета/материала сразу видны в
PropertiesPanel и попадают в проект по Ctrl+S; в игровом режиме блок просто
двигается/меняется.

---

## 4. Примеры

Покрасить блок и сделать его полупрозрачным:

```lua
apperance.col("red")
apperance.transperency = 0.5
output.print("блок теперь красный и полупрозрачный")
```

Мигающий блок (изменение цвета каждые 0.5 сек):

```lua
while true do
    apperance.col("red")
    wait(0.5)
    apperance.col("blue")
    wait(0.5)
end
```

Счётчик:

```lua
local n = 0
while true do
    n = n + 1
    output.print("тик " .. n)
    wait(1)
end
```

Плавный рост и движение блока — готовый файл
[`examples/grow_and_move.lua`](../examples/grow_and_move.lua): блок плавно
увеличивается от 1 до 2 (и обратно) и плавно движется туда-обратно по X.
Использует `script.parent.setsize(...)` и `script.parent.setpos(...)` в цикле
с `wait(0.05)`; «плавность» задана треугольной волной без math-библиотеки.

---

## 5. Компоненты объекта (Sound / TextLabel / ClickDetector)

Компоненты создаются как дети блока: **Other-кнопка** («+») или контекстное
меню Explorer → **Add Element → Sound / TextLabel / ClickDetector**. Компонент
обязан иметь родителя (блок или модель) — как Light. Настройки меняются в
панели свойств и из скрипта.

### Sound

В панели: **Browse** копирует файл (wav/ogg/mp3) в папку `sounds` рядом с
проектом, в Path сохраняется относительный путь (загружается в `.mbproj`).
**Volume** — громкость (0..1), **Range** — дальность в метрах (0 = слышно
везде), **Enabled** — вкл/выкл, **Looped** — повтор, кнопки Play/Stop.

Из скрипта (`script.parent.sound` — только если у объекта есть Sound):

```lua
script.parent.sound.volume = 0.5     -- громкость (0..1)
script.parent.sound.range = 40       -- дальность (метры)
script.parent.sound.enabled = false  -- выключить/включить звук
script.parent.sound.looped = true    -- повтор по кругу
script.parent.sound.play()           -- проиграть один раз
script.parent.sound.stop()           -- остановить
v = script.parent.sound.volume       -- чтение свойств
p = script.parent.sound.path         -- путь в проекте (чтение)
isc = script.parent.sound.playing    -- играет ли сейчас
```

### TextLabel

Объёмная подпись у грани блока (billboard — всегда повёрнута к камере).
В панели: **Text**, **Face** (к какой стороне: Top/Bottom/Front/Back/Left/
Right), **Font** (Default/Mono), **Color**, **Font Size**, **Bold/Italic**,
**Offset** (отступ), **Visible**.

Из скрипта (`script.parent.textlabel`):

```lua
script.parent.textlabel.text = "Привет!"
script.parent.textlabel.face = "Top"          -- сторона
script.parent.textlabel.font = "mono"         -- шрифт: "default"/"mono"
script.parent.textlabel.fontsize = 64         -- размер (8..512)
script.parent.textlabel.color = "#ffcc00"     -- цвет ("red"/"#hex"/"r,g,b")
script.parent.textlabel.bold = true           -- жирный
script.parent.textlabel.italic = false        -- курсив
script.parent.textlabel.offset = 0.3          -- отступ от грани
script.parent.textlabel.visible = false       -- скрыть подпись
t = script.parent.textlabel.text              -- чтение
```

### ClickDetector и события OnClick / OnTouch / PlayerTouch

ClickDetector ловит клики по объекту в игре. В панели — какие кнопки
отслеживать (**Left/Right/Wheel Click**) и **Max Distance**. Из скрипта
свойства меняются через `script.parent.detect`:

```lua
script.parent.detect.leftclick = true
script.parent.detect.rightclick = false
script.parent.detect.wheelclick = true
script.parent.detect.maxdistance = 20
```

События приходят ФУНКЦИЯМИ самого скрипта (скрипт должен быть привязан к
блоку, на котором стоит компонент). Функция не обязана существовать, ищется
каждая отдельно:

```lua
function OnClick()
    output.print("клик по объекту")
end

function OnRightClick()
    output.print("правый клик")
end

function OnWheelClick()
    output.print("клик колесом")
end

-- Касания: игрок вошёл в габариты объекта
function OnTouch()
    output.print("касание")
end

-- PlayerTouch(who): who — кто коснулся:
--   "client" — сам игрок, "any" — любой, или ник удалённого игрока в сети
function PlayerTouch(who)
    output.print("коснулся: " .. who)
end
```

Скрипт продолжает жить (например, цикл с `wait()`), а события выполняются
дополнительными фреймами — обработчики вызываются, даже когда главный поток
спит на `wait()` или уже завершился.

Пример — «кнопка»: блок с ClickDetector, звуком и подписью, меняющейся при
нажатии:

```lua
local pressed = false

function OnClick()
    pressed = not pressed
    script.parent.sound.play()
    if pressed then
        script.parent.textlabel.text = "ВКЛ"
        script.parent.textlabel.color = "#00ff88"
    else
        script.parent.textlabel.text = "ВЫКЛ"
        script.parent.textlabel.color = "#ff4444"
    end
end

while true do
    wait(0.2)
end
```

---

## 6. Заметки

- Комментарии: `-- текст до конца строки`.
- Числа: целые (`42`) и дробные (`3.14`).
- Защита от зависаний: скрипт, который выполняется слишком долго
  (бесконечный цикл), останавливается с ошибкой «too many operations».
- Ошибки скрипта (синтаксис, вызов не-функции и т.п.) выводятся в панель
  Output (кнопка Run) и в консоль во время игры.
- Скрипты сохраняются в JSON проекта: `File → Save Project` (Ctrl+S).