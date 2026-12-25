--[[
@module  main
@summary LuatOS用户应用脚本文件入口，总体调度应用逻辑 
@version 001.999.001
@date    2025.11.14
@author  LuatOS
@usage
本demo演示的功能为：使用Air8000核心板演示fskv核心库API 的用法，
详细逻辑请看fskv_test.lua文件
]]

-- 必须定义PROJECT和VERSION变量
PROJECT = "Air8000_fskv"
VERSION = "001.999.001"

-- 在日志中打印项目名和项目版本号
log.info("main", PROJECT, VERSION)

-- 启动errDump日志存储并且上传功能，600秒上传一次
if errDump then
    errDump.config(true, 600)
end

-- 启动一个循环定时器，每隔3秒打印内存信息
sys.timerLoopStart(function()
    log.info("mem.lua", rtos.meminfo())
    log.info("mem.sys", rtos.meminfo("sys"))
end, 3000)

-- 加载fskv_test功能模块
require "fskv_test"

-- 用户代码已结束
sys.run()