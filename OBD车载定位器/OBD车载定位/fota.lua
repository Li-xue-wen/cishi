PRODUCT_KEY = "HLSn1TmNyqwirOTm0CnmkuOV7epJQit4"
sys = require "sys"
libfota2 = require "libfota2"

-- 开机自动检测升级（联网后直接执行，不等待）
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    log.info("fota", "联网成功，开始检测升级")
    libfota2.request(fota_cb)
end)

-- 升级结果回调；服务器主动升级待平台JT/T 808扩展确认后接入。
-- result: 0成功，其他值含义见libfota2文档。
function fota_cb(ret)
    log.info("fota", ret)
    if ret == 0 then
        log.info("升级包下载成功,重启模块")
        sys.wait(100)
        rtos.reboot()
    else
        log.info("升级包下载失败")
    end
end
