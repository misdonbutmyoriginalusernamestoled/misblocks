-- ==================== light_test.lua ====================
-- Проверочный скрипт компонента Light (script.parent.light).
-- Каждые 5 секунд меняет у света по очереди:
--   1) ЦВЕТ         2) ДАЛЬНОСТЬ (Range)   3) ТИП Point -> Spot
--   4) ЯРКОСТЬ       ... и так по кругу.
--
-- Как использовать:
--   1) ПКМ по блоку в Explorer -> Add Element -> Script (скрипт на блоке)
--   2) ПКМ по этому же блоку -> Light (свет прикрепится к блоку)
--   3) Выберите скрипт, вставьте код и нажмите Run (или Play).
--
-- Отладка: output.print(...) пишет шаги в консоль редактора (Output).

step = 0

while true do
    -- script.parent может быть nil (мировой скрипт без выбранного блока)
    if not script.parent then
        output.print("LIGHT: script.parent is nil (world script?) - select a block")
        wait(5)
    elseif not script.parent.light then
        output.print("LIGHT: no light attached to this block (make one via RMB -> Light)")
        wait(5)
    else
        step = step + 1
        turn = step % 4
        output.print("LIGHT: step " .. step .. " (turn " .. turn .. ")")

        if turn == 1 then
            -- 1) ЦВЕТ: красный -> зелёный -> синий -> красный ...
            c = script.parent.light.color
            output.print("LIGHT: color was " .. c)
            if c == "#ff0000" then
                script.parent.light.color = "#00ff00"
            elseif c == "#00ff00" then
                script.parent.light.color = "#0000ff"
            else
                script.parent.light.color = "#ff0000"
            end
            output.print("LIGHT: color now " .. script.parent.light.color)
        elseif turn == 2 then
            -- 2) ДАЛЬНОСТЬ: 5 -> 30 -> 5 ...
            r = script.parent.light.range
            output.print("LIGHT: range was " .. r)
            if r < 20 then
                script.parent.light.range = 30
            else
                script.parent.light.range = 5
            end
            output.print("LIGHT: range now " .. script.parent.light.range)
        elseif turn == 3 then
            -- 3) ТИП: обычный (Point) -> Spot (луч ВНИЗ, широкий угол 90°)
            t = script.parent.light.type
            output.print("LIGHT: type was " .. t)
            script.parent.light.type = "Spot"
            script.parent.light.facing = "Bottom"
            script.parent.light.angle = 90
            output.print("LIGHT: type now " .. script.parent.light.type)
            output.print("LIGHT: facing now " .. script.parent.light.facing)
            output.print("LIGHT: angle now " .. script.parent.light.angle)
        else
            -- 4) ЯРКОСТЬ: 0.5 -> 8 -> 0.5 ...
            b = script.parent.light.brightness
            output.print("LIGHT: brightness was " .. b)
            if b < 5 then
                script.parent.light.brightness = 8
            else
                script.parent.light.brightness = 0.5
            end
            output.print("LIGHT: brightness now " .. script.parent.light.brightness)
        end
    end

    wait(5)
end