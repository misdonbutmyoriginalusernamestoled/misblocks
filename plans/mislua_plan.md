# Mis Blocks — MisLua: система скриптов (диалект Lua)

## 1. Цель

Скрипты как **отдельные объекты** (как в Roblox): игрок создаёт скрипт в редакторе,
привязывает к блоку (или миру), пишет код на своём диалекте **MisLua**, и код
выполняется в игре (офлайн и в мультиплеере). Язык и API соответствуют
мини-документации пользователя (имена сохранены как есть, включая опечатки —
это «официальный диалект»).

## 2. Язык MisLua v1 (грамматика)

Синтаксис — упрощённый Lua:

```
program   := statement*
statement := 'local' NAME '=' expr
           | NAME ('.' NAME)* '=' expr          -- присваивание глобал/свойства
           | NAME ('.' NAME)* '(' args ')'      -- вызов (метод/функция)
           | 'if' expr 'then' block ('elseif' expr 'then' block)* ('else' block)? 'end'
           | 'while' expr 'do' block 'end'
           | 'for' NAME '=' expr ',' expr (',' expr)? 'do' block 'end'
           | 'function' NAME '(' params ')' block 'end'   -- глобальная функция
           | 'return' expr? | 'break'
expr      := or_expr
or_expr   := and_expr ('or' and_expr)*
and_expr  := not_expr ('and' not_expr)*
not_expr  := 'not' not_expr | cmp
cmp       := add (('=='|'~='|'<'|'>'|'<='|'>=') add)*
add       := mul (('+'|'-') mul)*
mul       := unary (('*'|'/'|'%') unary)*
unary     := '-' unary | postfix
postfix   := primary (('.' NAME | '[' expr ']' | ':' NAME | '(' args ')'))*  -- t.key, t[k], t:met(), f(x)
primary   := NUMBER | STRING | 'true' | 'false' | 'nil' | NAME | table | '(' expr ')'
table     := '{' (field (',' field)*)? '}'       -- t={a=1, [k]=v, "pos"}; индексы 1..n
field     := NAME '=' expr | '[' expr ']' '=' expr | expr
```

- Комментарии: `--` до конца строки.
- Значения: number, string, boolean, nil, function, **table** (Dictionary в GDScript),
  объект-API (output/apperance/блок).
- Таблицы ПОЛНОЦЕННЫЕ: конструкторы `{}`, доступ/запись `t.key` и `t[key]`,
  методы через `:` (передают `self`), длина `#t`.
- Встроенные функции: `print` не нужен (есть `output.print`), но доступны
  `tostring()`, `tonumber()`, `type()`, `pairs(t)`, `ipairs(t)`.
- `wait(seconds)` — приостанавливает скрипт (ключевая фича, требует VM).

## 3. Игровой API (из мини-документации пользователя)

| Пространство | Член | Тип | Действие |
|---|---|---|---|
| `output` | `print("...")` | метод | печать текста в консоль/панель Output |
| `output` | `clear()` | метод | очистить вывод |
| `output` | `pull()` | метод | вернуть текущий вывод строкой (уточнить семантику при реализации) |
| `apperance` | `col("color3")` | метод | изменить цвет связанного блока |
| `apperance` | `transperency = n` | свойство | прозрачность связанного блока (0..1) |

- Методы работают «in debug» и в игре (привязанный скрипт).
- `apperance.*` применяются к **родительскому блоку** скрипта (ParentId); без блока —
  только `output.*`.
- Пример скрипта:
  ```lua
  -- покрасить блок в красный и сделать полупрозрачным
  apperance.col("red")
  apperance.transperency = 0.5
  output.print("hello from block")
  ```

## 4. Архитектура (новые файлы)

```
res://mislua/
├─ MisLuaLexer.gd     # токенизация
├─ MisLuaParser.gd    # парсер -> AST (Dictionary-ноды)
├─ MisLuaCompiler.gd  # AST -> байткод (массив инструкций)
├─ MisLuaVM.gd        # стековая VM: фреймы, wait(), лимит шагов, ошибки
├─ MisLuaAPI.gd       # глобальные объекты output/apperance + методы блока
└─ MisLuaRuntime.gd   # точка входа: запуск скрипта, расписание (wait-очередь)
```

