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

        if system_cfg.pushTime.gpsTime > 0 then
            --先停掉旧定时器，避免失锁复锁后定时器叠加导致重复上报
            if tid then sys.timerStop(tid) end
            tid=sys.timerLoopStart(vib_cb, system_cfg.pushTime.gpsTime*1000)
        end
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

local gps_enabled = true    --GPS开关状态，由sys_startGPS事件更新，看门狗据此决定是否自动重开

sys.subscribe("sys_startGPS", function(state)
    gps_enabled = (state == 1)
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

--==================== GNSS失锁看门狗 ====================
-- 换天线、强干扰后GNSS芯片可能卡死不再输出有效定位，而DEFAULT模式不会自动关闭，
-- 只能靠掉电重开恢复。此处连续GPS_REINIT_TIMEOUT秒无有效定位就重开一次GNSS，
-- 等价于对芯片做一次轻量复位；连续重开GPS_REINIT_MAX次仍无定位则整机重启兜底。
local GPS_REINIT_TIMEOUT = 300   --连续无定位多少秒后重开GNSS
local GPS_REINIT_MAX = 3         --连续重开多少次仍无定位则整机重启
local nofix_sec = 0              --连续无定位累计秒数
local reinit_cnt = 0             --连续重开次数
local reinit_flag = false        --正在重开，避免看门狗重复进入

-- 重开GNSS（内部有sys.wait，必须在协程里执行）
local function gnss_reinit()
    reinit_flag = true
    reinit_cnt = reinit_cnt + 1
    log.warn("gnss_wdt", "连续无定位", GPS_REINIT_TIMEOUT, "秒，第", reinit_cnt, "次重开GNSS")
    exgnss.close_all()          --真正断电：pm.power(pm.GPS,false)
    sys.wait(3000)              --断电保持3秒，保证芯片彻底复位
    exgnss.opts.agps_tm = nil   --清掉AGPS标记，重开后重新注入星历，加快恢复定位
    exgnss.open(exgnss.DEFAULT,{tag="modeDefault",cb=mode2_cb})
    nofix_sec = 0
    reinit_flag = false
    log.info("gnss_wdt", "GNSS已重新打开，等待定位")
end

sys.timerLoopStart(function()
    if reinit_flag then return end
    if not gps_enabled then      --GPS被AT指令关闭时不干预，并清零计数
        nofix_sec = 0
        reinit_cnt = 0
        return
    end
    if exgnss.is_fix() then
        nofix_sec = 0
        reinit_cnt = 0
        return
    end
    nofix_sec = nofix_sec + 10
    log.info("gnss_wdt", "连续无定位", nofix_sec, "秒")
    if nofix_sec >= GPS_REINIT_TIMEOUT then
        if reinit_cnt >= GPS_REINIT_MAX then
            log.error("gnss_wdt", "重开GNSS", reinit_cnt, "次仍无定位，整机重启")
            pm.reboot()
        else
            sys.taskInit(gnss_reinit)
        end
    end
end, 10000)

sys.subscribe("gpspush", function()
    log.info("gpspush", system_cfg.pushTime.gpsTime)
    sys.timerStop(tid)
    if system_cfg.pushTime.gpsTime > 0 and exgnss.is_fix() then
        log.debug("gpspush","上报间隔",system_cfg.pushTime.gpsTime)
        tid=sys.timerLoopStart(vib_cb,system_cfg.pushTime.gpsTime*1000)
    else
        log.debug("gpspush", "上报间隔0或GPS未定位，不启动上报")
    end
end)


        
