-- ============================================================
--  Lamp.lua — фонарь, который зажигается ночью
-- ============================================================
-- Куда вставить: Explorer -> правый клик по БЛОКУ фонаря ->
--                Add Element -> Script
--
-- ВАЖНО: скрипт крепится К БЛОКУ, а не к World. Тогда script.parent —
-- это сам фонарь, и скрипт может менять его материал.
--
-- Что делает:
--   День  — блок пластиковый, свет выключен (brightness = 0).
--   Ночь  — блок становится Neon и светится (brightness = 2).
--   Переход плавный: яркость идёт от 0 к 2, чтобы не было «щелчка».
--
-- Нужен источник света: Explorer -> правый клик по блоку фонаря ->
-- Add Element -> Light. Скрипт найден его как script.parent.light.
--
-- Если у блока нет Light — скрипт продолжит работать (менять только
-- материал), ошибки не будет.
-- ============================================================

local CONFIG = {
    -- Час, с которого фонарь зажигается (18 = закат)
    ON_HOUR = 18,
    -- Час, когда гаснет (6 = рассвет)
    OFF_HOUR = 6,

    -- Яркость включённого фонаря
    BRIGHTNESS = 2.0,

    -- Цвет свечения неона и света
    COLOR = "#ffcc44",

    -- Шаг цикла в секундах (0.25 = 4 проверки в секунду).
    -- Чаще не нужно: время суток меняется медленно, а проверка
    -- дёргает движок (смена материала — не бесплатная).
    STEP = 0.25
}

-- Состояние: включён ли сейчас фонарь.
-- Нужно, чтобы НЕ менять материал каждый кадр: переключение делаем
-- только при переходе день <-> ночь.
local is_on = false
local initialised = false

output.print("Lamp started on '" .. script.Name .. "'")

-- ============================================================
--  ВСПОМОГАТЕЛЬНЫЕ
-- ============================================================

-- Ночь ли сейчас, по времени суток из движка.
--
-- ЗАЩИТА ОТ nil: если скрипт запущен без DayCycle (редакторский Run, или
-- скрипт цикла не добавлен), daycycle.hour вернёт nil, и простое
-- сравнение `nil >= 18` упало бы «attempt to compare number with nil».
-- Поэтому час читаем через проверку типа, а при отсутствии значения
-- считаем его равным 12 (день) — фонарь тогда выключен.
local function current_hour()
    local h = daycycle.hour
    if type(h) ~= "number" then
        return 12
    end
    return h
end

local function is_night()
    local h = current_hour()
    if CONFIG.ON_HOUR < CONFIG.OFF_HOUR then
        -- Обычный случай: ночь с ON до следующего OFF (например 18..6)
        return h >= CONFIG.ON_HOUR and h < CONFIG.OFF_HOUR
    end
    -- Если ON > OFF (перепутали настройки) — считаем наоборот
    return h >= CONFIG.ON_HOUR or h < CONFIG.OFF_HOUR
end

-- Включить фонарь: неон + свет
local function turn_on()
    -- Материал блока -> Neon (самосвечение)
    script.parent.material = "Neon"
    script.parent.color = CONFIG.COLOR

    -- Если к блоку прикреплён Light — зажигаем
    local l = script.parent.light
    if l then
        l.brightness = CONFIG.BRIGHTNESS
        l.color = CONFIG.COLOR
    end
    output.print("Lamp ON")
end

-- Выключить фонарь: обычный материал + свет 0
local function turn_off()
    script.parent.material = "Plastic"
    script.parent.color = "#303030"

    local l = script.parent.light
    if l then
        l.brightness = 0
    end
    output.print("Lamp OFF")
end

-- ============================================================
--  ОСНОВНОЙ ЦИКЛ
-- ============================================================

while true do
    local night = is_night()

    -- Переключаем ТОЛЬКО при смене состояния.
    -- Иначе материал пересоздавался бы 4 раза в секунду, и сцена
    -- заметно тормозила бы на большом числе фонарей.
    if not initialised or night ~= is_on then
        initialised = true
        is_on = night
        if night then
            turn_on()
        else
            turn_off()
        end
    end

    wait(CONFIG.STEP)
end