**MisLuaVM** (ключевое решение):
- Явный стек фреймов `{code, ip, locals, fn_name}` — НЕ рекурсивный ходок.
- Инструкции: PUSHK, GETG, SETG, GETF, SETF (индекс-таблица), NEWTABLE,
  FIELD (запись поля конструктора), SELF (для `:`), CALL, RET, JMP, JF, BINOP,
  UNOP, LEN (`#`), DECL_LOCAL, SET_LOCAL, FOR_STEP, WAIT, STOP.
- Таблицы = Dictionary в GDScript; индексы — number/string (Variant).
- Встроенные функции реализуются как Callable-значения в глобальном окружении
  (tostring/tonumber/type/pairs/ipairs).
- `wait(sec)`: фрейм помечается спящим (`wake_time`), VM переключается на другие
  скрипты; каждый кадр Runtime будит просроченные.
- Лимит шагов на тик (например 20 000) — защита от бесконечных циклов
  (скрипт останавливается с ошибкой «too many operations»).
- Ошибки: имя скрипта + номер строки инструкции.

## 5. Скрипт как объект (данные)

Хранение в JSON проекта — новая секция `scripts`:

```json
{
  "meta": {...},
  "blocks": [...],
  "scripts": [
    {"Id": "s_1", "Name": "RedBlock", "ParentId": "platform",
     "Source": "apperance.col(\"red\")\napperance.transperency = 0.5",
     "Enabled": true}
  ]
}
```

- `Id` — уникальный, `Name` — имя в Explorer, `ParentId` — блок (или "" = мировой).
- `FileInteractions`/`ProjectManager` расширяются: read/write `scripts`,
  `update_scripts()` (без записи файла — по паттерну `_sync_blocks_to_project`).
- `GameMain`: массив `scripts` + add/remove/rename/update (без автосохранения файла).
- `WorldBuilder`: перенос скриптов между редактором и игрой (`pending_world_scripts`
  или внутри `pending_world_blocks`-пакета).

## 6. Редактор (UI)

- **SceneExplorer**: ветка «Scripts» (корневой элемент) со скриптами как
  отдельными элементами дерева; ПКМ-меню: New Script / Delete / Rename.
- **ScriptEditor** (панель в правой нижней области, переключается с Properties):
  - `CodeEdit` (моноширинный шрифт, мягкие табуляции);
  - кнопки: Save, Run (проверка парсинга+исполнение в песочнице «in debug»),
    Delete, Close; поле «Parent block» (LineEdit с id блока).
  - вывод `output.print` — в панель Output под редактором + в консоль Godot.
- Кнопка «+ Script» в тулбаре (группа Insert) и пункт в меню Test/Debug.
- Валидация: кнопка Run показывает ошибки парсера/VM (номер строки).

## 7. Игра и мультиплеер

- `GameRoot`: после построения мира создаёт `MisLuaRuntime`, для каждого
  включённого скрипта — парсинг и запуск `on_start` (в альфе старт сразу).
- Мультиплеер v1: `world_snapshot` и `world_reload` несут `scripts`;
  скрипты исполняются **локально у каждого** (детерминированные, wait-based) —
  минимальная синхронизация без серверного авторитета динамики.
- События `on_touch`/`on_click` — следующий этап (после стабилизации ядра).

## 8. Этапы реализации

1. **A. Ядро языка**: MisLuaLexer/Parser/Compiler/VM + отладка через консольный
   тест (print, арифметика, условия, циклы, функции, wait, ошибки).
2. **B. API**: MisLuaAPI (output/apperance), привязка Parent-блока, применение
   col/transperency к блоку, обработка ошибок с номером строки.
3. **C. Редактор**: scripts в JSON (ProjectManager/FileInteractions/GameMain),
   SceneExplorer-ветка, ScriptEditor (CodeEdit + кнопки + Output), «+ Script».
4. **D. Игра/мультиплеер**: Runtime в GameRoot, передача скриптов в игру,
   snapshot/world_reload, локальное исполнение.
5. **E. Полировка**: простая подсветка синтаксиса, вывод ошибок в Output,
   документация `docs/mislua.md` (зафиксировать мини-документацию пользователя).

## 9. Риски

| Риск | Решение |
|---|---|
| Бесконечные циклы/подвисания | Лимит шагов на тик + остановка с ошибкой |
| wait() без корутин в GDScript | Явная VM со стеком фреймов и спящими фреймами |
| Рассинхрон в мультиплеере | v1: детерминированные скрипты локально у всех; динамика блоков — отдельный этап |
| Опечатки в API-именах | Сохраняем как есть (диалект): apperance/transperency/col |