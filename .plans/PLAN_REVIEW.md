# feTrace 重构计划审核报告

> 审核对象：`C:\Users\jackyzhang\.kimi\plans\jakeem-thunder-swamp-thing-bishop.md`  
> 审核日期：2026-06-26  
> 审核结论：**计划方向正确、目标清晰，推荐方案 B（AI 层迁 Go）合理，但需在执行前修正若干不一致与风险点。**

---

## 1. 总体评价

该重构计划对项目现状的诊断准确：

- 地图底图国内加载不稳定
- AI 输出质量缺乏护栏
- 搜索入口存在滥用与数据污染风险
- Docker/文档与代码不一致、本地调试成本高

计划提出的「5 周定向重构」路径合理，**优先将 AI 层从 Python 迁到 Go（方案 B）能够显著降低维护成本**，符合项目当前规模。整体计划具备可执行性。

---

## 2. 与当前代码库一致性核对

| 项目 | 计划描述 | 实际情况 | 状态 |
|---|---|---|---|
| 技术栈 | HTML/CSS/JS + Leaflet，Go 后端，Python AI Agent | 一致 | ✅ |
| Go 版本 | 1.24+ | `backend/go.mod` 为 `go 1.24.0` | ✅ |
| 前端文件 | `app.js` / `api.js` / `state.js` / `index.html` / `styles.css` | 均存在 | ✅ |
| 后端文件 | `main.go` / `config/config.go` / `services/*.go` / `models/person.go` | 均存在 | ✅ |
| AI Agent 文件 | `kimi.py` / `deepseek.py` / `ai_service.py` | 均存在 | ✅ |
| 当前 dev 脚本 | 创建 Python 虚拟环境、启动 AI Agent + Go | `scripts/dev.sh` 确实如此 | ✅ |
| 当前 Docker | 计划说要重写 | 当前 `Dockerfile` 基于 Python，与 `docker-compose.yml` 不一致 | ⚠️ 需重写 |
| 当前 compose | 3 服务（fetrace + nginx + ai-agent） | 确实如此 | ✅ 计划要改 |

**结论**：文件清单与项目现状基本吻合，不存在根本性的方向错误。

---

## 3. 发现的主要问题与风险

### 3.1 坐标系问题被严重低估 ⚠️

**问题描述**：

- 阶段一计划将默认底图切换为 `GeoQ 中国在线地图`。
- GeoQ 底图使用的是 **GCJ-02（火星坐标系）**。
- 当前 `backend/services/geocode.go` 调用 Nominatim，返回的是 **WGS-84**。

**潜在后果**：

阶段一完成后，地图可能能显示了，但所有地点坐标会出现几百米到几公里的偏移，产品体验反而下降。

**建议**：

坐标系策略必须在阶段一就明确，不能推迟到第 3-4 周。可选方案：

1. 阶段一保留 WGS-84 坐标 + CartoDB/OSM 底图，先解决「能显示」问题；
2. 若切 GeoQ，必须同时实现 GCJ-02/WGS-84 双向转换，并统一存储坐标系字段。

---

### 3.2 AI 输出事件数量约束不一致

**问题描述**：

- 后端校验写「最少 3 个，最多 20 个事件」。
- Prompt / Tools Schema 里写 `minItems: 5, maxItems: 15`。

**潜在后果**：

AI 按 5-15 生成，后端却允许 3-20，前后端口径不一致，可能导致校验逻辑与预期不符。

**建议**：

统一为同一套数值，并在 Prompt Schema、后端校验器中共用常量。

---

### 3.3 数据模型迁移风险

**问题描述**：

当前 `backend/models/person.go` 中：

```go
Year   interface{} // Can be int or string
Age    interface{} // Can be int or string
Lat    interface{} // Can be float64, string, or null
Lon    interface{} // Can be float64, string, or null
```

SQLite 化时需要固定类型，而当前代码中这些字段可能是 int、float 或 string。

**潜在后果**：

迁移脚本、前端展示、AI Prompt 约束都需要同步调整，否则会出现类型解析错误。

**建议**：

在阶段二开始前，先输出一份数据类型映射表，明确每个字段在以下三端的类型：

- JSON 接口
- Go 结构体
- SQLite 表

---

### 3.4 「第 1 周止血」范围过宽

**问题描述**：

阶段一同时涉及：

- 地图底图策略调整
- AI Prompt 与输出校验
- 搜索入口控流
- 前端错误状态与空状态
- 文档更新

实际涉及 `frontend/src/app.js`、`frontend/index.html`、`ai_agent/kimi.py`、`ai_agent/deepseek.py`、`backend/services/aiagent.go`、`backend/main.go` 等多处。

**潜在后果**：

一周内并行改动过多，第一周交付压力大，容易遗留问题。

**建议**：

阶段一聚焦「地图稳定 + AI 基础校验」两个最高优先级目标；搜索入口控流可部分移至阶段二。

---

### 3.5 缺少测试计划

**问题描述**：

5 周计划中未明确：

- 单元测试/集成测试安排
- 数据迁移脚本测试步骤
- AI 输出回归测试（虽然风险表提到，但未列入计划）
- 地图加载成功/失败测试

**建议**：

在阶段二和阶段三之间增加测试验收节点：

