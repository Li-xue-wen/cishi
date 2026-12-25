PRODUCT_KEY = "5WgSbpA4oT7kucPmpiFX95qgSp67SUUs"

local protocols = require("protocols")
local libfota2 = require("libfota2")

-- 升级结果通过EF帧上报；下载成功后重启以应用升级包
local function fota_cb(ret)
    log.info("fota", "升级结果", ret)
    if ret == 0 then
        protocols.pushReplyMsg_FOTA("FOTA", 1)
        log.info("fota", "升级包下载成功，准备重启模块")
        sys.wait(1000)
        rtos.reboot()
    else
        protocols.pushReplyMsg_FOTA("FOTA", 0)
        log.error("fota", "升级包下载或校验失败", ret)
    end
end

-- 开机联网后通过合宙IoT平台检测升级，项目Key使用PRODUCT_KEY
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    log.info("fota", "联网成功，开始检测升级")
    libfota2.request(fota_cb)
end)

-- 服务器主动下发：fota_topic/<IMEI>，内容为“升级URL,项目Key”
-- 未填写项目Key时使用PRODUCT_KEY
sys.subscribe("fota_url", function(fota_url)
    if type(fota_url) ~= "string" or #fota_url == 0 then
        log.error("fota", "升级地址为空")
        protocols.pushReplyMsg_FOTA("FOTA", 0)
        return
    end

    local url = fota_url
    local project_key = PRODUCT_KEY
    local pos = string.find(fota_url, ",", 1, true)
    if pos then
        url = string.sub(fota_url, 1, pos - 1)
        project_key = string.sub(fota_url, pos + 1)
    end

    if #url == 0 or #project_key == 0 then
        log.error("fota", "无效的升级地址或项目Key")
        protocols.pushReplyMsg_FOTA("FOTA", 0)
        return
    end

    if not string.find(url, "?", 1, true) then
        url = url .. "?"
    end

    log.info("fota", "接收服务器升级请求", url)
    libfota2.request(fota_cb, {
        url = url,
        imei = mobile.imei(),
        project_key = project_key
    })
end)

return {}
