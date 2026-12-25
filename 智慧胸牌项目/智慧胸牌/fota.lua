PRODUCT_KEY = "K0bkZTQ3stxRKN2DyKXVYViDn6C8EIpT"
sys = require "sys"
libfota2 = require "libfota2"

-- 使用合宙iot平台进行升级
-- 网络就绪后自动请求检查升级
sys.subscribe("net_ready", function()
    sys.taskInit(function()
        sys.wait(2000)  -- 等网络稳定
        log.info("fota", "开始检查升级")
        libfota2.request(fota_cb)
    end)
end)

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
        protocols.pushReplyMsg_FOTA(1)
        log.info("升级包下载成功,重启模块")
        sys.wait(100)
        rtos.reboot()
    else
        protocols.pushReplyMsg_FOTA(0)
        log.info("升级包下载失败")
    end
end
