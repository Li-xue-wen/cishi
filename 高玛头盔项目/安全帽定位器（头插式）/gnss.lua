exgnss=require("exgnss")

local function vib_cb(tag)
    log.info("TAGmode1_cb+++++++++",tag)

    local fixed = exgnss.is_fix()
    if not fixed then
        log.debug("pushGps","GPS未定位")
    else
        local rmc = exgnss.rmc(2)    --获取rmc数据
        -- log.info("nmea", "rmc", json.encode(exgnss.rmc(2)))
        local course = rmc.course
        local valid = rmc.valid
        local lat = rmc.lat
        local lng = rmc.lng
        local variation = rmc.variation
        local speed = rmc.speed
        
        local gga = libgnss.getGga(2)
        local hight = 0
        if gga then     
            log.info("GGA", json.encode(gga))
            hight = gga.altitude
        else
            log.warn("GGA data is nil")
        end

        local gsv = libgnss.getGsv()
        local total_sats = 0
        if gsv then     
            log.info("nmea", "gsv", json.encode(libgnss.getGsv()))
            sats = gsv.total_sats
        else
            log.warn("GSV data is nil")
        end

        if valid then
            local nOrs = "S"
            if lat < 0 then
                nOrs = "S"
                else
                nOrs = "N"
            end
            local eOrw = "W"
            if lng < 0 then
                eOrw = "W"
            else
                eOrw = "E"
            end
            local gpsDataStr =
                lat .. "," .. nOrs .. "," .. lng ..","..eOrw.. "," .. speed .. "," ..
                variation .. "," .. hight .. "," .. sats

            log.debug("pushGps","GPS定位数据",gpsDataStr)

            protocols.pushGpsData(gpsDataStr);
        end
    end

end

local function mode2_cb(tag)
    log.info("TAGmode2_cb+++++++++",tag)

    local rmc = exgnss.rmc(2)    --获取rmc数据
    -- log.info("nmea", "rmc", json.encode(exgnss.rmc(2)))
    local course = rmc.course
    local valid = rmc.valid
    local lat = rmc.lat
    local lng = rmc.lng
    local variation = rmc.variation
    local speed = rmc.speed
    

    local gga = libgnss.getGga(2)
    local hight=0
    if gga then     
        log.info("GGA", json.encode(gga))
        hight=gga.altitude
    else
        log.warn("GGA data is nil")
    end

    local gsv=libgnss.getGsv()
    local total_sats = 0
    if gsv then     
        log.info("nmea", "gsv", json.encode(libgnss.getGsv()))
        sats=gsv.total_sats
    else
        log.warn("GSV data is nil")
    end

    if valid then
        local nOrs = "S"
        if lat < 0 then
            nOrs = "S"
            else
            nOrs = "N"
        end
        local eOrw = "W"
        if lng < 0 then
            eOrw = "W"
        else
            eOrw = "E"
        end
        local gpsDataStr =
            lat .. "," .. nOrs .. "," .. lng ..","..eOrw.. "," .. speed .. "," ..
            variation .. "," .. hight .. "," .. sats
        log.debug("pushGps","GPS定位数据",gpsDataStr)
        protocols.pushGpsData(gpsDataStr);

        tid=sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
    end

end

local function gnss_fnc()
    log.info("gnss_fnc111")
    gnssotps={
        gnssmode=1, --1为卫星全定位，2为单北斗
        agps_enable=true,    --是否使用AGPS，开启AGPS后定位速度更快，会访问服务器下载星历，星历时效性为北斗1小时，GPS4小时，默认下载星历的时间为1小时，即一小时内只会下载一次
        debug=true,    --是否输出调试信息
        uart=2,    --使用的串口,780EGH和8000默认串口2
        uartbaud=9600,    --串口波特率，EWM108-GN06B改为9600测试
        -- bind=1, --绑定uart端口进行GNSS数据读取，是否设置串口转发，指定串口号
        -- rtc=false    --定位成功后自动设置RTC true开启，flase关闭
        ----因为GNSS使用辅助定位的逻辑，是模块下载星历文件，然后把数据发送给GNSS芯片，
        ----芯片解析星历文件需要10-30s，默认GNSS会开启20s，该逻辑如果不执行，会导致下一次GNSS开启定位是冷启动，
        ----定位速度慢，大概35S左右，所以默认开启，如果可以接受下一次定位是冷启动，可以把auto_open设置成false
        ----需要注意的是热启动在定位成功之后，需要再开启3s左右才能保证本次的星历获取完成，如果对定位速度有要求，建议这么处理
        -- auto_open=false
    }
    exgnss.setup(gnssotps)
    exgnss.close_all()
    exgnss.open(exgnss.DEFAULT,{tag="modeDefault",cb=mode2_cb})
end

sys.taskInit(gnss_fnc)

-- 直接读取串口原始数据，验证硬件是否正常
sys.taskInit(function()
    sys.wait(2000)  -- 等待GPS模块启动
    
    -- 监听串口2的原始数据
    uart.on(2, "receive", function(id, len)
        local data = uart.read(id, len)
        if data and #data > 0 then
            -- 过滤掉非ASCII字符，只显示可打印字符
            local clean_data = data:gsub("[^%g%s]", ".")
            log.debug("GPS原始数据", clean_data)
        end
    end)
    
    log.info("GPS串口监听", "已开启")
end)

-- 每秒打印一次GPS状态和NMEA数据，方便调试
sys.taskInit(function()
    while 1 do
        sys.wait(1000)
        
        local fixed = exgnss.is_fix()
        log.info("GPS状态", fixed and "已定位" or "未定位")
        
        -- 打印RMC数据
        local rmc = exgnss.rmc(2)
        if rmc then
            log.info("NMEA-RMC", string.format("有效:%s, 纬度:%.4f, 经度:%.4f, 速度:%.2f", 
                rmc.valid and "是" or "否", rmc.lat or 0, rmc.lng or 0, rmc.speed or 0))
        end
        
        -- 打印可见卫星数
        local gsv = libgnss.getGsv()
        if gsv then
            log.info("NMEA-GSV", "可见卫星数: " .. gsv.total_sats)
        end
    end
end)

sys.subscribe("gpspush", function()
    log.info("gpspush", system_cfg.pushTime.gpsTime)
    sys.timerStop(scanId)
    if system_cfg.pushTime.gpsTime > 0 then
        log.debug("gpspush","上报间隔",system_cfg.pushTime.gpsTime)
        scanId= sys.timerLoopStart(pushGps,system_cfg.pushTime.gpsTime*1000)
    else
        log.debug("gpspush", "上报间隔0，不启动上报")
    end
end)


        