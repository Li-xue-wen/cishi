PROJECT = "air700ech"
VERSION = "001.000.002"

log.info("main", PROJECT, VERSION)

-- 跨模块共享的设备状态（心跳 01 类型要用）
--   motion : 0 = 静止, 1 = 运动（初始化/传感器未就绪保守也记 1）
--   wear   : 0 = 未佩戴, 1 = 已佩戴
-- 在 require 任何业务模块之前初始化，避免加载顺序问题
_G.helmet_status = _G.helmet_status or { motion = 1, wear = 1 }

  
-- sys库是标配
_G.sys = require("sys")
--[[特别注意, 使用http库需要下列语句]]
_G.sysplus = require("sysplus")

require "fota"
require "flashled"
app = require "app"

protocols=require "protocols"
system_cfg=require "system_cfg"
mqttfun=require("mqttfun")

if wdt then
    --添加硬狗防止程序卡死，在支持的设备上启用这个功能
    wdt.init(9000)--初始化watchdog设置为9s
    sys.timerLoopStart(wdt.feed, 3000)--3s喂一次狗
end
log.info("main", "air700ech")

require "keybord"
require "gnss"
require "imu"
require "wifi_bw20"
require "lbs"
require "electric_detector"   -- JW0858 近电报警检测（ADC0，3s一轮1s采样，有电压立刻报，连续1s全0解除，30s节拍语音，13类型第3字段上报）

exaudio = require "exaudio"

app.voice_set()

app.audio_play("开机")

-- ============================================================
-- GPIO17：开机后配置为推挽输出，立即拉高并保持高电平（用户指定）
--   · 推挽输出（PUSHPULL）：真正输出 VCC 高电平，不要 PULLUP（上拉电流不够）
--   · 放在所有模块 require 完成之后，避免与外设初始化引脚复用冲突
-- ============================================================
local _gpio17_out = gpio.setup(17, 1, gpio.PUSHPULL)
_gpio17_out(1)   -- 保险再写一次（setup 默认已是 1，再拉一次确保稳定）
log.info("main", "GPIO17 配置为推挽输出，已拉高保持高电平，句柄:", tostring(_gpio17_out))

-- ============================================================
-- GPIO15：开机后配置为推挽输出，立即拉高并保持高电平（用户指定）
-- ============================================================
local _gpio15_out = gpio.setup(15, 1, gpio.PUSHPULL)
_gpio15_out(1)
log.info("main", "GPIO15 配置为推挽输出，已拉高保持高电平，句柄:", tostring(_gpio15_out))

-- ============================================================
-- ADC1 电压采集：每秒打印一次（单位 mV）
--   · 量程复用 electric_detector 已设的 ADC_RANGE_MAX（0~3.8V 内部分压）
--   · adc.get(1) 返回值单位 mV，-1 表示读取失败
-- ============================================================
sys.taskInit(function()
    if adc and adc.setRange then
        adc.setRange(adc.ADC_RANGE_MAX)
    end
    if not adc or not adc.open(1) then
        log.error("ADC1", "ADC1 打开失败，请检查引脚复用/固件")
        return
    end
    log.info("ADC1", "ADC1 电压采集已启动，1s 打印一次")
    while true do
        local mv = adc.get(1)
        if mv and mv >= 0 then
            log.info("ADC1", "电压:", mv, "mV")
        else
            log.warn("ADC1", "读取失败:", tostring(mv))
        end
        sys.wait(1000)
    end
end)

-- ============================================================
-- BMP280 温度检测：每 10 秒读一次并打印
--   · 硬件接 I2C1，与 MPU6050 + ES8311 音频共用同一总线（imu.lua 也是 i2cid=1）
--   · 速度保持 i2c.FAST，与 imu.lua 一致，避免速度来回切换影响 6050
--   · 语音播放期间 codec 会占总线，本次读取失败由 pcall 兜底，下一轮自动恢复
--   · bmx 驱动自动识别器件（BMP180/BMP280/BME280/BME680），地址 0x76/0x77
--   · bmx.init / bmx.get_data 内部含 sys.wait，必须在协程中调用
-- ============================================================
sys.taskInit(function()
    local bmx = require "bmx"
    local BMX_I2C_ID = 1
    sys.wait(3000)  -- 等外设上电稳定
    i2c.setup(BMX_I2C_ID, i2c.FAST)
    if not bmx.init(BMX_I2C_ID) then
        log.error("BMP280", "初始化失败，请检查 I2C1 接线/器件地址(0x76/0x77)")
        return
    end
    log.info("BMP280", "初始化成功，每 10 秒读取一次温度")
    while true do
        local ok, data = pcall(bmx.get_data)
        if ok and data and data.temp then
            log.info("BMP280", string.format("温度: %.2f °C", data.temp))
        else
            log.warn("BMP280", "温度读取失败:", tostring(data))
        end
        sys.wait(10000)
    end
end)

-- 用户代码已结束---------------------------------------------
-- 结尾总是这一句
sys.run()
-- sys.run()之后后面不要加任何语句!!!!!

