PRODUCT_KEY = "srM31BYGekDYOWa8M2ZCzR3TGbq2Jljn"
sys = require "sys"
libfota2 = require "libfota2"

-- 升级结果的回调函数
-- 功能:获取fota的回调函数
-- 参数:
-- result:number类型
--   0表示成功
--   1表示连接失败
--   2表示url错误
--   3表示服务器断开
--   4表示接收报文错误
--   5表示使用iot平台VERSION需要使用 xxx.yyy.zzz形式
function fota_cb(ret)
    log.info("fota", ret)
    if ret == 0 then
        protocols.pushReplyMsg_FOTA("fota",1)
        log.info("升级包下载成功,重启模块")
        sys.wait(100)
        rtos.reboot()
    else
        protocols.pushReplyMsg_FOTA("fota",0)
        log.info("升级包下载失败")
    end
end

-- 通过MQTT下发fota_url进行升级
sys.subscribe("fota_url", function(fota_url)
    log.info("接收fota数据成功"..fota_url)
    local pos = string.find(fota_url, ",")
    if not pos then
        log.error("无效的fota_url格式")
        return
    end

    local opts = {
        url =  string.sub(fota_url, 1, pos-1).."?",
        imei = mobile.imei(),
        project_key = string.sub(fota_url, pos+1)
    }
    libfota2.request(fota_cb, opts)
end)

-- FOTA自动检查升级任务（合宙云平台）
sys.taskInit(function()
    sys.waitUntil("IP_READY")
    sys.wait(2000)
    log.info("FOTA", "网络就绪，开始检查合宙云平台升级...")
    libfota2.request(fota_cb)
end)

