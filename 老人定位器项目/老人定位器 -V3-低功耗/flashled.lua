-- GPS指示灯：GPIO20（低电平点亮）
local led_pin = gpio.setup(20, 1, gpio.PULLUP)

-- GPS状态指示任务
--   已定位：常亮
--   未定位：每2秒闪一次
sys.taskInit(function()
    while not exgnss do sys.wait(100) end
    while true do
        if _G.lp_sleeping then
            -- 休眠期间灭灯，并长期等待，避免 200ms/1000ms 定时器把 CPU 唤醒
            led_pin(1)
            sys.waitUntil("lp_wake", 10 * 60 * 1000)
        elseif exgnss.is_fix() then
            -- 已定位：每 3 秒快闪两次
            led_pin(0)
            sys.wait(100)
            led_pin(1)
            sys.wait(100)
            led_pin(0)
            sys.wait(100)
            led_pin(1)
            sys.wait(2700)
        else
            -- 未定位：每 2 秒闪一次（亮100ms，灭1900ms）
            led_pin(0)
            sys.wait(100)
            led_pin(1)
            sys.wait(1900)
        end
    end
end)

-- ==================== GPIO22 按键：长按3秒关机 / 三击触发SOS ====================
-- 按键一端接 GPIO22，另一端串4.7K电阻接3.3V（内部下拉，按下为高电平）
-- 同一个按键，两种触发方式靠"是否松开"天然区分：
--   长按关机：按下后持续按住 ≥ 3秒（中途不松开）
--   三击SOS  ：5秒内完成 3 次完整点击（按下→松开各算一次）
-- 无冷却期：触发后可立即再次触发

local PRESS_HOLD_MS = 3000       -- 长按关机阈值（毫秒）
local SOS_TRIGGER_CLICKS = 3     -- SOS 触发所需点击次数
local SOS_WINDOW_MS = 5000       -- 三击时间窗口（毫秒）
local KEY_DEBOUNCE_MS = 50       -- 按键消抖时间（毫秒）

sys.taskInit(function()
    sys.wait(2000)  -- 等待系统稳定
    local key = gpio.setup(22, nil, gpio.PULLDOWN)

    local click_count = 0          -- 已完成的点击次数
    local first_press_ms = 0       -- 第一次按下时刻（相对毫秒，从任务起算）
    local task_ms = 0              -- 任务累计运行毫秒（模拟毫秒计时）

    -- PSM+ 下唤醒那一下按键由 AON 硬件捕获，Lua 启动后轮询不到，这一击必然丢失。
    -- 这里通过开机原因补记为第 1 击：r1==2 表示 WAKEUP 脚唤醒，r4==32 即 2^5 = WAKEUP5(GPIO22)
    -- 效果：休眠中按第 1 下唤醒，开机后 3 秒内再按 2 下即触发 SOS（操作习惯仍是连按 3 下）
    do
        local r1, _, _, r4 = pm.lastReson()
        if r1 == 2 and r4 == 32 then
            click_count = 1
            first_press_ms = 0
            log.info("KEY", "GPIO22按键唤醒，唤醒点击补记为第1击")
        end
    end

    -- 按键稳定状态：level 持续 timeout_ms 不跳变才返回 true，同时推进 task_ms
    local function wait_stable(level, timeout_ms)
        local t = 0
        while t < timeout_ms do
            if key() ~= level then
                task_ms = task_ms + t
                return false
            end
            sys.wait(10)
            task_ms = task_ms + 10
            t = t + 10
        end
        return key() == level
    end

    while true do
        -- 休眠期间停止轮询：靠 GPIO22 下降沿中断唤醒（见 low_power.lua）
        if _G.lp_sleeping then
            click_count = 0
            first_press_ms = 0
            sys.waitUntil("lp_wake", 10 * 60 * 1000)
        end

        -- 连按窗口超时：第一次按下后超过 SOS_WINDOW_MS 还没凑够 3 次，清零重来
        if click_count > 0 and (task_ms - first_press_ms) > SOS_WINDOW_MS then
            log.info("KEY", "连按超时，重置", click_count, "→ 0")
            click_count = 0
            first_press_ms = 0
        end

        local raw = key()
        if raw == 1 then
            -- 疑似按下（高电平）：消抖确认
            if wait_stable(1, KEY_DEBOUNCE_MS) then
                local press_ms = task_ms  -- 按下瞬间的累计毫秒
                log.info("KEY", "按下")

                if click_count == 0 then
                    first_press_ms = press_ms  -- 第一次按下记窗口起点
                end

                -- 按住期间同时检测：
                --   - 时长 ≥ 3000ms → 长按关机
                --   - 按键松开     → 跳出循环，算一次点击
                local pressed = true
                while pressed do
                    sys.wait(50)
                    task_ms = task_ms + 50
                    local dur = task_ms - press_ms
                    if key() == 0 then
                        pressed = false
                    elseif dur >= PRESS_HOLD_MS then
                        log.info("KEY", "长按", dur, "ms → 触发关机")
                        if audio_play_text then
                            audio_play_text("关机", 6000)
                        end
                        pm.shutdown()
                        return
                    end
                end

                -- 松开了（回到低电平），消抖确认
                if not wait_stable(0, KEY_DEBOUNCE_MS) then
                    log.info("KEY", "松开消抖失败，重置计数")
                    click_count = 0
                    first_press_ms = 0
                    sys.wait(50)
                    task_ms = task_ms + 50
                else
                    -- 一次完整点击完成
                    click_count = click_count + 1
                    local elapsed = task_ms - first_press_ms
                    log.info("KEY", "松开", "计数", click_count, "/", SOS_TRIGGER_CLICKS,
                             "窗口", elapsed, "/", SOS_WINDOW_MS, "ms")

                    -- 达到 3 次 且 仍在窗口内 → 触发 SOS
                    if click_count >= SOS_TRIGGER_CLICKS and elapsed <= SOS_WINDOW_MS then
                        log.info("KEY", "三击SOS触发!")
                        -- SOS 后进入寻找模式：常醒，心跳+GPS 每分钟上报一次
                        lp_set_find_mode(1)
                        local has_net = mobile and mobile.status() == 1
                        if has_net then
                            if protocols and protocols.pushAlarmData then
                                protocols.pushAlarmData()
                            end
                            if audio_play_text then
                                sys.taskInit(function()
                                    sys.wait(100)
                                    audio_play_text("SOS已发送", 5000)
                                end)
                            end
                        else
                            log.warn("KEY", "无4G网络，跳过SOS上报")
                            if audio_play_text then
                                sys.taskInit(function()
                                    sys.wait(100)
                                    audio_play_text("网络异常，请稍后重试", 5000)
                                end)
                            end
                        end
                        -- 重置计数，允许立即再次触发
                        click_count = 0
                        first_press_ms = 0
                    end
                end
            end
        else
            sys.wait(20)
            task_ms = task_ms + 20
        end
    end
end)
