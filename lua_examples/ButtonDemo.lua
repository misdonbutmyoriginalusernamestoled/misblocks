-- ================= ButtonDemo.lua =================
-- Кнопка: блок с ClickDetector, Sound и TextLabel.
-- При клике: звук, смена подписи и цвета, счёт нажатий.
-- События: OnClick / OnRightClick / OnWheelClick / OnTouch / PlayerTouch(who)
-- Компоненты из скрипта: script.parent.sound / script.parent.textlabel / script.parent.detect

local count = 0
local on = false

function OnClick()
    count = count + 1
    on = not on
    script.parent.sound.volume = 0.7
    script.parent.sound.play()                 -- проиграть звук
    if on then
        script.parent.textlabel.text = "ВКЛ (" .. count .. ")"
        script.parent.textlabel.color = "#00ff88"
    else
        script.parent.textlabel.text = "ВЫКЛ (" .. count .. ")"
        script.parent.textlabel.color = "#ff4444"
    end
    output.print("клик #" .. count)
end

function OnRightClick()
    output.print("правый клик")
end

function OnWheelClick()
    output.print("клик колесом")
end

function OnTouch()
    output.print("касание: кто-то рядом")
end

function PlayerTouch(who)
    -- who: "client" (сам игрок), "any", или ник удалённого игрока
    output.print("коснулся: " .. who)
end

-- Скрипт продолжает жить: события выполняются поверх wait().
while true do
    wait(0.5)
end