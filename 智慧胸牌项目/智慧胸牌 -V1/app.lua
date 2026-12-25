local mpu6xxx = require "mpu6xxx"
local bmx = require "bmx"

local pa_ctrl = gpio.setup(160,1)
local audio_power = gpio.setup(18,1)

local led1 = gpio.setup(153,0, gpio.PULLUP) --blue
local led2 = gpio.setup(147,0, gpio.PULLUP) --red

i2cid = 1
i2c_speed = i2c.SLOW

sys.taskInit(function()
    audio_power(1)
    sys.wait(1000)
    i2c.setup(i2cid,i2c_speed)
    sys.wait(500)
    mpu6xxx.init(i2cid)
    sys.wait(1000)
    bmx.init(i2cid)--初始化,传入i2c_id
    sys.wait(1000)
    while 1 do
        local bmx_data = bmx.get_data()
        -- if bmx_data.temp then
        --     log.info("bmx_data_data.temp:"..(bmx_data.temp).."°C")
        -- end
        -- if bmx_data.press then
        --     log.info("bmx_data_data.press:"..(bmx_data.press).."hPa")
        -- end
        -- if bmx_data.high then
        --     log.info("bmx_data_data.high:"..(bmx_data.high).."m")
        -- end
        -- if bmx_data.hum then
        --     log.info("bmx_data_data.hum:"..(bmx_data.hum).."%")
        -- end
        -- local temp = mpu6xxx.get_temp()--获取温度
        -- log.info("6050temp", temp)
       
        local accel = mpu6xxx.get_accel()--获取加速度
        -- log.info("6050accel", "accel.x",accel.x,"accel.y",accel.y,"accel.z",accel.z)
        local gyro = mpu6xxx.get_gyro()--获取陀螺仪
        -- log.info("6050gyro", "gyro.x",gyro.x,"gyro.y",gyro.y,"gyro.z",gyro.z)
        sys.wait(1000)
    end
end)


function audio_play(text)
    -- 通话中跳过 TTS，避免和 cc 抢 I2S 通道
    if cc and cc.quality and cc.quality() > 0 then
        log.warn("VOICE", "通话中，跳过播报", text)
        return
    end
    -- sys.taskInit 包裹：main.lua 顶层、gpio/mqtt 回调都不是协程，
    -- audio_play 里有 sys.wait 必须在协程里跑；同时让多个调用排队串行不冲突
    sys.taskInit(function()
        -- 如果正在播，先停掉再播新的
        if not exaudio.is_end() then
            exaudio.play_stop({type = 1})
            sys.wait(200)
        end
        -- 提前开 PA 等 100ms，避免 TTS 第一个字因功放启动延迟被截断
        pa_ctrl(1)
        sys.wait(100)
        exaudio.play_start({
            type = 1,               -- TTS播放
            content = text,         -- 要播的文字
            cbfnc = function(event)
                if event == exaudio.PLAY_DONE then
                    log.info("tts", "播放完毕")
                    pa_ctrl(0)
                    -- audio_power(0)
                end
            end
        })
    end)
end

sys.timerLoopStart(function()
    sys.taskInit(function()
        if protocols.getBattery()<25 then
            log.info("blinkled","电量低于25%，交替闪烁")
            controlLED({"led1", "led2"}, 2, 200)
            return
        end
        log.info("blinkled,mobile.status()", mobile.status())
        if mobile.status() == 1 then -- 已注册
            log.info("blinkled","网络正常，LED2闪一次")
            controlLED({"led2"}, 1, 300)
        else
            log.info("blinkled","网络异常，LED2常亮")
            controlLED({"led2"}, nil)
        end
        if exgnss.is_fix() then
            log.info("blinkled","GPS已定位，LED1闪两次")
            controlLED({"led1"}, 2, 300)
        else
            log.info("blinkled","GPS未定位，LED1闪一次")
            controlLED({"led1"}, 1, 500)
        end
    end)
end, 3000)


