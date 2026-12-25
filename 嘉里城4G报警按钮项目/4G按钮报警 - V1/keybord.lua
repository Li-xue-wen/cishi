-- PWR_KEY 开关机键配置（模块自带电源键，长按3秒关机）
local pwr_debounce_timer = nil
local pwr_long_press_timer = nil
local pwr_long_press_ms = 3000

local function pwrkey_callback(level)
    -- 消抖 100ms
    if pwr_debounce_timer then return end
    pwr_debounce_timer = sys.timerStart(function() pwr_debounce_timer = nil end, 100)

    if level == 0 then
        log.info("PWR_KEY", "按下")

        -- 启动新长按timer前先停掉旧的
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
        end

        pwr_long_press_timer = sys.timerStart(function()
            pwr_long_press_timer = nil
            -- 3秒到期时按键仍按着 → 锁定关机
            if gpio.get(gpio.PWR_KEY) ~= 0 then
                log.info("PWR_KEY", "3秒到期，但按键已松开，取消关机")
                return
            end

            log.info("PWR_KEY", "长按触发，执行关机（已锁定关机）")
            sys.taskInit(function()
                -- 关机前 LED 同步快闪3次
                if _G.led_blink then _G.led_blink(3, 200) end
                log.info("PWR_KEY", "关机前快闪完成，执行关机")
                pm.shutdown()
            end)
        end, pwr_long_press_ms)

    else
        log.info("PWR_KEY", "松开")
        -- 长按判断timer还没到期时松开才取消
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
        end
    end
end

sys.taskInit(function()
    sys.wait(2000)
    gpio.setup(gpio.PWR_KEY, pwrkey_callback, gpio.PULLUP, gpio.BOTH)
    log.info("PWR_KEY", "PWRKEY 中断已启用（BOTH 边沿，上拉模式）")
end)

pm.power(pm.PWK_MODE, true)

-- GPIO9 SOS 键配置
--   长按3秒 → 触发SOS报警（LED持续快闪）
--   触发后1分钟自动恢复正常状态（LED恢复）；窗口期内禁止重复触发
local BIN_PIN_SOS = 9
local sos_long_press_timer = nil
local sos_long_press_ms = 2000
local sos_long_fired = false  -- 长按刚触发过, 挡住紧接着的松开事件
local sos_auto_recover_timer = nil  -- 报警自动恢复定时器(1分钟)

-- 只用硬件消抖, 不用软件消抖（避免双重消抖吞边沿）
if gpio.debounce then
    gpio.debounce(BIN_PIN_SOS, 50)
end

local function sos_callback(level)
    if level == 0 then
        -- 按下
        log.info("SOS", "按下, alarm_active=", _G.sos_alarm_active)
        sos_long_fired = false  -- 新按下, 清掉上次长按的冷却标志
        if sos_long_press_timer then
            sys.timerStop(sos_long_press_timer)
            sos_long_press_timer = nil
        end

        -- 启动长按3秒定时器
        sos_long_press_timer = sys.timerStart(function()
            sos_long_press_timer = nil
            if gpio.get(BIN_PIN_SOS) ~= 0 then
                log.info("SOS", "长按2秒到期但按键已松开，忽略")
                return
            end

            -- 报警窗口期内（触发后1分钟内），禁止重复触发
            if _G.sos_alarm_active then
                log.info("SOS", "报警窗口期内, 禁止重复触发")
                return
            end

            -- 长按3秒 → 触发SOS报警
            log.info("SOS", "长按3秒，触发SOS报警")
            _G.sos_alarm_active = true
            sos_long_fired = true  -- 标记长按刚触发, 挡这次松开
            -- 先立即点亮LED（直接驱动GPIO，不等任务调度），再启动播报 → 闪烁与播报同时开始
            if _G.led_instant_on then _G.led_instant_on() end
            app.audio_play("SOS报警成功")
            protocols.pushAlarmData()

            -- 触发后1分钟自动恢复正常状态
            sos_auto_recover_timer = sys.timerStart(function()
                sos_auto_recover_timer = nil
                log.info("SOS", "报警已持续1分钟，自动恢复正常状态")
                _G.sos_alarm_active = false
            end, 60 * 1000)

            -- 500ms后自动清冷却标志, 防止异常卡住
            sys.timerStart(function() sos_long_fired = false end, 500)
        end, sos_long_press_ms)

    else
        -- 松开
        log.info("SOS", "松开, alarm_active=", _G.sos_alarm_active)

        if sos_long_press_timer then
            -- 长按定时器还没到期 → 取消长按判定
            sys.timerStop(sos_long_press_timer)
            sos_long_press_timer = nil
        end

        -- 长按刚触发过 → 这次松开是长按之后的松手, 不是新短按
        if sos_long_fired then
            log.info("SOS", "长按刚触发过, 忽略本次松开")
            sos_long_fired = false
            return
        end

        -- 报警激活中 → 松开不触发（报警状态下短按无效，等1分钟自动恢复）
        if _G.sos_alarm_active then
            log.info("SOS", "已在报警状态, 忽略短按")
            return
        end

        -- 正常状态短按松开 → 不触发（必须长按2秒才触发）
        log.info("SOS", "正常状态短按松开, 不触发（需长按2秒）")
    end
end

gpio.setup(BIN_PIN_SOS, sos_callback, gpio.PULLUP, gpio.BOTH)

-- SOS按键状态打印：每秒一次
sys.timerLoopStart(function()
    local level = gpio.get(BIN_PIN_SOS)
    log.info("SOS按键", level == 0 and "按下" or "松开")
end, 1000)



