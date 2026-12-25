local lbsLoc = require("lbsLoc")
-- local gps_uart_id = 2

local airlbs = require "airlbs"

local timeout = 15--扫描基站做基站定位的超时时间，最小5S,最大60S
-- 此为收费服务，需自行联系销售申请
local airlbs_project_id = "RJetE5"
local airlbs_project_key = "ZlyKQ6oeDQLQbYaQBEYp1YzAYXFlJS9x"

-- libgnss.clear() -- 清空数据,兼初始化

-- local hdgnss = require("hdgnss")

-- sys.taskInit(function()
--     hdgnss.setup({
--         uart_id=2,
--         debug=true
--     })
--     hdgnss.start()
-- end)

-- local uploadGapTime = 300;

-- sys.subscribe("GNSS_STATE", function(event, ticks)
--     -- event取值有
--     -- FIXED 定位成功
--     -- LOSE  定位丢失
--     -- ticks是事件发生的时间,一般可以忽略
--     log.info("gnss", "state", event, ticks)
--     if event == "FIXED" then
--         -- 获取当前时间
--         local year, month, day, week, hour, minute, second, ms =
--             libgnss.getTime()
--         log.info("gnss", "time", year, month, day, week, hour, minute,
--                  second, ms)
--         -- 获取经纬度
--         local lat, lon, alt, speed, direction, fix_mode, fix_status =
--             libgnss.getGPS()
--         log.info("gnss", "gps", lat, lon, alt, speed, direction, fix_mode,
--                  fix_status)
--     end
-- end)

-- sys.taskInit(function()
--     while 1 do
--         sys.wait(15000)
--         log.info("RMC", json.encode(libgnss.getRmc(2) or {}, "7f"))
--         log.info("INT", libgnss.getIntLocation())
--         log.info("GGA", libgnss.getGga(3))
--         log.info("GLL", json.encode(libgnss.getGll(2) or {}, "7f"))
--         log.info("GSA", json.encode(libgnss.getGsa(1) or {}, "7f"))
--         log.info("GSV", json.encode(libgnss.getGsv(2) or {}, "7f"))
--         log.info("VTG", json.encode(libgnss.getVtg(2) or {}, "7f"))
--         log.info("ZDA", json.encode(libgnss.getZda(2) or {}, "7f"))
--         log.info("date", os.date())
--         log.info("sys", rtos.meminfo("sys"))
--         log.info("lua", rtos.meminfo("lua"))
--     end
-- end)



-- libgnss库初始化
libgnss.clear() -- 清空数据,兼初始化

local hdgnss = require("hdgnss")

sys.taskInit(function()
    log.debug("提醒", "室内无GNSS信号,定位不会成功, 要到空旷的室外,起码要看得到天空")
    hdgnss.setup({
        uart_id=2,
        --GPS调试信息
        debug=true
    })
    hdgnss.start()
end)

-- sys.taskInit(function()
--     while 1 do
--         sys.wait(5000)
--         log.info("RMC", json.encode(libgnss.getRmc(2) or {}, "7f"))
--         log.info("INT", libgnss.getIntLocation())
--         log.info("GGA", libgnss.getGga(3))
--         log.info("GLL", json.encode(libgnss.getGll(2) or {}, "7f"))
--         log.info("GSA", json.encode(libgnss.getGsa(1) or {}, "7f"))
--         log.info("GSV", json.encode(libgnss.getGsv(2) or {}, "7f"))
--         log.info("VTG", json.encode(libgnss.getVtg(2) or {}, "7f"))
--         log.info("ZDA", json.encode(libgnss.getZda(2) or {}, "7f"))
--         log.info("date", os.date())
--         log.info("sys", rtos.meminfo("sys"))
--         log.info("lua", rtos.meminfo("lua"))
--     end
-- end)

-- -- 订阅GNSS状态编码
-- sys.subscribe("GNSS_STATE", function(event, ticks)
--     -- event取值有 
--     -- FIXED 定位成功
--     -- LOSE  定位丢失
--     -- ticks是事件发生的时间,一般可以忽略
--     local onoff = libgnss.isFix() and 1 or 0
--     log.info("GNSS", "LED", onoff)
--     if onoff==1 then
--         sys.publish("blinkled",{"red"}, 2, 500)
--     end
-- end)


