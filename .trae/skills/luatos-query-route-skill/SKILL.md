---
name: luatos-query-route-skill
description: LuatOS 查询路由技能。所有 LuatOS 请求（API 查询、项目新建、项目修改、故障排查）均按本技能的双路径路由协议处理。
---

# LuatOS 查询路由技能（模板）

## 触发条件

用户请求中出现 LuatOS 相关关键词，或涉及 `.lua` 项目文件、模块名、产品型号。

## 前置：健康检查

按顺序使用 LS → Read → Glob 扫描 `.trae`，确认以下 7 个文件全部存在，任一缺失则终止并输出缺失清单：

1. `.trae/rules/luatos-project-rules.md`
2. `.trae/rules/luatos-pua-always.md`
3. `.trae/skills/luatos-query-route-skill/SKILL.md`
4. `.trae/skills/luatos-project-common-skill/SKILL.md`
5. `.trae/skills/luatos-new-project-skill/SKILL.md`
6. `.trae/skills/luatos-update-project-skill/SKILL.md`
7. `.trae/skills/luatos-pua-skill/SKILL.md`

## 双路径路由协议

### 路径 A：在线/权威路径（优先）

适用：需要确认 API 是否存在、参数含义、固件支持情况。

1. 校验产品型号（缺失则向用户追问）。
2. 调用 MCP 工具 `{{MCP_TOOL_NAME}}`（TODO：填写实际工具名）。
3. 提取 API 签名、参数、返回值、版本限制。
4. 输出时置顶展示来源 URL。

### 路径 B：本地/离线路径（兜底）

适用：MCP 不可用、或需结合当前仓库已有代码。

1. 在仓库内检索相关模块与既有实现（Grep / Glob / Read）。
2. 以现有可运行代码为事实基准，差异处标注"需官方确认"。
3. 明确告知用户结论来自本地代码，非官方文档。

### 路径切换规则

- A 失败一次 → 重试一次 → 切到 B。
- B 仍无法确认 → 直接告知不确定，并给官方渠道，禁止猜测补全。

## 输出标准

```
【产品型号】
【请求类型】
【路由路径】A / B
【结论】
【依据与 URL】
【代码 / 操作步骤】
【风险提示】
【官方支持渠道】
```

## 禁止

- 未确认型号即生成代码。
- 引用未验证的 API。
- 省略"官方支持渠道"一栏。
