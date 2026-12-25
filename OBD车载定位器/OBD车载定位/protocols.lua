--module(...)
module(..., package.seeall)

local jt808_client = require "jt808_client"

-- 将结构化定位数据交给JT/T 808客户端；离线或数据无效时返回false。
function pushGpsData(gpsInfo)
    return jt808_client.send_location(gpsInfo)
end

return {
    pushGpsData = pushGpsData
}
