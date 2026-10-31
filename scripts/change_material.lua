-- ==================== change_material.lua ====================
-- Смена материала блока из скрипта MisLua.
--
-- Прикрепляется к блоку (или к модели — тогда берётся её первый блок)
-- через ParentId. Меняет ТОЛЬКО материал: цвет, размер и позиция блока
-- остаются прежними.
--
-- Доступные материалы (Materials.LIST):
--   Plastic, Smooth, Concrete, Bricks, Wood, Grass, Wool, Glass, Neon
--
-- Использование:
--   1. Выдели блок в Explorer.
--   2. Создай скрипт и привяжи его к этому блоку.
--   3. Впиши нужное имя в MATERIAL ниже.

-- ==== НАСТРОЙКА ====
local MATERIAL = "Neon"

-- Меняем материал у родительского блока скрипта.
script.parent.material = MATERIAL

output.print("Material -> " .. MATERIAL)