sys.subscribe("blinkled", function(colors, blinkCount, duration)
    log.info("blinkled",colors, blinkCount, duration)
    controlLED(colors, blinkCount, duration)
end)

-- 示例使用:  
--controlLED({"led1"}, 3)  -- led1闪烁3次  
--controlLED({"led2"}, 2, 500)  -- led2闪烁2次，持续500ms  
--controlLED({"led1", "led2"}, 2, 300)  -- led1和led2同时闪烁2次，持续300ms  
--controlLED({"led1", "led2"}, nil, 0, true)  -- led1和led2长亮 

function controlLED(colors, blinkCount, duration)
    sys.taskInit(function()
        -- 确保duration是有效的  
        duration = duration or 300  -- 默认闪烁持续时间为300ms  
        -- 设置LED的开关状态  
        local function setLED(color, state)
           -- led_pin_red(0)
           -- led_pin_green(0)
            if color == "led1" then    
                -- 控制led1的实现  
                if state then  
                    led1(0)
                else  
                    led1(1)
                end  
            elseif color == "led2" then  
                -- 控制led2的实现  
                if state then  
                    led2(0)
                else  
                    led2(1)
                end  
            end  
        end
        -- 如果设置为长亮，直接开启灯并返回  
        if blinkCount==nil then  
            for _, color in ipairs(colors) do  
                setLED(color, true)  -- 长亮  
            end
            return  
        end  
        -- 闪烁逻辑  
        for i = 1, blinkCount do  
            for _, color in ipairs(colors) do  
                setLED(color,true)   -- 开灯  
            end  
            sys.wait(duration)  -- 保持duration毫秒  
            for _, color in ipairs(colors) do  
                setLED(color, false)  -- 关灯  
            end  
            sys.wait(duration) -- 关闭后间隔duration毫秒  
        end
    end)
end


-- ==================== 当前时间播报 ====================
local CN_NUM = {"零", "一", "二", "三", "四", "五", "六", "七", "八", "九"}

-- 0~59 转中文读法：5→五，12→十二，20→二十，35→三十五
local function cn_num(n)
    if n < 10 then return CN_NUM[n + 1] end
    if n < 20 then
        return "十" .. (n % 10 == 0 and "" or CN_NUM[n % 10 + 1])
    end
    local ten, one = math.floor(n / 10), n % 10
    return CN_NUM[ten + 1] .. "十" .. (one == 0 and "" or CN_NUM[one + 1])
end

-- 时间是否已同步：GNSS/NTP 对时之前 os.time() 是很小的值
local function time_valid()
    local t = os.time()
    return t and t > 1700000000
end

-- 生成"现在是北京时间十二点二十"，时间无效返回 nil
function get_time_text()
    if not time_valid() then return nil end
    -- 用 !*t 取 UTC 再手动加 8 小时，避免设备时区没设导致偏差
    local d = os.date("!*t", os.time() + 8 * 3600)
    local h, m = d.hour, d.min
    local hstr = (h == 0) and "零" or cn_num(h)
    local mstr
    if m == 0 then
        mstr = "整"
    elseif m < 10 then
        mstr = "零" .. CN_NUM[m + 1]
    else
        mstr = cn_num(m)
    end
    return "现在是北京时间" .. hstr .. "点" .. mstr
end

-- 播报当前时间；时间没同步就先 NTP 对时，还不对就提示
function audio_play_time()
    sys.taskInit(function()
        if not time_valid() and socket and socket.sntp then
            log.info("VOICE", "时间未同步，先 NTP 对时")
            socket.sntp()
            sys.waitUntil("NTP_UPDATE", 5000)
        end
        local text = get_time_text()
        if not text then
            log.warn("VOICE", "时间未同步，无法播报时间")
            audio_play("时间未同步，请稍后重试")
            return
        end
        log.info("VOICE", "播报时间", text)
        audio_play(text)
    end)
end


return {
    audio_play=audio_play,
    audio_play_time=audio_play_time,
    get_time_text=get_time_text
}
