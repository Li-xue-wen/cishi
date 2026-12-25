--GPS定位功能模块
--[[
更新说明：
23.12.14
1、GPS模式下，上报一次数据后直接关闭GPS模块电源；
2、上报时间间隔为0时，不上报数据；
23.12.15
1、开关机模式下需上报一次定位数据；

]]

mygps = {}                		-- 跨文件调用返回列表
local gps_uart_id = 2           -- GPS通信串口编号，模组内部连接

-- libgnss库初始化
libgnss.clear()                 -- 清空数据,兼初始化

-- GNSS串口初始化
uart.setup(gps_uart_id, 115200)

----------------------------本地函数----------------------------

--AGNSS功能函数
local function exec_agnss()
  local url = "http://download.openluat.com/9501-xingli/HXXT_GPS_BDS_AGNSS_DATA.dat"      -- AGNSS数据下载链接
  if http then
    while 1 do
      local code, headers, body = http.request("GET", url).wait()
--      log.info("gnss", "AGNSS", code, body and #body or 0)
      
      if code == 200 and body and #body > 1024 then
        log.info("exec_agnss", "AGNSS Download OK")
        for offset = 1, #body, 512 do
          --log.info("gnss", "AGNSS", "write >>>", #body:sub(offset, offset + 511))
          uart.write(gps_uart_id, body:sub(offset, offset + 511))
          sys.wait(100)
        end
        io.writeFile("/6228.bin", body)     --本地保存AGNSS数据
        break
      end
      sys.wait(60*1000)                    	--1分钟重试一次
    end
  end
  sys.wait(20)

  -- "$AIDTIME,year,month,day,hour,minute,second,millisecond"
  local date = os.date("!*t")               --以系统时间更新GPS时间
  if date.year > 2022 then
      local str = string.format("$AIDTIME,%d,%d,%d,%d,%d,%d,000", date["year"], date["month"], date["day"],
          date["hour"], date["min"], date["sec"])
      log.info("gnss", str)
      uart.write(gps_uart_id, str .. "\r\n")
      sys.wait(20)
  end

  local gnssloc = io.readFile("/gnssloc")   -- 读取之前的位置信息，更新到GPS内
  if gnssloc then
      str = "$AIDPOS," .. gnssloc
      log.info("POS", str)
      uart.write(gps_uart_id, str .. "\r\n")
      str = nil
      gnssloc = nil
  else
      uart.write(gps_uart_id, "$AIDPOS,3432.70,N,10885.25,E,1.0\r\n")
  end
end

-- GPS数据上报功能函数
-- 数据格式：纬度（正数为北纬, 负数为南纬），经度（经度, 正数为东经, 负数为西经），地面航向（单位度），地面速度（单位节），海拔高度（单位米）
local function GNSS_data_report()
	local data
	local rmc = libgnss.getRmc(2)		    --获取RMC数据，输出格式DD.DDDDD
	local gga = libgnss.getGga(2)		    --获取GGA数据，输出格式DD.DDDDD
	if rmc then 						    
		data = rmc.lat..","..rmc.lng..","..rmc.variation..","..rmc.speed
	else
    	return
	end

	if gga then
		data = data..","..gga.altitude	  --海拔高度，单位米
	else
    	return
	end

	if data then 
		mysocket.Socket_insert_msg(Frame_code_GPS,data)		--数据上报
	end
end

----------------------------自动执行程序----------------------------

-- GNSS状态变更事件订阅
-- event取值：FIXED 定位成功，LOSE  定位丢失
-- ticks是事件发生的时间,一般可以忽略
sys.subscribe("GNSS_STATE", function(event, ticks)    
    log.info("gnss", "state", event, ticks)

    if event == "FIXED" then                        --定位成功
        GNSS_state = "A"
        uart.write(1, "&GPSST=1*")                  --向MCU更新定位状态
        local locStr = libgnss.locStr()
--        log.info("gnss", "locStr", locStr)
        if locStr then                              -- 存入文件,方便下次AGNSS快速定位
            io.writeFile("/gnssloc", locStr)
        end
    elseif event == "LOSE" then                     --定位丢失
        GNSS_state = "V"
        uart.write(1, "&GPSST=0*")                  --向MCU更新定位状态
    end
end)

-- 注册GPS开关控制任务
-- 仅GPS/SET/REMOTE/POWERON模式下需要上报GPS数据
sys.taskInit(function()
	while 1 do
		if Run_mode=="GPS" or Run_mode=="SET" or Run_mode=="SOS" or Run_mode=="REMOTE"  or Run_mode=="POWERON" then
			log.info("GPS", "start")
			pm.power(pm.GPS, true)      -- 打开GPS电源   
			sys.wait(200)               -- 等待GNSS芯片启动,大概150ms

			-- 关闭无用的语句，GGA(编号1)和RMC(编号4)默认打开
			uart.write(gps_uart_id, "$CFGMSG,0,1,0\r\n") -- GLL
			sys.wait(20)
			uart.write(gps_uart_id, "$CFGMSG,0,2,0\r\n") -- GSA
			sys.wait(20)
			uart.write(gps_uart_id, "$CFGMSG,0,3,0\r\n") -- GSV
			sys.wait(20)
			uart.write(gps_uart_id, "$CFGMSG,0,5,0\r\n") -- VTG
			sys.wait(20)

			-- 定位成功后,使用GNSS时间设置RTC
			libgnss.rtcAuto(true)
			
			-- 绑定uart,底层自动处理GNSS数据
			libgnss.bind(gps_uart_id)

			-- 开启AGNSS功能
			exec_agnss()
			break
		else
			sys.wait(10)
		end
	end
end)

------------------------------------------以下待核对-------------------------------------
-- 注册GPS数据上报任务
sys.taskInit(function()
    while 1 do
        if GNSS_state == "A" then
            if Run_mode == "POWERON" then
                GNSS_data_report()
                atset.shut_down("2",1000)
                sys.wait(60*1000)
				
            elseif Run_mode == "GPS" then
                if Report_time_gnss_normal==0 then
                  atset.shut_down("2",1000)
                  sys.wait(100)
                else
                  GNSS_data_report()
                  atset.shut_down("2",1000)
                  sys.wait(Report_time_gnss_normal*1000)
                end
				
            elseif Run_mode == "SET" then
                if Report_time_gnss_set==0 then
                  sys.wait(100)
                else
                  GNSS_data_report()
                  sys.wait(Report_time_gnss_set*1000)
                end
				
            elseif Run_mode == "SOS" then
                if Report_time_gnss_sos==0 then
                  sys.wait(100)
                else
                  GNSS_data_report()
                  sys.wait(Report_time_gnss_sos*1000)
                end
				
            elseif Run_mode == "REMOTE" then
                if Report_time_gnss_remote==0 then
                  sys.wait(100)
                else
                  GNSS_data_report()
                  sys.wait(Report_time_gnss_remote*1000)
                end
				
            else
                sys.wait(100)
            end
        else
            sys.wait(100)
        end
    end
end)

-- 注册定位状态检查任务
sys.taskInit(function()
    while 1 do
        sys.wait(3600 * 1000) 						-- 1小时检查一次定位状态
        local fixed, time_fixed = libgnss.isFix()	
        if not fixed then
            exec_agnss()
        end
    end
end)

return mygps


