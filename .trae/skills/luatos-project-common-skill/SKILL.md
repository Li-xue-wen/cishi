---
name: luatos-project-common-skill
description: LuatOS 项目公共逻辑技能。提供项目结构约定、初始化范式、日志与错误处理、网络等待、配置持久化等可复用逻辑。
---

# LuatOS 项目公共逻辑技能（模板）

## 1. 标准目录约定

```
<项目名>/
├── main.lua              -- 入口：require + sys.taskInit + sys.run
├── <module>/
│   ├── config.lua        -- 配置常量集中管理
│   ├── net.lua           -- 网络 / MQTT / HTTP
│   ├── sensor.lua        -- 传感器采集
│   └── report.lua        -- 数据上报
└── README.md             -- TODO：项目说明（按需创建）
```

## 2. main.lua 骨架

```lua
PROJECT = "<项目名>"
VERSION = "001.000.001"

local sys = require("sys")

-- 各模块初始化
require("config")

sys.taskInit(function()
    -- 业务主循环
    while true do
        sys.wait(1000)
    end
end)

sys.run()
```

## 3. 通用规范

| 主题 | 约定 |
|------|------|
| 任务 | 全部使用 `sys.taskInit`，禁止阻塞忙等 |
| 等待事件 | `sys.waitUntil("<事件>", 超时ms)`，必须设超时 |
| 日志 | `log.info/warn/error`，关键节点必须打印 |
| 异常保护 | 硬件/网络操作使用 `pcall`，失败降级并记录 |
| 配置 | 统一放在 `config.lua`，禁止散落魔法数字 |
| 持久化 | `fskv` 存配置，读写前 `pcall(fskv.init)` |
| 网络就绪 | 先 `sys.waitUntil("IP_READY")` 再发起业务 |

## 4. 网络就绪等待范式

```lua
sys.taskInit(function()
    sys.waitUntil("IP_READY", 30000)
    -- 网络就绪后的业务
end)
```

## 5. 幂等与重连

- 连接类操作必须先判断旧连接并关闭。
- 断线重连使用固定间隔 + 最大重试次数（TODO：填写阈值）。
- 重连期间禁止重复创建资源（PWM、UART、定时器）。

## 6. 交付前自检

- [ ] 每个 `require` 的模块真实存在
- [ ] 每个 API 经过官方文档/MCP 验证
- [ ] 无全局变量泄漏
- [ ] 无阻塞死循环
- [ ] 关键路径有日志与异常保护
