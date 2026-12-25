-- LBS定位功能模块
-- LBS定位时间间隔需大于等于15s，否则只会返回无效数据
--[[
更新说明：
23.12.14
1、上报时间间隔小于15s，默认强制置成15s；
2、上报时间间隔为0时，不上报数据；
23.12.15
1、开关机模式下需上报一次定位数据；
23.12.19
1、LBS数据更新等待超时时间又3s改为15s；
]]

local lbsLoc = require("lbsLoc")

local lbs_delay_count = 60   	-- LBS功能延迟加载时间计数，单位s

----------------------------本地函数----------------------------

-- 功能:获取基站对应的经纬度后的回调函数
-- 返回参数:
-- result：number类型，0表示成功，1表示网络环境尚未就绪，2表示连接服务器失败，3表示发送数据失败，4表示接收服务器应答超时，5表示服务器返回查询失败
-- lat：string类型，纬度，整数部分3位，小数部分7位，例如031.2425864
-- lng：string类型，经度，整数部分3位，小数部分7位，例如121.4736522
-- addr：目前无意义
-- time：string类型或者nil，服务器返回的时间，6个字节，年月日时分秒，需要转为十六进制读取
    -- 第一个字节：年减去2000，例如2017年，则为0x11
    -- 第二个字节：月，例如7月则为0x07，12月则为0x0C
    -- 第三个字节：日，例如11日则为0x0B
    -- 第四个字节：时，例如18时则为0x12
    -- 第五个字节：分，例如59分则为0x3B
    -- 第六个字节：秒，例如48秒则为0x30
-- locType：numble类型或者nil，定位类型，0表示基站定位成功，255表示WIFI定位成功
local function getLocCb(result, lat, lng, addr, time, locType)
	local data
  if result == 0 then         		-- 获取经纬度成功，上报数据
      log.info("mylbs.getLocCb", result, lat, lng)
      data = lat..","..lng
	else 
		data = "NONE,NONE"
  end
	mysocket.Socket_insert_msg(Frame_code_LBS,data)
	
	if Run_mode == "GPS" then
		atset.shut_down("2",1000)		-- 延迟1s后关闭LTE
	elseif Run_mode == "POWERON" then
		atset.shut_down("2",1000)	
	end
end

----------------------------自动执行程序---------------------------- 

-- 注册LBS数据上报任务：上电后延迟一段时间再开启LBS上报功能
sys.taskInit(function()
    sys.waitUntil("IP_READY", 30000)
    while 1 do
        if lbs_delay_count > 0 then
            lbs_delay_count = lbs_delay_count-1
            sys.wait(1000)
        else
            if GNSS_state == "A" then 
				sys.wait(100)
			else  
				if Run_mode == "POWERON" then
				  mobile.reqCellInfo(15)
				  sys.waitUntil("CELL_INFO_UPDATE", 15*1000)
				  lbsLoc.request(getLocCb)    
				  sys.wait(60*1000)
				  
				elseif Run_mode == "GPS" then
					if Report_time_gnss_normal==0 then
						atset.shut_down("2",1000)		-- 延迟1s后关闭LTE
						sys.wait(100)
					else
						mobile.reqCellInfo(15)
						sys.waitUntil("CELL_INFO_UPDATE", 15*1000)
						lbsLoc.request(getLocCb)
						if Report_time_gnss_normal<15 then
							sys.wait(15*1000)
						else
							sys.wait(Report_time_gnss_normal*1000)
						end
					end
					
				elseif Run_mode == "SET" then
					if Report_time_gnss_set==0 then
						sys.wait(100)
					else
						mobile.reqCellInfo(15)
						sys.waitUntil("CELL_INFO_UPDATE", 15*1000)
						lbsLoc.request(getLocCb)
						if Report_time_gnss_set<15 then
							sys.wait(15*1000)
						else
							sys.wait(Report_time_gnss_set*1000)
						end
					end
					
				elseif Run_mode == "SOS" then
					if Report_time_gnss_sos==0 then
						sys.wait(100)
					else
						mobile.reqCellInfo(15)
						sys.waitUntil("CELL_INFO_UPDATE", 15*1000)
						lbsLoc.request(getLocCb)
						if Report_time_gnss_sos<15 then
							sys.wait(15*1000)
						else
							sys.wait(Report_time_gnss_sos*1000)
						end
					end
					
				elseif Run_mode == "REMOTE" then
					if Report_time_gnss_remote==0 then
						sys.wait(100)
					else
						mobile.reqCellInfo(15)
						sys.waitUntil("CELL_INFO_UPDATE", 15*1000)
						lbsLoc.request(getLocCb)
						if Report_time_gnss_remote<15 then
							sys.wait(15*1000)
						else
							sys.wait(Report_time_gnss_remote*1000)
						end
					end
				else
					sys.wait(100)
				end
			end
        end
    end
end)





