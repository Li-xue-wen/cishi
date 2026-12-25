-- PWR_KEY 开关机键配置
--   长按 ≥3 秒（按住）→ 播报"关机"后 pm.shutdown()，锁定关机后松开不中止也不触发头灯
--   短按（3 秒内松开）→ 切换 GPIO15 头灯开/关
local pwr_debounce_timer = nil
local pwr_long_press_timer = nil
local pwr_long_press_ms = 3000

-- 头灯状态（PWR_KEY 短按切换；GPIO15 高电平=亮）
local HEADLIGHT_PIN = 15
local headlight_pin = gpio.setup(HEADLIGHT_PIN, 0, gpio.PUSHPULL)
local headlight_on = false

local function toggle_headlight()
    headlight_on = not headlight_on
    headlight_pin(headlight_on and 1 or 0)
    log.info("PWR_KEY", "短按，头灯:", headlight_on and "打开" or "关闭")
end

local function pwrkey_callback(level)
    -- 消抖 100ms（沿抖过滤）
    if pwr_debounce_timer then return end
    pwr_debounce_timer = sys.timerStart(function() pwr_debounce_timer = nil end, 100)

    if level == 0 then
        log.info("PWR_KEY", "按下")

        -- 【修复1】启动新长按timer前先停掉旧的，防止短按抖动多次启动→句柄覆盖→松开关不掉
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
        end

        pwr_long_press_timer = sys.timerStart(function()
            pwr_long_press_timer = nil

            -- 【修复2】3秒到期时只做这一次确认：按键仍按着 → 锁定关机，之后播报期间松开也不中止
            --   用户要求：播报前确定关机 → 播报后自动关机 → 播报期间按键不做任何处理
            if gpio and gpio.get and gpio.get(gpio.PWR_KEY) ~= 0 then
                log.info("PWR_KEY", "3秒到期，但按键已松开，取消关机")
                return
            end

            log.info("PWR_KEY", "长按触发，播报关机提示（已锁定关机）")
            sys.taskInit(function()
                app.audio_play("关机")
                sys.wait(1000)
                -- 播报期间松开不处理（按用户要求），播报完直接关机
                log.info("PWR_KEY", "语音播报完成，执行关机")
                pm.shutdown()
            end)
        end, pwr_long_press_ms)

    else
        log.info("PWR_KEY", "松开")
        -- 长按 timer 还没到期就松开 → 短按 → 切换头灯；
        -- 长按已触发（timer 已为 nil）→ 不做头灯动作（即将关机或已关机）
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
            toggle_headlight()
        end
    end
end

sys.taskInit(function()
    sys.wait(2000)
    gpio.setup(gpio.PWR_KEY, pwrkey_callback, gpio.PULLUP, gpio.BOTH)
    log.info("PWR_KEY", "PWRKEY 中断已启用（BOTH 边沿，上拉模式）")
end)

pm.power(pm.PWK_MODE, true)

-- GPIO26 SOS 键配置（长按1秒触发报警）
local BIN_PIN_SOS = 26
local sos_timer = nil
local sos_triggered = false

if gpio.debounce then
    gpio.debounce(BIN_PIN_SOS, 50)
end

gpio.setup(BIN_PIN_SOS, function()
    local level = gpio.get(BIN_PIN_SOS)

    if level == 0 then
        sos_triggered = false
        sos_timer = sys.timerStart(function()
            sos_timer = nil
            sos_triggered = true
            log.info("SOS触发")
            app.audio_play("您的SOS求助已发送")
            protocols.pushAlarmData()
        end, 1000)
    else
        if sos_timer then
            sys.timerStop(sos_timer)
            sos_timer = nil
        end
        sos_triggered = false
    end
end, gpio.PULLUP)

-- GPIO15 头灯输出由上方 PWR_KEY 短按切换控制（默认关闭），此处不再重复配置

-- GPIO16 按键录音配置（单击开始录音，再次单击停止录音，最长30秒自动结束）
--   新流程：单击→开始录音 → 再次单击→停止录音 → 直接分段上传（取消回放）
local BTN_PIN_RECORD = 16
local RECORD_MAX_SEC = 10
local RECORD_PATH = "/ram/record.amr"
local is_recording = false
local last_record_level = 1   -- 上一次读到的电平，用来检测 1→0 按下边沿

