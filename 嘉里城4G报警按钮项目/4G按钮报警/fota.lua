PRODUCT_KEY = "11JzUMrLuuqqqHZ7LHyV7GzlTvtpjrwH"
sys = require "sys"
libfota2 = require "libfota2"

-- 升级结果的回调函数
function fota_cb(ret)
    log.info("fota", ret)
    if ret == 0 then
        protocols.pushReplyMsg_FOTA("fota", 1)
        log.info("升级包下载成功,重启模块")
        sys.wait(100)
        rtos.reboot()
    else
        protocols.pushReplyMsg_FOTA("fota", 0)
        log.info("升级包下载失败")
    end
end

-- 通过MQTT下发fota_url进行升级（保留服务器主动下发功能）
sys.subscribe("fota_url", function(fota_url)
    log.info("接收fota数据成功"..fota_url)
    local pos = string.find(fota_url, ",")
    if not pos then
        log.error("无效的fota_url格式")
        return
    end

    local opts = {
        url = string.sub(fota_url, 1, pos-1).."?",
        imei = mobile.imei(),
        project_key = string.sub(fota_url, pos+1)
    }
    libfota2.request(fota_cb, opts)
end)

-- 开机自动检查合宙云平台升级
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    sys.wait(2000)
    log.info("FOTA", "网络就绪，开始检查合宙云平台升级...")
    libfota2.request(fota_cb)
end)

-- AT指令触发升级检查
sys.subscribe("fota_check", function()
    log.info("FOTA", "收到AT指令触发，开始检查合宙云平台升级...")
    libfota2.request(fota_cb)
end)
