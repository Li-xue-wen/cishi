--[[
@module main
@summary 安全头盔4G+GPS+MQTT测试 - 主入口
@version 2.7
@date 2026.05.10
@description
主入口模块，负责协调各子模块的初始化和运行。
拆分的模块：
  - config.lua: 全局配置
  - utils.lua: 工具函数
  - protocol.lua: 协议封装
  - hardware.lua: 硬件抽象
  - network.lua: 网络管理
  - gps.lua: GPS定位
  - lbs.lua: LBS基站定位

功能说明：
  1. 通过MQTT下发指令动态修改GPS/LBS数据上报周期
  2. 命令格式：AT+GPSTIMESET=<秒数># 或 AT+LBSTIMESET=<秒数>#
  3. 取值范围0~300，0表示停止上报对应类型数据
  4. GPS未定位时不会发送GPS数据帧（LBS始终发送）
  5. 上报间隔保存到Flash，重启后自动恢复
]]

-- ==================== 项目信息（LuatOS编译必需） ====================
-- 注意：这两个变量是LuatOS编译系统要求的全局变量
PROJECT = "HELMET_4G_TEST"
VERSION = "002.007.000"

-- ==================== 引入依赖模块 ====================
-- 注意：模块加载顺序很重要
-- 1. config 必须在最前（其他模块都依赖它）
-- 2. utils 和 protocol 在 config 之后
-- 3. hardware、network、gps、lbs 可以并行
local config = require("config")
local protocol = require("protocol")
local hardware = require("hardware")
local network = require("network")
local gps = require("gps")
local lbs = require("lbs")

-- ==================== 初始化fskv模块 ====================
--[[
fskv模块需要先初始化才能使用
必须在系统完全初始化后调用（在main.lua中调用，而非config.lua加载时）
参考: Air8000_fskv_project/fskv_test.lua
]]
config.init_fskv()

-- ==================== 加载保存的配置 ====================
--[[
启动时自动加载上次保存的上报间隔配置：
  - 如果存在保存的配置文件，读取并恢复
  - 如果不存在或格式错误，使用config.lua中的默认值
]]
config.load_report_config()

-- ==================== 看门狗初始化 ====================
--[[
看门狗（Watchdog）用于防止系统死机/跑飞
- 初始化：设置超时时间（毫秒），超时后自动复位
- 喂狗：定期调用wdt.feed()重置计时器，避免复位
说明：超时时间设置为45秒，独立任务每5秒喂一次狗
]]
local wdt_cfg = config.get_wdt_config()
wdt.init(wdt_cfg.timeout_ms)

-- ==================== 独立看门狗任务 ====================
--[[
功能：独立喂狗任务，不受上报间隔影响
特点：
  - 独立运行，不依赖任何其他任务
  - 每5秒喂一次狗，确保系统稳定
  - 即使上报间隔设为0（停止上报），看门狗也能正常工作
  - 超时时间45秒，有充足的容错时间
]]
sys.taskInit(function()
    log.info("WDT", "看门狗任务启动，超时时间:", wdt_cfg.timeout_ms, "ms")
    while true do
        sys.wait(wdt_cfg.feed_interval_ms)
        wdt.feed()
        -- log.debug("WDT", "喂狗成功")
    end
end)

-- ==================== 初始化各模块 ====================

-- 初始化硬件层（LED、按键）
hardware.init()

-- 初始化网络层（4G状态监控、MQTT连接管理）
network.init()

-- 初始化GPS模块（启动GPS定位）
gps.init()

-- 初始化LBS模块（启动基站定位采集，使用合宙免费服务）
lbs.init()

-- ==================== GPS数据上报任务 ====================
--[[
功能：按设定间隔通过MQTT上报GPS定位数据
上报条件：
  1. 上报间隔 > 0
  2. MQTT已连接
  3. GPS已成功定位
说明：GPS未定位时不发送数据，避免无效坐标上报
]]
sys.taskInit(function()
    while true do
        local interval = gps.get_report_interval()

        if interval > 0 then
            -- 限制间隔范围在1-300秒
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end

            -- 等待指定的间隔时间
            sys.wait(interval * 1000)

            -- 检查MQTT连接状态
            if network.is_mqtt_connected() then
                -- 检查GPS是否已定位
                if gps.is_fixed() then
                    -- 获取GPS数据
                    local gps_data = gps.get_data()
                    if gps_data then
                        -- 封装协议帧
                        local imei = mobile.imei()
                        local frame = protocol.pack_gps_frame(imei, gps_data)
                        -- 发送到MQTT
                        network.publish(config.MQTT_PUB_TOPIC, frame, 1)
                        log.info("MQTT", "发送GPS数据", "间隔", interval, "秒")
                    end
                else
                    log.info("MQTT", "GPS未定位，本次不上报")
                end
            else
                log.info("MQTT", "未连接，跳过GPS上报")
            end
        else
            -- 间隔为0时，每秒检查一次
            sys.wait(1000)
        end
    end
end)

