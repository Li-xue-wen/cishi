exgnss=require("exgnss")

local function vib_cb(tag)
    log.info("TAGmode1_cb+++++++++",tag)

    local fixed = exgnss.is_fix()
    if not fixed then
        log.debug("pushGps","GPS未定位")
    else
        local rmc = exgnss.rmc(2)    --获取rmc数据
        log.info("nmea", "rmc", json.encode(exgnss.rmc(2)))
        local hight = ""
        -- 兼容不同固件版本：新版为libgnss.gga，旧版为libgnss.getGga，都没有则不报海拔
        if libgnss.gga then
            local gga = exgnss.gga(2)
            hight = (gga and gga.altitude) or ""
        elseif libgnss.getGga then
            local gga = libgnss.getGga()
            hight = (gga and gga.altitude) or ""
        end

        local course = rmc.course
        local valid = rmc.valid
        local lat = rmc.lat
        local lng = rmc.lng
        local variation = rmc.variation
        local speed = rmc.speed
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
                variation..","..hight
            log.debug("pushGps","GPS定位数据",gpsDataStr)
            protocols.pushGpsData(gpsDataStr);
        end
    end

end

local function mode2_cb(tag)
    log.info("TAGmode2_cb+++++++++",tag)
    log.info("nmea", "rmc", json.encode(exgnss.rmc(2)))

    local  rmc=exgnss.rmc(2)    --获取rmc数据
    log.info("nmea", "rmc", json.encode(exgnss.rmc(2)))

    local course = rmc.course
    local valid = rmc.valid
    local lat = rmc.lat
    local lng = rmc.lng
    local variation = rmc.variation
    local speed = rmc.speed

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
                variation
        log.debug("pushGps","GPS定位数据",gpsDataStr)
        protocols.pushGpsData(gpsDataStr);

        if tid then
            sys.timerStop(tid)
        end
        tid=sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
    end

end

local function gnss_fnc()
    log.info("gnss_fnc111")

    gnssotps={
        gnssmode=1, --1为卫星全定位，2为单北斗
        agps_enable=true,    --是否使用AGPS，开启AGPS后定位速度更快，会访问服务器下载星历，星历时效性为北斗1小时，GPS4小时，默认下载星历的时间为1小时，即一小时内只会下载一次
        debug=false,    --是否输出调试信息
        -- uart=2,    --使用的串口,780EGH和8000默认串口2
        -- uartbaud=115200,    --串口波特率，780EGH和8000默认115200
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
    -- 1，微小震动检测，用于检测轻微震动的场景，例如用手敲击桌面；加速度量程2g；
    -- 2，运动检测，用于电动车或汽车行驶时的检测和人行走和跑步时的检测；加速度量程4g；
    -- 3，跌倒检测，用于人或物体瞬间跌倒时的检测；加速度量程8g；
    --打开震动检测功能

    -- exvib.open(2)
    -- --设置gpio防抖100ms
    -- gpio.debounce(intPin, 100)
    -- --设置gpio中断触发方式wakeup2唤醒脚默认为双边沿触发
    -- gpio.setup(intPin, ind)

end

sys.taskInit(gnss_fnc)

-- 网络就绪后自动打开内置GNSS（先联网，AGPS星历下载才能成功）
sys.subscribe("net_ready", function()
    sys.publish("sys_startGPS", 1)
end)

-- 兜底：60秒内网络仍未就绪也强制打开GNSS（无网时走冷启动定位）
sys.timerStart(function()
    if exgnss.is_active(exgnss.DEFAULT,{tag="modeDefault"}) ~= true then
        log.info("gnss", "网络未就绪，兜底打开GNSS")
        sys.publish("sys_startGPS", 1)
    end
end, 60000)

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
    if tid then
        sys.timerStop(tid)
        tid = nil
    end
    if system_cfg.pushTime.gpsTime > 0 then
        log.debug("gpspush","上报间隔",system_cfg.pushTime.gpsTime)
        tid = sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
    else
        log.debug("gpspush", "上报间隔0，不启动上报")
    end
end)


        
