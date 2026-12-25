-- GPIO控制功能模块
--[[
更新说明：
-------------------------
2024.04.03
1、预留的GPIO配置为输入模式，暂时预留，无功能；
]]

mygpio = {}                       -- 跨文件调用返回列表

-----------------本地变量-----------------
local sos_trig_port = 8           -- SOS_TRIG端口编号（实际未使用，暂时保留）
local lte_shdn_port = 10          -- LTE_SHDN端口编号（下降沿表明LTE开机成功）

-----------------本地函数-----------------

-- SOS_TRIG端口中断处理回调函数
local function sos_trig_int_callback()

end

-- LTE_SHDN端口延迟处理回调函数
local function lte_shdn_ctrl_callback(state)
	if Run_mode ~= "SET" and Run_mode ~= "REMOTE" then
		log.info("lte_shdn_ctrl_callback",state)
		gpio.set(lte_shdn_port, state)
	end
end

-----------------全局函数-----------------

-- LTE_SHDN端口状态设置
-- state：0 置低，1 置高
-- delay：操作延迟时间，单位ms
function mygpio.lte_shdn_set(state,delay)
  if delay == 0 then
      gpio.set(lte_shdn_port, state)
  else
      sys.timerStart(lte_shdn_ctrl_callback,delay,state)
  end
end

-----------------自动执行程序-----------------

-- GPIO初始化
gpio.setup(lte_shdn_port,1,gpio.PULLUP)	      -- LTE_SHDN配置为输出，默认高电平，下降沿表明LTE开机完成
gpio.setup(sos_trig_port, nil)	              -- sos_trig_port配置为输入
--gpio.debounce(sos_trig_port,10)     -- SOS_TRIG配置为输入：10ms防抖，上拉，上升沿中断
--gpio.setup(sos_trig_port, sos_trig_int_callback(), gpio.PULLUP, gpio.RISING)    


return mygpio


