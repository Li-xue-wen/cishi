--[[
@module  usb_netcard
@summary Air8000A USB 网卡（ECM / RNDIS）启动模块
@version 1.0
@date    2026.12.11
@usage
本模块把 Air8000A 配置成 USB 网卡，给外部主机（RV1126B 开发板，Linux）提供 4G 上网通道。

配置位含义（mobile.CONF_USB_ETHERNET 第二参数为位掩码）：
bit0：网卡开关，1 开 0 关
bit1：IP 模式，1 NAT（基站分配 IP） 0 独立 IP（仅开卡前可改）
bit2：USB 协议，1 ECM 0 RNDIS

ECM  = 7（0111），Linux / macOS 免驱，主机侧出现 usb0 网卡
RNDIS = 3（0011），Windows 免驱，主机侧出现 "Remote NDIS based Internet Sharing Device"

生效条件：设置后必须进出一次飞行模式重载协议栈，并重新开关 USB 电源让 USB 描述符重新枚举。
]]

-- 网卡模式常量
local NET_MODE_ECM   = 7   -- 0111：开卡 + NAT + ECM
local NET_MODE_RNDIS = 3   -- 0011：开卡 + NAT + RNDIS

-- 当前使用的网卡模式；接 RV1126B（Linux）用 ECM
local NET_MODE = NET_MODE_ECM

-- 4G 拿到 IP 后打印，便于确认上网通道已建立
local function ip_ready_cb(ip, adapter)
    if adapter == socket.LWIP_GP then
        log.info("netcard", "4G 已获取 IP:", socket.localIP(socket.LWIP_GP))
    end
end

sys.subscribe("IP_READY", ip_ready_cb)

-- 配置并启用 USB 网卡
local function usb_netcard_open()
    local mode_name = (NET_MODE == NET_MODE_ECM) and "ECM" or "RNDIS"

    local ret = mobile.config(mobile.CONF_USB_ETHERNET, NET_MODE)
    log.info("netcard", "网卡配置", mode_name, "返回值:", ret)
    if not ret then
        -- V2013 以下固件 mobile.config() 返回值恒为 false，此处仅提示，不中断流程
        log.warn("netcard", "返回 false，若固件低于 V2013 属已知问题，请以主机侧是否出现网卡为准")
    end

    -- 切换/启用协议后需要重新加载协议栈
    log.info("netcard", "进入飞行模式")
    mobile.flymode(0, true)
    sys.wait(1000)
    log.info("netcard", "退出飞行模式")
    mobile.flymode(0, false)

    -- 重新开关 USB 电源，USB 描述符按新协议重新枚举
    log.info("netcard", "重新枚举 USB")
    pm.power(pm.USB, false)
    sys.wait(500)
    pm.power(pm.USB, true)

    log.info("netcard", "USB 网卡已启用，等待 4G 注网并获取 IP")
end

sys.taskInit(function()
    -- 等待底层开机初始化完成
    sys.wait(3000)
    usb_netcard_open()
end)
