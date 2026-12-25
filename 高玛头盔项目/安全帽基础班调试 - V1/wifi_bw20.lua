_G.uartid = 1 -- 根据实际设备选取不同的uartid
local lastSendUtc=os.time()
local io_wifi = gpio.setup(12,0, gpio.OUTPUT)
local scanCommand = "AT+BLESCAN\r\n"

--初始化
local result = uart.setup(
    uartid,--串口id
    115200,--波特率
    8,--数据位
    1,--停止位
    uart.NONE, -- 校验位，可选 uart.None/uart.Even/uart.Odd。默认 uart.None 无校验
    uart.LSB, -- 大小端，默认小端 uart.LSB, 可选 uart.MSB
    4096 -- 缓冲区大小，默认值1024，接收大数据时需要根据数据大小增大缓冲区
)

local lbsPush=false

--解析wifi数据
function parseWifiData(scanRes)
    local pattern = "(-%d+),([0-9a-f:]+)"
    local result = {}
    local reqWifi = {}
    for signal, mac in string.gmatch(scanRes, pattern) do
        table.insert(result, mac .. "," .. signal)
        reqWifi[mac]=signal
    end
    if #result > 0 then
        local result_str = table.concat(result, ",")
        if system_cfg.pushTime.scanTime>0 then
            -- if os.time()-lastSendUtc < system_cfg.pushTime.scanTime then
            --     log.debug("wifiscan","不发送，发送间隔时间小于scanTime",system_cfg.pushTime.scanTime)
            --     return
            -- end
            protocols.pushWifiScan(result_str)
            lastSendUtc=os.time()
        end

        if lbsPush then
            lbsPush=false
        --广播wifi扫描结果
        sys.publish("BW16_WLAN_SCAN_DONE",reqWifi)
        end
    end
end

--解析蓝牙数据
function parseBtData(scanRes)
    -- if os.time()-lastSendUtc < system_cfg.pushTime.scanTime then
    --     log.debug("wifiscan","不发送，发送间隔时间小于scanTime",system_cfg.pushTime.scanTime)
    --     return
    -- end
    local results = {}
    for mac, rssi in scanRes:gmatch("MAC:([%x:]+)%s*rssi:([+-]?%d+)") do  
        table.insert(results, mac .. "," .. rssi)  
    end
    if #results > 0 then
        local result_str = table.concat(results, ",")
        if system_cfg.pushTime.scanTime > 0 then
            protocols.pushBtScan(result_str)
            lastSendUtc=os.time()
        end
    end
end


--uart.write(uartid,"AT+WMODE=1,1\r\n")
-- if system_cfg.pushTime.scanMode == "WIFI_SCAN" then
--     uart.write(uartid, "AT+WSCANOPT=24\r\n")
--     scanCommand="AT+WSCAN\r\n"
-- else
--     uart.write(uartid, "AT+BLEMODE=1\r\n")
--     scanCommand="AT+BLESCAN\r\n"
-- end
--循环发数据
local scanId= sys.timerLoopStart(uart.write,system_cfg.pushTime.scanTime*1000, uartid, scanCommand)
-- 收取数据会触发回调, 这里的"receive" 是固定值
uart.on(uartid, "receive", function(id, len)
    local s = ""
    repeat
        -- 如果是air302, len不可信, 传1024
        -- s = uart.read(id, 1024)
        s = uart.read(id, len)
        if #s > 0 then -- #s 是取字符串的长度
            -- 如果传输二进制/十六进制数据, 部分字符不可见, 不代表没收到
            -- 关于收发hex值,请查阅 https://doc.openluat.com/article/583
            log.info("uart", "receive", id, #s, s)
            
            if system_cfg.pushTime.scanMode == "WIFI_SCAN" then
                parseWifiData(s)
            else
                parseBtData(s)
            end

            --关闭wifi电源，降低功耗
            --io_wifi(0)
        end
        if #s == len then
            break
        end
    until s == ""
end)

sys.subscribe("wifiscan", function(lbs)
    -- lbsPush=lbs
    -- --打开wifi电源
    -- sys.publish("power_en",1,1)
    -- -- if lbs then
    -- --     log.debug("wifiscan","LBS定位，发送扫描命令：AT+WSCAN")
    -- --     uart.write(uartid, "AT+WSCAN\r\n")
    -- --     return
    -- -- end
    -- -- uart.write(uartid, "AT+BLEMODE=1\r\n")
    -- scanCommand="AT+BLESCAN\r\n"
    -- uart.write(uartid, scanCommand)
    -- -- if system_cfg.pushTime.scanMode == "WIFI_SCAN" then
    -- --     uart.write(uartid, "AT+WSCANOPT=24\r\n")
    -- --     scanCommand="AT+WSCAN\r\n"
    -- -- else
    -- --     uart.write(uartid, "AT+BLEMODE=1\r\n")
    -- --     scanCommand="AT+BLESCAN\r\n"
    -- -- end
    
    -- log.info("wifiscan",system_cfg.pushTime.scanTime)
    -- sys.timerStop(scanId)
    -- if system_cfg.pushTime.scanTime > 0 then
    --     log.debug("wifiscan", "上报间隔", system_cfg.pushTime.scanTime)
    --     scanId = sys.timerLoopStart(function()
    --         log.debug("wifiscan", "发送扫描命令："..scanCommand)
    --         uart.write(uartid, scanCommand)
    --     end, system_cfg.pushTime.scanTime * 1000)
    -- else
    --     log.debug("wifiscan", "上报间隔0，不启动上报")
    -- end

end)

--[[ -- 并非所有设备都支持sent事件
uart.on(uartid, "sent", function(id)
    log.info("uart", "sent", id)
end)
 ]]