function pushGps()
    local fixed, time_fixed = libgnss.isFix()
    if not fixed then
        log.debug("pushGps","GPS未定位")
    else
        local rmcJson = libgnss.getRmc(2)
        local course=rmcJson.course
        local valid=rmcJson.valid
        local lat=rmcJson.lat
        local lng=rmcJson.lng
        local variation=rmcJson.variation
        local speed=rmcJson.speed
        log.debug("pushGps","GPS定位数据",json.encode(libgnss.getRmc(2)))
        log.debug("pushGps","GPS定位数据",course, valid, lat, lng, variation, speed)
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
        end
    end
end

local scanId= sys.timerLoopStart(pushGps,system_cfg.pushTime.gpsTime*1000)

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


-- 功能:获取基站对应的经纬度后的回调函数
-- 参数:-- result：number类型，0表示成功，1表示网络环境尚未就绪，2表示连接服务器失败，3表示发送数据失败，4表示接收服务器应答超时，5表示服务器返回查询失败；为0时，后面的5个参数才有意义
-- lat：string类型，纬度，整数部分3位，小数部分7位，例如031.2425864
-- lng：string类型，经度，整数部分3位，小数部分7位，例如121.4736522
-- addr：目前无意义
-- time：string类型或者nil，服务器返回的时间，6个字节，年月日时分秒，需要转为十六进制读取
-- 第一个字节：年减去2000，例如2017年，则为0x11
-- 第二个字节：月，例如7月则为0x07，12月则为0x0C
-- 第三个字节：日，例如11日则为0x0B
-- 第四个字节：时，例如18时则为0x12
-- 第五个字节：分，例如59分则为0x3B
-- 第六个字节：秒，例如48秒则为0x30
-- locType：numble类型或者nil，定位类型，0表示基站定位成功，255表示WIFI定位成功
local function getLocCb(result, lat, lng, addr, time, locType)
    log.info("testLbsLoc.getLocCb", result, lat, lng)
    -- 获取经纬度成功
    if result == 0 then --0表示成功
        log.info("服务器返回的时间", time:toHex())
        log.info("定位类型,基站定位成功返回0", locType)
        
        protocols.pushLbsData(lat, lng);
    end
    
end

function pushLbs()
    --启动Wifi+基站定位
    log.info("启动Wifi+基站定位")
    sys.publish("wifiscan","lbs")
end

local lbsId= sys.timerLoopStart(pushLbs,system_cfg.pushTime.lbsTime*1000)
--订阅LBS定位请求
sys.subscribe("wifiscanpush",function()
    log.info("wifiscanpush", "lbsTime", lbsTime)
    sys.timerStop(lbsId)
    lbsId= sys.timerLoopStart(pushLbs,system_cfg.pushTime.lbsTime*1000)
end)

-- 以下为基站+wifi混合定位
sys.subscribe("BW16_WLAN_SCAN_DONE", function (reqWifi)
    sys.taskInit(function()
        log.info("scan", "results", #reqWifi)
        mobile.reqCellInfo(15)
        --sys.waitUntil("CELL_INFO_UPDATE", 3000)
        if #reqWifi > 0 then
            sys.waitUntil("IP_READY")
            socket.sntp()
            sys.waitUntil("NTP_UPDATE", 1000)--默认一秒钟就能访问NTP服务器

            -- 免费基站定位
            -- lbsLoc.request(getLocCb,nil,nil,nil,nil,nil,nil,reqWifi)

            local result, data = airlbs.request({
                project_id = airlbs_project_id,
                project_key = airlbs_project_key,
                wifi_info = wifi_info,
                timeout = timeout * 1000
            })
            if result then
                print("airlbs wifi+多基站混合定位的结果", json.encode(data))
                protocols.pushLbsData(data.lat, data.lng);
            end
        else
            -- 没有wifi数据,进行普通定位
            -- lbsLoc.request(getLocCb) 

            local result , data = airlbs.request({project_id = airlbs_project_id,project_key = airlbs_project_key,timeout =timeout*1000})
            if result then
                print("airlbs多基站定位返回的经纬度数据为", json.encode(data))
                protocols.pushLbsData(data.lat, data.lng);
            end
        end
    end)
end)
        