if gpio.debounce then
    gpio.debounce(BTN_PIN_RECORD, 50)
end

-- BOTH: 双边沿都触发；但下面只处理 1→0 按下边沿，松开（0→1）直接忽略
gpio.setup(BTN_PIN_RECORD, function()
    local level = gpio.get(BTN_PIN_RECORD)

    -- 只有「上次是高、这次是低」才算一次有效按下，防抖/松开边沿全部丢弃
    if last_record_level == 1 and level == 0 then
        log.info("录音按键", "检测到按下边沿")

        -- 有播报正在进行 → 先打断，不触发录音逻辑
        if not exaudio.is_end() then
            log.info("录音按键", "打断播报")
            exaudio.play_stop()
        elseif not is_recording then
            log.info("录音按键", "开始录音")
            local ok = exaudio.record_start({
                format = exaudio.AMR_NB,
                time   = RECORD_MAX_SEC,
                path   = RECORD_PATH,
                cbfnc  = function(event)
                    if event == exaudio.RECORD_DONE then
                        log.info("录音", "录音完成，直接分段上传")
                        is_recording = false
                        pushAudioData(RECORD_PATH)
                    end
                end
            })
            if ok then
                is_recording = true
            else
                log.error("录音", "record_start 失败")
            end
        else
            log.info("录音按键", "停止录音")
            is_recording = false
            exaudio.record_stop()   -- 触发 RECORD_DONE → 回调里 pushAudioData
        end
    end
    last_record_level = level   -- 无论是不是按下边沿，都更新为当前实际电平
end, gpio.PULLUP, gpio.BOTH)

-- ADC1 脱帽检测（替代原 GPIO6 电平检测，GPIO6 不再使用）
-- 判定：ADC1 电压 > 1.5V = 脱帽（未佩戴）；≤ 1.5V = 已佩戴
-- ADC1 通道的打开与量程设置在 main.lua 的 ADC1 采集任务里（ADC_RANGE_MAX 0~3.8V），这里直接 adc.get(1)
-- 检测到超阈值后 1 秒再确认，仍超阈值才判定为脱帽；回落到阈值以下立即恢复已佩戴
local ADC_WEAR_CH = 1
local ADC_OFF_THRESHOLD_MV = 1500     -- 脱帽阈值（mV）
local adc_off_check_timer = nil
local is_wearing = true

-- 统一的「设置佩戴状态」辅助函数：改 local is_wearing 的同时，同步写心跳用的全局共享表
--   已佩戴(true)  → helmet_status.wear = 1
--   未佩戴(false) → helmet_status.wear = 0
local function set_wearing(v)
    is_wearing = v
    _G.helmet_status = _G.helmet_status or { motion = 1, wear = 1 }
    _G.helmet_status.wear = is_wearing and 1 or 0
end
set_wearing(true)  -- 初始状态同步写全局（默认：已佩戴）

sys.taskInit(function()
    while true do
        local mv = adc and adc.get(ADC_WEAR_CH) or -1
        if mv and mv > ADC_OFF_THRESHOLD_MV then
            -- 超阈值：启动 1 秒确认（已处于脱帽状态或确认中则不重复启动）
            if is_wearing and not adc_off_check_timer then
                log.info("传感器", "ADC1", mv, "mV > 1500mV，启动1秒脱帽确认")
                adc_off_check_timer = sys.timerStart(function()
                    adc_off_check_timer = nil
                    local v = adc.get(ADC_WEAR_CH)
                    if v and v > ADC_OFF_THRESHOLD_MV then
                        set_wearing(false)
                        log.info("传感器", "佩戴状态: 未佩戴(脱帽)，ADC1:", v, "mV")
                    end
                end, 1000)
            end
        elseif mv and mv >= 0 then
            -- 阈值以下：取消待确认的脱帽判定，恢复已佩戴（仅在状态变化时打日志）
            if adc_off_check_timer then
                sys.timerStop(adc_off_check_timer)
                adc_off_check_timer = nil
            end
            if not is_wearing then
                set_wearing(true)
                log.info("传感器", "佩戴状态: 已佩戴，ADC1:", mv, "mV")
            end
        end
        -- mv = -1 为读取失败（如 ADC 尚未打开），本轮不处理，200ms 后重试
        sys.wait(200)
    end
end)