- 迁移脚本：用备份数据跑通导入并比对条数
- AI 回归：用 10-20 个真实人名验证输出格式与字段完整性
- 地图：在国内网络下测试首屏 5 秒内加载

---

### 3.6 缺少回滚与备份方案

**问题描述**：

风险表中已指出「SQLite 迁移丢失旧数据」影响高，但计划仅提到「保留原 JSON 备份」，缺少具体操作步骤。

**建议**：

明确以下回滚方案：

1. 迁移前自动备份 `backend/people.json` 和 `backend/people.json.tmp` 到 `data/backups/`。
2. 迁移脚本记录日志，包含导入人数、失败条数。
3. 若启动失败或数据校验不通过，可一键回退到 JSON 模式。
4. 明确回滚命令与验证步骤。

---

### 3.7 AI 层迁移成本可能被低估

**问题描述**：

- `ai_agent/deepseek.py` 约 12 KB，包含较复杂的 Prompt 工程与错误处理。
- `ai_agent/kimi.py` 使用了 Moonshot 的 `response_format={"type": "json_object"}`，与 DeepSeek 的 function calling 模式不同。
- 迁到 Go 后，需要同时支持两套 LLM 调用逻辑。

**建议**：

- 在阶段三开始前，先梳理 `deepseek.py` 和 `kimi.py` 中所有逻辑分支，输出迁移清单。
- 为 Kimi 和 DeepSeek 分别设计 Go 调用适配器，统一输出到 `validator.go`。
- 预留缓冲时间处理厂商 API 差异。

---

### 3.8 部署架构描述存在矛盾

**问题描述**：

- 4.8 节说「Go 后端 + 前端静态文件 + SQLite 数据」单服务。
- 9.2 节又说「部署从 3 个服务减到 2 个（Go 后端 + Nginx）」。

**建议**：

明确最终部署形态：

- **单容器方案**：Go 后端直接 serve 静态文件，真正单服务，最简单。
- **双容器方案**：Go 后端 + Nginx，适合未来需要反向代理、负载均衡等场景。

如果目标是「本地调试极简、一键启动」，推荐单容器方案。

---

### 3.9 当前 `UseAIAgentService` 配置未处理

**问题描述**：

`backend/config/config.go` 已有 `UseAIAgentService` 字段，用于控制是否调用 Python AI Agent。迁到方案 B 后，该字段将失去意义。

**建议**：

- 将 `UseAIAgentService` 改为 `LLM_ENABLED` 或删除。
- 新增 `LLM_PROVIDER`、`MOONSHOT_API_KEY`、`DEEPSEEK_API_KEY` 等配置。
- 在配置加载时给出废弃字段警告或自动迁移提示。

---

### 3.10 默认人物「赵今麦」写死在前端

**问题描述**：

`frontend/src/state.js` 中：

```js
currentPerson: '赵今麦',
```

若后续引入审核机制（pending 状态），首页默认人物可能加载失败或展示空数据。

**建议**：

- 改为从后端 `/api/names` 获取第一个人物；
- 或在配置中指定默认人物，并在后端保证该人物为 `approved` 状态。

---

### 3.11 `.env.example` 位置需明确

**问题描述**：

当前只有 `ai_agent/env.example`，计划新增根目录 `.env.example`。如果不处理旧文件，开发者可能混淆。

**建议**：

- 新增根目录 `.env.example`。
- 删除或归档 `ai_agent/env.example`。
- 在 README 中说明环境变量读取顺序：`.env` > 环境变量。

---

## 4. 具体修改建议清单

| 序号 | 建议 | 优先级 | 建议处理阶段 |
|---|---|---|---|
| 1 | 明确坐标系策略（WGS-84 vs GCJ-02） | 高 | 阶段一 |
| 2 | 统一 AI 输出事件数量约束 | 高 | 阶段一 |
| 3 | 输出数据类型映射表（JSON/Go/SQLite） | 高 | 阶段二前 |
| 4 | 阶段一聚焦地图 + AI 校验，搜索控流部分后移 | 中 | 阶段一 |
| 5 | 增加测试计划（迁移/AI/地图） | 高 | 全程 |
| 6 | 增加回滚与备份方案 | 高 | 阶段二 |
| 7 | 梳理 AI 层迁移范围并预留缓冲 | 中 | 阶段三前 |
| 8 | 明确部署架构（单容器 vs 双容器） | 中 | 阶段四 |
| 9 | 处理 `UseAIAgentService` 遗留配置 | 中 | 阶段三 |
| 10 | 处理默认人物逻辑 | 低 | 阶段二 |
| 11 | 合并/清理 `.env.example` | 低 | 阶段四 |

---

## 5. 结论

该重构计划**具备可执行性**，推荐按方案 B 推进。但建议在正式开工前，先对以下两个高风险点进行明确：

1. **坐标系策略**：阶段一切底图时必须同步解决坐标偏移问题。
2. **数据类型映射**：SQLite 化前必须统一 `year/age/lat/lon` 的接口、结构体、数据库类型。

其余问题多为可调和的实现细节，可通过修订计划文档和增加验收节点来规避。

---

## 6. 后续可选项

- 基于本报告直接修订原重构计划；
- 输出更细化的阶段任务拆分与验收 Checklist；
- 从阶段一开始按修正后的方案推进代码实现。
