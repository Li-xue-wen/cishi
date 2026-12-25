local led_pin_green = gpio.setup(7, 1, gpio.PULLUP)
local led_pin_red = gpio.setup(20, 1, gpio.PULLUP)

sys.taskInit(function()
    for i = 1, 3 do
        led_pin_green(0)
        sys.wait(100)
        led_pin_green(1)
        sys.wait(100)
    end
end)

local last_battery_warn = 0

-- ====== 0% 电量关机状态机（用户指定）======
--   首次命中 0% (电压 ≤ 2.7V)：
--     1) 播报「电量低，设备即将关机」（替代原「电量低，请充电」）
--     2) 启动 10 分钟定时器 → 到时 pm.shutdown() 关机
--     3) 充电救回（电量重新 > 0%）→ 取消定时器 + 复位 flag，避免下次再到 0% 时不触发
local LOW_BATT0_SHUTDOWN_MS = 10 * 60 * 1000   -- 10 分钟 = 600000ms
local lowBatt0Armed         = false            -- true = 已触发过 0%，不重复播报/重启定时器
local lowBatt0Timer         = nil              -- 10 分钟关机定时器句柄，充电救回时要 stop

local function lowBatt0_cancelIfArmed(reason)
    if not lowBatt0Armed and not lowBatt0Timer then return end
    if lowBatt0Timer then
        sys.timerStop(lowBatt0Timer)
        lowBatt0Timer = nil
    end
    if lowBatt0Armed then
        log.info("blinkled", "0%关机倒计时已取消("..reason..")，flag已复位")
        lowBatt0Armed = false
    end
end

local function lowBatt0_triggerOnce()
    if lowBatt0Armed then return end   -- 一次性：命中过就不重复触发
    lowBatt0Armed = true

    -- 取消旧的（如果有的话，保险）
    if lowBatt0Timer then
        sys.timerStop(lowBatt0Timer)
        lowBatt0Timer = nil
    end

    -- 1) 用户指定播报内容
    app.audio_play("电量低，设备即将关机")

    -- 2) 10 分钟后关机
    lowBatt0Timer = sys.timerStart(function()
        log.warn("blinkled", "★★★ 0%电量 10分钟倒计时到，执行关机 pm.shutdown() ★★★")
        lowBatt0Timer = nil
        -- 保险 pcall，关机 API 抛也不影响
        local ok, err = pcall(pm.shutdown)
        if not ok then
            log.error("blinkled", "pm.shutdown() 失败(1.5s后rtos重启兜底):", err)
            sys.timerStart(function() rtos.reboot() end, 1500)
        end
    end, LOW_BATT0_SHUTDOWN_MS)

    log.warn("blinkled", "首次检测到电量=0% → 已播报【电量低，设备即将关机】+"
        ..tostring(LOW_BATT0_SHUTDOWN_MS/60000).."分钟后关机，定时器句柄:", lowBatt0Timer)
end

sys.taskInit(function()
    while not protocols do
        sys.wait(100)
    end
    sys.wait(2000)
    local battery = protocols.getBattery()
    -- ====== 启动时首次电量判断（分 0% 和 1~19% 两档）======
    if battery == 0 then
        lowBatt0_triggerOnce()
    elseif battery < 20 then
        app.audio_play("电量低，请充电")
    end
    last_battery_warn = os.time()
    while true do
        battery = protocols.getBattery()

        -- ====== 优先级 1：电量 = 0%（用户指定关机档）======
        --   LED 行为 & 播报间隔：和低于 20% 完全一致（用户要求）
        --   区别：播报文案 =「电量低，设备即将关机」（不是「请充电」）
        --         首次命中时额外启动 10 分钟关机定时器（一次性，不重复）
        if battery == 0 then
            -- ① 首次命中 → 一次性启动 10 分钟关机定时器（内部 armed flag 防重复）
            lowBatt0_triggerOnce()

            -- ② LED 红绿闪烁：与 <20% 完全一致的节奏（用户要求「LED不变」）
            log.info("blinkled", string.format(
                "电量=0%%，10分钟关机倒计时中(armed=%s)，红绿闪烁（同<20%%）",
                tostring(lowBatt0Armed)))
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)
            sys.wait(200)
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)

            -- ③ 播报时间间隔：与 <20% 完全一致（每 60s 一次，last_battery_warn 去重）
            --    （用户要求「播报时间间隔也不要变」）
            local now = os.time()
            if now - last_battery_warn >= 60 then
                last_battery_warn = now
                -- 0% 档：文案是「设备即将关机」（不是「请充电」）
                app.audio_play("电量低，设备即将关机")
            end
            sys.wait(2600)
            goto continue
        else
            -- ====== 电量 > 0%：如果之前进过 0% 关机倒计时（插充电器救回）→ 取消 ======
            if lowBatt0Armed or lowBatt0Timer then
                lowBatt0_cancelIfArmed("电压回升，电量恢复到"..tostring(battery).."%")
            end
        end

        -- ====== 优先级 2：电量 1%~19%（原有低电量提醒档，完全保持原行为）======
        if battery < 20 then
            log.info("blinkled", "电量低于20%，红绿闪烁")
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)
            sys.wait(200)
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)
            local now = os.time()
            if now - last_battery_warn >= 60 then
                last_battery_warn = now
                app.audio_play("电量低，请充电")
            end
            sys.wait(2600)
            goto continue
        end
        ::continue::
        log.info("blinkled,mobile.status()", mobile.status())
        if mobile.status() == 1 then
            log.info("blinkled", "网络正常，绿灯闪一次")
            led_pin_green(0)
            sys.wait(100)
            led_pin_green(1)
            sys.wait(4900)
        else
            log.info("blinkled", "网络异常，绿灯快闪三次")
            for i = 1, 3 do
                led_pin_green(0)
                sys.wait(100)
                led_pin_green(1)
                sys.wait(100)
            end
            sys.wait(2600)
        end
    end
end)

sys.taskInit(function()
    sys.wait(3000)
    while true do
        if exgnss.is_fix() then
            log.info("blinkled", "GPS已定位，红灯闪一次")
            led_pin_red(0)
            sys.wait(100)
            led_pin_red(1)
            sys.wait(4900)
        else
            log.info("blinkled", "GPS未定位，红灯快闪三次")
            for i = 1, 3 do
                led_pin_red(0)
                sys.wait(100)
                led_pin_red(1)
                sys.wait(100)
            end
            sys.wait(2600)
        end
    end
end)

sys.subscribe("blinkled", function(colors, blinkCount, duration)
    log.info("blinkled", colors, blinkCount, duration)
    local function setLED(color, state)
        if color == "red" then
            led_pin_red(state and 0 or 1)
        elseif color == "green" then
            led_pin_green(state and 0 or 1)
        end
    end
    duration = duration or 300
    if blinkCount == nil then
        for _, color in ipairs(colors) do
            setLED(color, true)
        end
        return
    end
    for i = 1, blinkCount do
        for _, color in ipairs(colors) do
            setLED(color, true)
        end
        sys.wait(duration)
        for _, color in ipairs(colors) do
            setLED(color, false)
        end
        sys.wait(duration)
    end
end)