local M = {}

local function check_uint(value, max, name)
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > max then
        return nil, name .. "无效"
    end
    return value
end

local function xor_sum(data)
    local sum = 0
    for i = 1, #data do
        sum = sum ~ data:byte(i)
    end
    return sum
end

local function valid_device_id(device_id)
    return type(device_id) == "string" and #device_id == 12 and device_id:match("^%d+$") ~= nil
end

-- 按接口文档生成12字节消息头，并完成XOR和转义。
local function encode_frame(msg_id, device_id, seq, body)
    if not valid_device_id(device_id) then
        return nil, "设备标识必须为IMEI后12位数字"
    end
    local ok, err = check_uint(msg_id, 0xFFFF, "消息ID")
    if not ok then return nil, err end
    ok, err = check_uint(seq, 0xFFFF, "消息流水号")
    if not ok then return nil, err end
    if type(body) ~= "string" or #body > 0xFFFF then
        return nil, "消息体无效"
    end

    local raw = pack.pack(">HH", msg_id, #body) .. device_id:fromHex() .. pack.pack(">H", seq) .. body
    raw = raw .. string.char(xor_sum(raw))
    raw = raw:gsub("\125", "\125\1")
    raw = raw:gsub("\126", "\125\2")
    return "\126" .. raw .. "\126"
end

function M.next_seq(seq)
    local ok, err = check_uint(seq, 0xFFFF, "消息流水号")
    if not ok then return nil, err end
    return seq == 0xFFFF and 0 or seq + 1
end

local function fixed_field(value, size)
    return value .. string.rep("\0", size - #value)
end

-- 注册资料按文档使用内部默认值，终端ID取设备标识后7位。
function M.encode_register(device_id, seq)
    if not valid_device_id(device_id) then
        return nil, "设备标识必须为IMEI后12位数字"
    end
    local body = pack.pack(">HH", 0, 0) ..
        fixed_field("LUATO", 5) ..
        fixed_field("Air780EGH", 20) ..
        fixed_field(device_id:sub(-7), 7) ..
        string.char(0) .. "VIN"
    return encode_frame(0x0100, device_id, seq, body)
end

function M.encode_auth(device_id, auth_code, seq)
    if type(auth_code) ~= "string" or #auth_code == 0 then
        return nil, "鉴权码为空"
    end
    return encode_frame(0x0102, device_id, seq, auth_code)
end

function M.encode_heartbeat(device_id, seq)
    return encode_frame(0x0002, device_id, seq, "")
end

local function leap_year(year)
    return year % 400 == 0 or (year % 4 == 0 and year % 100 ~= 0)
end

local function month_days(year, month)
    local days = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
    if month == 2 and leap_year(year) then return 29 end
    return days[month]
end

function M.utc_to_gmt8(time)
    if type(time) ~= "table" then return nil, "time无效" end
    local year, err = check_uint(time.year, 9999, "year")
    if not year then return nil, err end
    local month
    month, err = check_uint(time.month, 12, "month")
    if not month or month < 1 then return nil, "month无效" end
    local day
    day, err = check_uint(time.day, month_days(year, month), "day")
    if not day or day < 1 then return nil, "day无效" end
    local hour
    hour, err = check_uint(time.hour, 23, "hour")
    if not hour then return nil, err end
    local min
    min, err = check_uint(time.min, 59, "min")
    if not min then return nil, err end
    local sec
    sec, err = check_uint(time.sec, 59, "sec")
    if not sec then return nil, err end

    hour = hour + 8
    if hour >= 24 then
        hour = hour - 24
        day = day + 1
        if day > month_days(year, month) then
            day = 1
            month = month + 1
            if month > 12 then
                month = 1
                year = year + 1
                if year > 9999 then return nil, "GMT+8日期溢出" end
            end
        end
    end
    return {year = year, month = month, day = day, hour = hour, min = min, sec = sec}
end

-- 只编码文档的28字节基本位置体，不携带位置附加项。
function M.encode_location(location, device_id, seq)
    if type(location) ~= "table" then return nil, "location无效" end
    local lat, lng, speed = location.lat, location.lng, location.speed
    if type(lat) ~= "number" or lat ~= lat or lat < -90 or lat > 90 then
        return nil, "lat无效"
    end
    if type(lng) ~= "number" or lng ~= lng or lng < -180 or lng > 180 then
        return nil, "lng无效"
    end
    if type(speed) ~= "number" or speed ~= speed or speed < 0 then
        return nil, "speed无效"
    end
    local altitude = location.altitude
    if type(altitude) ~= "number" or altitude ~= altitude or altitude < 0 or altitude > 0xFFFF then
        return nil, "altitude无效"
    end
    altitude = math.floor(altitude + 0.5)
    if altitude > 0xFFFF then return nil, "altitude超出消息体范围" end
    local course = location.course
    if type(course) ~= "number" or course ~= course or course < 0 or course >= 360 then
        return nil, "course无效"
    end
    course = math.floor(course + 0.5) % 360
    local local_time, err = M.utc_to_gmt8(location.time)
    if not local_time then return nil, err end

    local lat_value = math.floor(math.abs(lat) * 1000000 + 0.5)
    local lng_value = math.floor(math.abs(lng) * 1000000 + 0.5)
    local speed_value = math.floor(speed * 1.852 * 10 + 0.5)
    if speed_value > 0xFFFF then return nil, "speed超出消息体范围" end
    local status = 0x02 | (lat < 0 and 0x04 or 0) | (lng < 0 and 0x08 or 0)
    local bcd_time = string.format("%02d%02d%02d%02d%02d%02d",
        local_time.year % 100, local_time.month, local_time.day,
        local_time.hour, local_time.min, local_time.sec):fromHex()
    local body = pack.pack(">IIIIHHH", 0, status, lat_value, lng_value,
        altitude, speed_value, course) .. bcd_time
    if #body ~= 28 then return nil, "位置消息体长度错误" end
    return encode_frame(0x0200, device_id, seq, body)
end

local function unescape(data)
    local out, i = {}, 1
    while i <= #data do
        local byte = data:byte(i)
        if byte == 0x7D then
            local escaped = data:byte(i + 1)
            if escaped == 1 then
                out[#out + 1] = "\125"
            elseif escaped == 2 then
                out[#out + 1] = "\126"
            else
                return nil, "转义序列无效"
            end
            i = i + 2
        elseif byte == 0x7E then
            return nil, "帧内存在未转义7E"
        else
            out[#out + 1] = string.char(byte)
            i = i + 1
        end
    end
    return table.concat(out)
end

local function valid_bcd(data)
    for i = 1, #data do
        local byte = data:byte(i)
        if byte >> 4 > 9 or (byte & 0x0F) > 9 then return false end
    end
    return true
end

-- 解码文档旧式消息头，仅接受注册应答和平台通用应答。
function M.decode_frame(frame)
    if type(frame) ~= "string" or #frame < 2 or
        frame:byte(1) ~= 0x7E or frame:byte(-1) ~= 0x7E then
        return nil, "帧边界无效"
    end
    local raw, err = unescape(frame:sub(2, -2))
    if not raw then return nil, err end
    if #raw < 13 then return nil, "帧长度不足" end
    if xor_sum(raw:sub(1, -2)) ~= raw:byte(-1) then return nil, "XOR校验失败" end
    raw = raw:sub(1, -2)

    local _, msg_id, body_len = pack.unpack(raw:sub(1, 4), ">HH")
    if not valid_bcd(raw:sub(5, 10)) then return nil, "设备标识不是BCD[6]" end
    local _, msg_seq = pack.unpack(raw:sub(11, 12), ">H")
    local body = raw:sub(13)
    if #body ~= body_len then return nil, "消息体长度不匹配" end

    local msg = {msg_id = msg_id, msg_seq = msg_seq, body = body}
    if msg_id == 0x8100 then
        if #body < 3 then return nil, "注册应答体长度不足" end
        local _
        _, msg.ack_seq = pack.unpack(body:sub(1, 2), ">H")
        msg.result = body:byte(3)
        msg.auth_code = body:sub(4)
    elseif msg_id == 0x8001 then
        if #body ~= 5 then return nil, "平台通用应答体长度必须为5" end
        local _
        _, msg.ack_seq, msg.ack_id, msg.result = pack.unpack(body, ">HHb")
    else
        return nil, "不支持的平台消息"
    end
    return msg
end

return M
