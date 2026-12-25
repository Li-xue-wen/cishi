--[[
@module  led_blink_app
@summary BMP280 气压传感器测试
@version 1.0
@date    2025.11.21
@usage
本功能：
1、自动检测 BMP280/BME280 气压传感器
2、每秒读取温度、气压、海拔数据并打印日志
]]

-- ==================== BMP280 气压计 ====================
local bmx = require "bmx"

local I2C_ID = 1  -- 使用 I2C1

-- BMP280 初始化和读取任务
sys.taskInit(function()
    sys.wait(2000)  -- 等系统稳定

    log.info("BMP280", "开始初始化...")

    -- 初始化 I2C
    if i2c.setup(I2C_ID, i2c.FAST) ~= 1 then
        log.error("BMP280", "I2C", I2C_ID, "初始化失败")
        return
    end
    log.info("BMP280", "I2C", I2C_ID, "初始化成功")

    -- 初始化 BMP280（自动探测地址 0x76/0x77，自动识别芯片）
    local bmx_ok = bmx.init(I2C_ID)
    if not bmx_ok then
        log.warn("BMP280", "初始化失败，未检测到气压计，跳过")
        return
    end
    log.info("BMP280", "初始化成功，开始读取数据")

    while true do
        local ok2, bmx_data = pcall(bmx.get_data)
        if ok2 and bmx_data and bmx_data.temp then
            log.info(string.format("BMP280 温度: %.1f °C", bmx_data.temp))
            if bmx_data.press then
                log.info(string.format("BMP280 气压: %.1f hPa", bmx_data.press))
            end
            if bmx_data.high then
                log.info(string.format("BMP280 海拔: %.1f m", bmx_data.high))
            end
            if bmx_data.hum then
                log.info(string.format("BMP280 湿度: %.1f %%", bmx_data.hum))
            end
        else
            log.warn("BMP280", "读取失败，跳过本次")
        end
        sys.wait(1000)
    end
end)
