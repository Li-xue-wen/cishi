--- 模块功能：IMEI查询功能
--[[
更新说明：
-------------------------
24.04.04
1、IMEI查询时间间隔由1000ms改为200ms；
]]

----------------------------本地函数----------------------------

local function read_imei()
    Device_imei = mobile.imei()                 --获取模块IMEI
    if Device_imei ~= "" then
        fskv.set("Device_imei", Device_imei)    --保存IMEI
        sys.timerStopAll(read_imei)             --关闭定时器
    end
end

----------------------------自动执行程序----------------------------

sys.timerLoopStart(read_imei,200)               --开启一个循环定时器，用于查询IMEI



