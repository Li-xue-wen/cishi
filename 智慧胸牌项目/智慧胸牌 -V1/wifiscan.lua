local my_devices = {}  -- 用于存储符合条件的蓝牙信标
local is_scan = false
local wifi_inited = false
local ble_inited = false
local ble_device = nil

-- 用于过滤设备的函数（根据UUID前缀）
local function is_my_device(adv_data)
    -- 定义你的信标的UUID前缀
    local uuid_prefix = "0201041AFF4C000215E2C56DB5DFFB48D2B060D0F5A71096E00001"

    -- 获取广播数据的前缀
    local adv_data_prefix = adv_data:toHex():sub(1, #uuid_prefix)

    -- 判断是否符合UUID前缀
    return adv_data_prefix == uuid_prefix
end

-- 排序函数（按RSSI排序）
local function compare_rssi(device1, device2)
    return device1.rssi > device2.rssi  -- RSSI较强的排在前面
end

local function ble_callback(ble_device, ble_event, ble_param)
    if ble_event == ble.EVENT_SCAN_INIT then
        log.info("ble", "scan init")
    elseif ble_event == ble.EVENT_SCAN_REPORT then
        -- log.info("ble", "scan report", ble_param.rssi, ble_param.adv_addr:toHex(), ble_param.data:toHex())
        if is_my_device(ble_param.data) then
            local device_addr = ble_param.adv_addr:toHex()

            -- 如果设备已在列表中，更新其数据；如果没有，新增该设备数据
            if not my_devices[device_addr] then
                my_devices[device_addr] = {
                    rssi = ble_param.rssi,
                    addr = device_addr,
                    data = ble_param.data:toHex()
                }
            else
                -- 如果已有数据，更新RSSI（取最强信号）
                if ble_param.rssi > my_devices[device_addr].rssi then
                    my_devices[device_addr].rssi = ble_param.rssi
                    my_devices[device_addr].data = ble_param.data:toHex()  -- 也可以选择更新其他信息
                end
            end
        end
    elseif ble_event == ble.EVENT_SCAN_STOP then
        log.info("ble", "scan stop")
    end
end

-- 懒初始化蓝牙（首次进入蓝牙模式时执行一次）
local function ble_init()
    if ble_inited then return true end
    log.info("开始初始化蓝牙核心")
    local bluetooth_device = bluetooth.init()
    if not bluetooth_device then
        log.error("ble", "bluetooth.init失败")
        return false
    end
    sys.wait(100)
    log.info("初始化BLE功能")
    ble_device = bluetooth_device:ble(ble_callback)
    if ble_device == nil then
        log.error("当前固件不支持完整的BLE")
        return false
    end
    sys.wait(1000)
    ble_inited = true
    return true
end

-- 懒初始化WiFi（首次进入WiFi模式时执行一次）
local function wifi_init()
    if wifi_inited then return true end
    sys.wait(500)
    wlan.init()
    sys.wait(100)
    wifi_inited = true
    return true
end

-- 单一主扫描循环：每轮读取当前扫描模式，收到SCANMODESET后不重启直接切换
local function scan_task()
    system_cfg.getPushTime()
    _G.scanMode = system_cfg.pushTime.scanMode
    local idle_logged = false

    while true do
        local interval = tonumber(system_cfg.pushTime.scanTime) or 0
        if interval <= 0 then
            -- 扫描间隔为0，不启动扫描
            if not idle_logged then
                log.info("scan", "扫描间隔为0，不启动扫描")
                idle_logged = true
            end
            sys.wait(3000)
        else
            idle_logged = false
            if _G.scanMode == "WIFI_SCAN" then
                if wifi_init() then
                    log.info("执行wifi扫描")
                    wlan.scan()
                    -- 结果在WLAN_SCAN_DONE事件里组包上报
                    sys.wait(interval * 1000)
                else
                    sys.wait(3000)
                end
            elseif _G.scanMode == "BT_SCAN" then
                if ble_init() then
                    ble_device:scan_create(0, 100, 100)
                    sys.wait(100)
                    log.info("开始扫描")
                    ble_device:scan_start()
                    sys.wait(2000)
                    log.info("停止扫描")
                    ble_device:scan_stop()

                    local sorted_devices = {}
                    for addr, device in pairs(my_devices) do
                        table.insert(sorted_devices, device)
                    end

                    table.sort(sorted_devices, compare_rssi)

                    local output = ""
                    for _, device in ipairs(sorted_devices) do
                        if output ~= "" then
                            output = output .. ","
                        end
                        output = output .. string.format("%s,%d", device.addr, device.rssi)
                    end

                    -- 打印整理后的设备信息
                    log.info("ble", "Sorted devices: " .. output)
                    protocols.pushBleData(output)

                    -- 清空设备列表
                    my_devices = {}
                    is_scan = false
                else
                    sys.wait(3000)
                end
                -- 补足剩余等待时间，保证一轮总时长约等于scanTime秒
                local remain = interval * 1000 - 2100
                if remain > 0 then
                    sys.wait(remain)
                end
            else
                -- 非扫描模式
                log.info("非扫描模式")
                sys.wait(3000)
            end
        end
    end
end

function scan_done_handle()
    local result = wlan.scanResult()
    _G.scan_result = {}

    -- 将扫描到的结果存入 _G.scan_result
    for k, v in pairs(result) do
        -- log.info("scan", (v["ssid"] and #v["ssid"] > 0) and v["ssid"] or "[隐藏SSID]", v["rssi"], (v["bssid"]:toHex()))
        if v["ssid"] and #v["ssid"] > 0 then
            table.insert(_G.scan_result, {ssid = v["ssid"], rssi = v["rssi"], bssid = v["bssid"]})
        end
    end

    -- 按照信号强度（rssi）降序排序
    table.sort(_G.scan_result, function(a, b)
        return a.rssi > b.rssi
    end)

    -- 构建输出字符串
    local output = ""
    for i, v in ipairs(_G.scan_result) do
        output = output .. string.format("%s,%d,", v.bssid:toHex(), v.rssi)
    end

    -- 移除最后一个多余的逗号
    output = output:sub(1, -2)

    -- 调用协议推送函数
    protocols.pushWifiScan(output)

    -- 输出调试信息
    log.info("scan", "aplist", json.encode(_G.scan_result))
end

-- 收到扫描模式切换消息：只更新内存中的模式，主循环下一轮自动切换，不重启
sys.subscribe("modepush", function()
    _G.scanMode = system_cfg.pushTime.scanMode
    log.info("扫描模式已切换", _G.scanMode)
end)

sys.subscribe("WLAN_SCAN_DONE", scan_done_handle)

sys.taskInit(scan_task)
