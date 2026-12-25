-- 按键逻辑：GPIO164 长按3秒触发SOS / PWRKEY 长按3秒播报后关机

local SOS_PIN = 164
local PWRKEY_PIN = gpio.PWR_KEY
local LONGPRESS_MS = 3000

local sosTimer = nil
local pwrTimer = nil

-- ============ SOS按键: GPIO164, PULLUP + 轮询检测 ============
-- WGPIO中断不触发, 但PULLUP能正确读到电平, 用轮询
local sosPressed = false
gpio.setup(SOS_PIN, function() end, gpio.PULLUP)

sys.taskInit(function()
    sys.wait(1000)
    log.info("SOS", "初始电平:", gpio.get(SOS_PIN), "开始检测")
    while true do
        local level = gpio.get(SOS_PIN)
        if level == 0 and not sosPressed then
            sosPressed = true
            log.info("SOS", "按下检测到")
            sosTimer = sys.timerStart(function()
                log.info("SOS触发")
                app.audio_play("SOS报警成功")
                protocols.pushSOSData()
            end, LONGPRESS_MS)
        elseif level == 1 and sosPressed then
            sosPressed = false
            if sosTimer then
                sys.timerStop(sosTimer)
                sosTimer = nil
            end
        end
        sys.wait(50)
    end
end)

-- ============ 关机按键: PWRKEY, 中断检测, 长按3秒播报后关机 ============
pm.power(pm.PWK_MODE, true)

if gpio.debounce then
    gpio.debounce(PWRKEY_PIN, 10)
end

gpio.setup(PWRKEY_PIN, function()
    local level = gpio.get(PWRKEY_PIN)
    if level == 0 then
        -- 按下: 启动3秒长按关机定时器
        pwrTimer = sys.timerStart(function()
            log.info("关机触发")
            app.audio_play("设备即将关机")
            sys.timerStart(pm.shutdown, 3000)
        end, LONGPRESS_MS)
    else
        -- 松开: 不足3秒, 取消关机
        if pwrTimer then
            sys.timerStop(pwrTimer)
            pwrTimer = nil
        end
    end
end, gpio.PULLUP)
