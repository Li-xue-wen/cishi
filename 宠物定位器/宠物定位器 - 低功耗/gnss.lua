exgnss=require("exgnss")

local tid  -- GPS周期上报定时器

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
                variation .. "," .. hight .. "," .. 0 .. "," .. sats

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
            variation .. "," .. hight .. "," .. 0 .. "," .. sats
        log.debug("pushGps","GPS定位数据",gpsDataStr)
        protocols.pushGpsData(gpsDataStr);

        -- 按当前上报间隔启动周期上报，先停旧定时器避免重复叠加
        if tid then sys.timerStop(tid) end
        tid=sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
    end

end

local function gnss_fnc()
    log.info("gnss_fnc111")
    gnssotps={
        gnssmode=1, --1为卫星全定位，2为单北斗
        agps_enable=true,    --是否使用AGPS，开启AGPS后定位速度更快，会访问服务器下载星历，星历时效性为北斗1小时，GPS4小时，默认下载星历的时间为1小时，即一小时内只会下载一次
        debug=false,    --是否输出调试信息
        uart=2,    --使用的串口,780EGH和8000默认串口2
        uartbaud=115200,    --串口波特率，780EGH和8000默认115200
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

end

sys.taskInit(gnss_fnc)

sys.subscribe("sys_startGPS", function(state)
    if state==1 then
        log.info("开启GPS电源")
        if exgnss.is_active(exgnss.DEFAULT,{tag="modeDefault"})~=true then
            log.info("nmea", "is_open", "false")
            exgnss.open(exgnss.DEFAULT,{tag="modeDefault",cb=mode2_cb})
        else
            log.info("nmea", "is_open", "true")
        end
    else
        log.info("关闭GPS电源")
        exgnss.close_all()
    end

end)

sys.subscribe("gpspush", function()
    log.info("gpspush", system_cfg.pushTime.gpsTime)
    -- 立即用新间隔重启周期上报定时器，无需等待重新定位
    if tid then sys.timerStop(tid) end
    if system_cfg.pushTime.gpsTime > 0 then
        log.debug("gpspush","上报间隔",system_cfg.pushTime.gpsTime)
        tid= sys.timerLoopStart(vib_cb,system_cfg.pushTime.gpsTime*1000)
    else
        log.debug("gpspush", "上报间隔0，停止上报")
    end
end)


        
