module(..., package.seeall)

local startCode="@Helmet"
local imeiStr=mobile.imei()

local PWM_ID = 1
local beep_task = nil  -- 用于存储任务引用
local stop_beep = false  -- 用于控制任务停止

-- 电压历史表
local voltageHistory = {}

-- 滑动平均函数
local function slidingAverage(newValue)
    table.insert(voltageHistory, newValue)
    if #voltageHistory > 10 then  -- 保留最近10个数据
        table.remove(voltageHistory, 1)
    end
    local sum = 0
    for _, v in ipairs(voltageHistory) do
        sum = sum + v
    end
    return math.floor(sum / #voltageHistory)
end

--查询电量
function getBattery()
    local batV = 0
    if adc.open(adc.CH_VBAT) then
        -- log.info("adc", adc.get(adc.CH_VBAT))  -- 返回值有1个, 仅计算值

        local v=adc.get(adc.CH_VBAT)
        local filteredV = slidingAverage(v)
        -- log.info("adc", "滑动平均后电压值:", filteredV)

        if filteredV >= 4000 then
            batV = 100
        elseif filteredV <= 2700 then
            batV = 0
        else
            -- 线性拟合：2.70V~4.00V -> 0%~100%  （用户指定）
            batV = math.floor((filteredV - 2700) * 100 / (4000 - 2700))
        end
        log.info("当前设备电量：",batV,"%")
    end
    adc.close(adc.CH_VBAT)
    return batV
end

local function pushDataProtocols(dataType,dataStr)
    local dataBody= startCode..","..imeiStr..","..dataType..","..dataStr
    local crc32Str= crypto.crc32(dataBody..",")
    local proData= dataBody..","..string.format("%x",crc32Str).."*"
    log.debug("pushDataProtocols",dataType,dataStr,proData)
    return proData
end

local function ReturnDataProtocols(dataType,dataStr,msgtype)
    local dataBody= startCode..","..imeiStr..","..dataType..","..msgtype..","..dataStr
    local crc32Str= crypto.crc32(dataBody..",")
    local proData= dataBody..","..string.format("%x",crc32Str).."*"
    log.debug("pushDataProtocols",dataType,dataStr,proData)
    return proData
end

--01    心跳上报，设备电量，4G信号强度，物联网卡的iccid，GPS标识(A：代表收到GPS，V:代表没有收到GPS)
function pushBeatData()
    -- log.debug("pushBeatData",getBattery())
    local iccid = ""
    local isGpsFix = exgnss.is_fix() and "A" or "V"
    if mobile.iccid() then
       iccid= mobile.iccid()
    end
    -- app.audio_play("当前音量测试")
    local mqttData =  pushDataProtocols("01",getBattery()..","..mobile.csq()..","..VERSION..","..iccid..","..isGpsFix)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--13    运动状态 + 佩戴状态 + 近电状态上报（用户新加，把近电检测合并进 13 类型）
--      明文格式严格按用户最新示例：@Helmet,IMEI,13,运动(0/1),佩戴(0/1),近电(0/1),CRC*
--          运动状态 : 0 = 静止 ; 1 = 运动 / 初始化 / 传感器未就绪
--          佩戴状态 : 0 = 未佩戴 ; 1 = 已佩戴
--          近电状态 : 0 = 未检测到高压（默认，安全）; 1 = 已检测到高压（JW0858 命中）
--          示例（检测到高压）： @Helmet,123451234512345,13,0,0,1,08481ca6*
--          示例（未检测到高压）：@Helmet,123451234512345,13,0,0,0,44d8c1c5*
function pushMotionWearData()
    -- 读取跨模块共享状态（加载顺序兜底：不存在时默认 1=运动/已佩戴）
    local motion_bit = 1
    local wear_bit   = 1
    if _G.helmet_status then
        motion_bit = (_G.helmet_status.motion == 0) and 0 or 1
        wear_bit   = (_G.helmet_status.wear   == 0) and 0 or 1
    end

    -- 近电位：从 electric_detector.lua 导出的全局函数读（pcall 包一层，模块未加载/异常都默认 0=安全）
    --   DANGER = 检测到高压 → 1；SAFE / 其它未知态 / 函数不存在 / 调用抛错 → 0
    local electric_bit = 0
    if _G.electric_detector_state and type(_G.electric_detector_state) == "function" then
        local ok, st = pcall(_G.electric_detector_state)
        if ok and st == "DANGER" then
            electric_bit = 1
        end
    end

    local mqttData = pushDataProtocols(
        "13",
        tostring(motion_bit) .. "," .. tostring(wear_bit) .. "," .. tostring(electric_bit)
    )
    log.debug("pushMotionWearData", mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA", UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--09    跌倒检测上报（新类型，用户指定）
--      明文格式严格按用户示例：@Helmet,IMEI,09,01,CRC*
--          固定第 4 字段 = 01 = 跌倒事件（以后可扩展 02=手动解除 03=测试）
function pushFallDetected()
    local mqttData = pushDataProtocols("09", "01")
    log.info("protocols", "上报 09 类型(跌倒检测)，明文:", mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA", UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--02  GPS上报
function pushGpsData(gpsInfo)
    local mqttData =  pushDataProtocols("02",gpsInfo)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end
--03    惯性导航上报
function pushGyroscope(anData,acData,maData)
    local mqttData =  pushDataProtocols("03",anData..","..acData..","..maData)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--04    Wi-Fi扫描上报
function pushWifiScan(wifiData)
    local mqttData =  pushDataProtocols("04",wifiData)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--05    蓝牙扫描上报
function pushBtScan(wifiData)
    local mqttData =  pushDataProtocols("05",wifiData)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end
--06    SOS报警数据
function pushAlarmData()
    local mqttData =  pushDataProtocols("06","1")
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

--07    LBS基站定位上报
function pushLbsData(lat, lng)
    local mqttData =  pushDataProtocols("07",lat..","..lng)
    log.debug("pushLbsData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end
--发送回复消息
--0：代表执行成功1：帧格式错误2：IMEI 错误3：CRC32 错误4：指令错误5：数据错误
function pushReplyMsg(msgtype,status)
    local mqttData =  ReturnDataProtocols("EE",status,msgtype)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end

function pushReplyMsg_FOTA(msgtype,status)
    local mqttData =  ReturnDataProtocols("EF",status,msgtype)
    log.debug("pushBeatData",mqttData)
    local UP_Data = crypto.cipher_encrypt("AES-128-CBC", "PKCS7", mqttData, _G.key, _G.iv)
    log.debug("AES-CBC DATA",UP_Data)
    sys.publish("mqtt_pub", system_cfg.mqtt_broker.pub_topic, UP_Data)
end


-- ============================================================
-- 13 类型（运动状态 + 佩戴状态）独立上报定时器
--   固定 10 秒一次，和心跳 01 类型完全解耦
--   心跳 01 默认 60 秒（AT+HEARTTIMESET 可调），13 类型保持 10 秒频率
-- ============================================================
sys.taskInit(function()
    -- 先等 5 秒让开机流程跑完（MQTT 连上网、6050 初始化、GPIO6 穿戴传感器第一次确认）
    -- 避免前几秒状态位都是默认值 1/1，浪费流量
    sys.wait(5000)
    local mw_timer = sys.timerLoopStart(function()
        local ok, err = pcall(pushMotionWearData)
        if not ok then
            log.warn("protocols", "13类型(运动/佩戴)上报异常:", err)
        end
    end, 10000)
    log.info("protocols", "13类型(运动/佩戴)独立上报定时器已启动，10秒/次，句柄:", mw_timer)
end)


--手动返回一个table，包含了上面的函数
return {
    getBattery=getBattery,
    pushGpsData=pushGpsData,
    pushReplyMsg=pushReplyMsg, 
    pushBeatData=pushBeatData,
    pushWifiScan=pushWifiScan,
    pushBtScan=pushBtScan,
    pushAlarmData=pushAlarmData,
    pushGyroscope=pushGyroscope,
    pushReplyMsg_FOTA=pushReplyMsg_FOTA,
    pushLbsData=pushLbsData,
    pushMotionWearData=pushMotionWearData,   -- 13类型：运动/佩戴状态，导出方便后续加AT改频率
    pushFallDetected=pushFallDetected,       -- 09类型：跌倒检测
}