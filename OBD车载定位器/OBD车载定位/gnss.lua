exgnss=require("exgnss")

local function collect_gps_info()
    local rmc = exgnss.rmc(2)
    if not rmc or not rmc.valid then
        return nil
    end
    local gga = libgnss.getGga(2)
    if not gga then
        log.warn("GGA data is nil")
        return nil
    end

    local info = {
        lat = rmc.lat,
        lng = rmc.lng,
        speed = rmc.speed,
        course = rmc.course,
        altitude = gga.altitude,
        time = {
            year = rmc.year,
            month = rmc.month,
            day = rmc.day,
            hour = rmc.hour,
            min = rmc.min,
            sec = rmc.sec
        }
    }
    local gsv = libgnss.getGsv()
    if gsv then
        info.sats = gsv.total_sats
    end
    return info
end

local function report_gps(tag)
    log.info("GNSS回调", tag)
    local info = collect_gps_info()
    if not info then
        log.debug("pushGps", "GPS未定位或定位数据不完整")
        return false
    end
    log.debug("pushGps", "GPS定位数据", json.encode(info))
    protocols.pushGpsData(info)
    return true
end

local report_timer_started = false

local function vib_cb(tag)
    report_gps(tag)
end

local function mode2_cb(tag)
    if report_gps(tag) and not report_timer_started then
        report_timer_started = true
        sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
    end
end

local function gnss_fnc()
    log.info("gnss_fnc111")
    gnssotps={
        gnssmode=1, --1为卫星全定位，2为单北斗
        agps_enable=true,    --是否使用AGPS，开启AGPS后定位速度更快，会访问服务器下载星历，星历时效性为北斗1小时，GPS4小时，默认下载星历的时间为1小时，即一小时内只会下载一次
        debug=false,    --是否输出调试信息
        uart=2,    --使用的串口,780EGH和8000默认串口2
        uartbaud=115200,    --串口波特率,780EGH和8000默认115200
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
