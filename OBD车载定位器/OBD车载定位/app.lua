local bmx = require "bmx"

i2cid = 1
i2c_speed = i2c.FAST

-- sys.taskInit(function()
--     sys.wait(3000)
--     i2c.setup(i2cid,i2c_speed)
--     sys.wait(500)
--     sys.wait(1000)
--     bmx.init(i2cid)--初始化,传入i2c_id

--     while 1 do
--         sys.wait(1000)
--         sys.wait(100)

--         -- 气压计数据
--         local bmx_data = bmx.get_data()
--         if bmx_data.temp then
--             log.info("bmx_data_data.temp:"..(bmx_data.temp).."°C")
--         end
--         if bmx_data.press then
--             log.info("bmx_data_data.press:"..(bmx_data.press).."hPa")
--         end
--         if bmx_data.high then
--             log.info("bmx_data_data.high:"..(bmx_data.high).."m")
--         end
--         if bmx_data.hum then
--             log.info("bmx_data_data.hum:"..(bmx_data.hum).."%")
--         end
--         log.info("------------------------------------------------------------------------------------------------------------------------------")
--     end
-- end)

sys.taskInit(function()
    sys.wait(3000)
    i2c.setup(i2cid,i2c_speed)
    sys.wait(500)
    sys.wait(1000)
    local bmx_ok = bmx.init(i2cid) -- 初始化,传入i2c_id
    if not bmx_ok then
        log.warn("气压计", "BMP280 初始化失败，跳过气压计功能，不影响其他功能")
        return -- 直接退出任务，不再循环读取
    end
    log.info("气压计", "BMP280 初始化成功")

    while 1 do
        sys.wait(1100)

        -- 气压计数据（pcall 保护，读取异常不崩溃）
        local ok, bmx_data = pcall(bmx.get_data)
        if ok and bmx_data and bmx_data.temp then
            log.info("bmx_data_data.temp:"..(bmx_data.temp).."°C")
            log.info("bmx_data_data.press:"..(bmx_data.press).."hPa")
            if bmx_data.high then
                log.info("bmx_data_data.high:"..(bmx_data.high).."m")
                _G.bmx_high = bmx_data.high
            end
            if bmx_data.hum then
                log.info("bmx_data_data.hum:"..(bmx_data.hum).."%")
            end
            -- 参考气压值
            local ok2, ref_pressure = pcall(bmx.get_reference_pressure)
            if ok2 and ref_pressure then
                log.info("Reference pressure:", ref_pressure, "Pa")
            end
        else
            log.warn("气压计", "读取失败，跳过本次")
        end
    end
end)