-- ==================== LBS数据上报任务 ====================
--[[
功能：按设定间隔通过MQTT上报LBS基站定位数据（使用合宙免费服务）
上报条件：
  1. 上报间隔 > 0
  2. MQTT已连接
说明：LBS始终上报，不依赖GPS定位状态
]]
sys.taskInit(function()
    while true do
        local interval = lbs.get_report_interval()

        if interval > 0 then
            -- 限制间隔范围在1-300秒
            if interval < 1 then interval = 1 end
            if interval > 300 then interval = 300 end

            -- 等待指定的间隔时间
            sys.wait(interval * 1000)

            -- 检查MQTT连接状态
            if network.is_mqtt_connected() then
                -- 获取LBS数据
                local lbs_data = lbs.get_data()
                if lbs_data then
                    -- 封装协议帧
                    local imei = mobile.imei()
                    local frame = protocol.pack_lbs_frame(imei, lbs_data)
                    -- 发送到MQTT
                    network.publish(config.MQTT_PUB_TOPIC, frame, 1)
                    log.info("MQTT", "发送LBS数据（合宙免费服务）", "间隔", interval, "秒")
                else
                    log.info("MQTT", "LBS无有效数据，跳过上报")
                end
            else
                log.info("MQTT", "未连接，跳过LBS上报")
            end
        else
            -- 间隔为0时，每秒检查一次
            sys.wait(1000)
        end
    end
end)

-- ==================== 状态打印任务 ====================
--[[
功能：定期打印系统状态到日志（每3秒一次）
显示内容：
  - 4G网络状态（连接状态、IP地址、IMEI、ICCID、信号强度）
  - GPS状态（定位状态、经纬度、速度、卫星数）
  - LBS状态（最新基站定位结果）
  - 上报配置（GPS/LBS上报间隔）
  - MQTT状态（连接状态、已发消息数）
用途：调试时监控设备运行状态
]]
sys.taskInit(function()
    -- 启动后等待配置的时间再开始打印
    local status_cfg = config.get_status_config()
    sys.wait(status_cfg.print_delay)

    log.info("========== 4G+GPS+MQTT测试开始（GPS仅定位成功上报） ==========")

    while true do
        local ip = network.get_local_ip()
        local gps_data = gps.get_data()
        local intervals = config.get_report_intervals()
        local led_state = hardware.get_led_state()

        log.info("---------- 4G网络状态 ----------")
        log.info("网络连接", network.is_net_connected() and "已连接" or "未连接", "IP", ip or "无")
        log.info("IMEI", mobile.imei() or "无", "ICCID", mobile.iccid() or "无")
        log.info("CSQ", mobile.csq() or 0, "RSRP", mobile.rsrp() or 0, "dBm")

        log.info("---------- GPS状态 ----------")
        log.info("定位", gps.is_fixed() and "已定位" or "未定位")
        if gps_data then
            log.info("经纬度", string.format("%.6f", gps_data.lat), string.format("%.6f", gps_data.lng))
            log.info("速度", string.format("%.2f", gps_data.speed or 0), "km/h")
            log.info("卫星数", gps_data.satellites or 0)
        else
            log.info("经纬度", "无")
            log.info("速度", "无", "km/h")
            log.info("卫星数", 0)
        end

        log.info("---------- LBS状态（合宙免费服务） ----------")
        local lbs_data = lbs.get_data()
        if lbs_data then
            log.info("基站定位", string.format("%.6f", lbs_data.lat), string.format("%.6f", lbs_data.lng))
        else
            log.info("基站定位", "无")
        end

        log.info("---------- LED状态 ----------")
        log.info("LED指示灯", led_state and "亮" or "灭")
        log.info("提示", "按下按键可切换LED状态")

        log.info("---------- 上报配置 ----------")
        log.info("GPS上报间隔", intervals.gps, "秒", (intervals.gps == 0 and "【已停止】" or ""))
        log.info("LBS上报间隔", intervals.lbs, "秒", (intervals.lbs == 0 and "【已停止】" or ""))

        log.info("---------- MQTT状态 ----------")
        log.info("MQTT状态", network.is_mqtt_connected() and "已连接" or "未连接",
            "已发消息数", network.get_msg_count())
        log.info("--------------------------------")

        sys.wait(status_cfg.print_interval)
    end
end)

-- ==================== 系统启动 ====================
-- 启动系统任务调度器（必须放在代码最后）
sys.run()
