-- FOTA功能模块
--[[
更新说明：


]]

local libfota = require "libfota"

PRODUCT_KEY = "L8Kk2MfNBfkuBRhdYfMs7eoq8xj80jZi"    --测试用，正式发布版本需替换为正式KEY

----------------------------本地函数----------------------------

-- FOTA操作结果回调函数
-- ret:number类型
--   0表示成功
--   1表示连接失败
--   2表示url错误
--   3表示服务器断开
--   4表示接收报文错误
--   5表示使用iot平台VERSION需要使用 xxx.yyy.zzz形式
local function fota_cb(ret)
    log.info("myfota.fota_cb", ret)       -- fota操作结果打印
    if ret == 0 then                      -- 操作成功，延迟200ms后自动重启模块
        atset.shut_down("0")
        sys.timerStart(rtos.reboot, 200)
    else                                  -- fota失败，置位相应标志位
        FOTA_Result = ret
    end
end

----------------------------自动执行程序----------------------------

-- 使用合宙iot平台进行升级
libfota.request(fota_cb)

--初始化完成，置高LTE_SHDN引脚
mygpio.lte_shdn_set(0,0)    




