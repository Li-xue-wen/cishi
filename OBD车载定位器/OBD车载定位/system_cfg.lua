--module(...)
module(..., package.seeall)

jt808 = {
    host = "",
    port = 0
}

pushTime = {
    gpsTime = 1,
    heartTime = 10
}

function validateJt808()
    if type(jt808.host) ~= "string" or #jt808.host == 0 then
        return false, "host为空"
    end
    if type(jt808.port) ~= "number" or jt808.port < 1 or jt808.port > 65535 or jt808.port % 1 ~= 0 then
        return false, "port无效"
    end
    if type(pushTime.gpsTime) ~= "number" or pushTime.gpsTime <= 0 then
        return false, "gpsTime必须大于0"
    end
    if type(pushTime.heartTime) ~= "number" or pushTime.heartTime <= 0 then
        return false, "heartTime必须大于0"
    end
    return true
end

function savePushTime(k, v)
    if k == "gpsTime" then
        pushTime.gpsTime = v
    elseif k == "heartTime" then
        pushTime.heartTime = v
    else
        return false
    end
    if fskv then
        fskv.init()
        fskv.set("pushTime", pushTime)
        return true
    end
    log.error("fskv", "this demo need fskv")
    return false
end

if fskv then
    fskv.init()
    pushTime = fskv.get("pushTime") or pushTime
else
    log.error("fskv", "this demo need fskv")
end

return {
    jt808 = jt808,
    pushTime = pushTime,
    validateJt808 = validateJt808,
    savePushTime = savePushTime
}
