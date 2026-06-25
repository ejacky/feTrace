# feTrace 重构计划（修订版）

## 1. 项目现状

- **产品形态**：人物生平轨迹可视化网站（搜索人名 → AI 生成时间线 → 地图展示）
- **技术栈**：原生 HTML/CSS/JS + Leaflet 前端，Go HTTP 后端，Python Flask AI Agent
- **数据存储**：`backend/people.json` 文件 + Excel 人名录
- **核心问题**：地图国内加载不稳定、AI 输出质量不可控、搜索人名入口失控、Docker/文档与代码不一致

## 2. 重构目标

用 **5 周定向重构** 把项目从“能跑通的 demo”升级到“可交付、可治理、可迭代、本地调试简单”的 MVP：

1. **国内用户可稳定访问地图**（首屏 5 秒内可显示，坐标系一致）
2. **AI 生成数据有质量护栏，错误数据不固化**
3. **搜索入口可控，防止数据污染和滥用**
4. **部署文档和代码一致，Docker 可一键启动**
5. **本地开发调试极简：一键启动，无需 Python 虚拟环境和多服务协调**

## 3. 总体策略

- **保留**：前端展示逻辑、后端 API 路由、数据模型
- **重构**：数据存储（JSON → SQLite）、配置部署、错误处理、前端状态管理
- **重写**：地图底图策略、AI Prompt 与校验、地理编码、人名搜索过滤
- **关键原则**：
  - 阶段一必须同步解决坐标系问题，不能推迟
  - 前后端约束必须一致（AI 事件数量、字段类型等）
  - 每个阶段都有明确的测试和验收节点
  - 数据迁移必须有备份和回滚方案

## 4. 关键架构决策

### 4.1 AI 层统一为 Go（方案 B）

- 将 `ai_agent/kimi.py`、`ai_agent/deepseek.py` 的逻辑迁移到 Go 后端
- Go 后端直接调用 Kimi/DeepSeek API
- 使用 Go 的 OpenAI 兼容 SDK（如 `github.com/sashabaranov/go-openai`）
- 本地只需 Go 1.24+，无需 Python 虚拟环境

### 4.2 部署架构：单容器方案

- Go 后端直接 serve 前端静态文件
- SQLite 数据库挂载为数据卷
- `docker-compose.yml` 只定义一个 `fetrace` 服务
- 这是实现“本地调试极简”的最优选择

### 4.3 坐标系策略

- **默认**：WGS-84 坐标 + CartoDB Positron / OSM 底图
- **国内优化（可选）**：GCJ-02 坐标 + GeoQ / 高德底图，需显式开启并配置坐标转换
- 数据库存储原始坐标系和转换后坐标，避免混淆

## 5. 数据类型映射表

在阶段二开始前必须统一以下类型：

| 字段 | JSON 接口 | Go 结构体 | SQLite 表 | 说明 |
|------|-----------|-----------|-----------|------|
| year | integer / null | *int | INTEGER | 4 位年份，未知为 null |
| age | integer / null | *int | INTEGER | 事件发生时年龄，未知为 null |
| place | string | string | TEXT NOT NULL | 地点中文名 |
| lat | number / null | *float64 | REAL | 纬度，未知为 null |
| lon | number / null | *float64 | REAL | 经度，未知为 null |
| title | string | string | TEXT NOT NULL | 事件标题，≤20 字 |
| detail | string / null | *string | TEXT | 事件详情，≤100 字 |

**改动影响**：
- `backend/models/person.go`：将 `interface{}` 改为指针类型
- AI Prompt：要求模型输出 integer / null，不再输出字符串
- 前端：保持现有展示逻辑，增加 null 值兜底

## 6. 分阶段实施计划

### 阶段一：止血（第 1 周）

目标：国内地图稳定显示 + AI 输出有基础护栏。

**本周聚焦两个目标，搜索控流部分后移至阶段二。**

#### 6.1 地图加载稳定化

**改动文件**：
- `frontend/src/app.js`
- `frontend/src/styles.css`
- `frontend/index.html`

**具体改动**：
1. 默认底图改为 **CartoDB Positron**（WGS-84，国内通常可访问）
2. fallback 1：**OSM**
3. fallback 2：**GeoQ 中国在线地图**（仅在启用 GCJ-02 模式时使用）
4. 降低切换阈值：`tileerror` 从 4 次改为 2 次
5. 增加地图加载失败空状态：展示“地图加载失败，点击重试”按钮
6. 增加坐标系配置说明：`window.FETRACE_TILE_URL` + `window.FETRACE_COORD_SYSTEM`
7. 新增 `coord-system` 字段记录，为后续 GCJ-02 转换做准备

#### 6.2 AI 输出基础校验

**改动文件**：
- `backend/services/aiagent.go`（当前仍调用 Python AI Agent，但增加后端校验）

**具体改动**：
1. 统一 AI 输出事件数量约束：**5-15 个事件**（Prompt、Schema、后端校验一致）
2. 后端增加字段校验：
   - year 为 4 位整数或 null
   - age 为非负整数或 null
   - lat/lon 在合理范围或 null
   - place 非空
   - title 非空且 ≤20 字
   - detail ≤100 字
   - 事件按年份升序
3. 校验失败时不写入缓存，返回错误给前端
4. 计算并记录基础置信度分数

**验收标准**：
- [ ] 国内网络下首屏 5 秒内地图可正常显示
- [ ] 底图加载失败时有明确提示和重试按钮
- [ ] AI 返回的事件 100% 能通过字段校验
- [ ] 事件数量统一为 5-15 个
- [ ] AI 生成失败时前端有友好提示

---

### 阶段二：数据层改造 + 搜索入口控流（第 2 周）

目标：用 SQLite 替代 JSON 文件，建立可治理的数据结构；控制搜索入口。

#### 6.3 引入 SQLite

**新增文件**：
- `backend/storage/sqlite.go`（数据库访问层）
- `backend/storage/migrations/001_init.sql`（初始表结构）
- `backend/storage/migrations/002_add_audit.sql`（审核表）
- `backend/storage/migrations/003_seed_data.sql`（可选种子数据）
- `scripts/migrate_json_to_sqlite.go`（一次性迁移脚本）

**改动文件**：
- `backend/services/cache.go`（改为基于 SQLite 的实现，保留内存读缓存）
- `backend/main.go`（初始化数据库连接）
- `backend/config/config.go`（增加 `DATABASE_PATH` 配置，移除 `UseAIAgentService`）
- `backend/models/person.go`（按数据类型映射表调整字段类型）

**数据表设计**：

```sql
-- 人物表
CREATE TABLE persons (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    name_pinyin TEXT,              -- 用于搜索排序
    source TEXT NOT NULL,          -- ai / manual / excel
    status TEXT NOT NULL DEFAULT 'pending', -- pending / approved / rejected
    ai_provider TEXT,              -- kimi / deepseek
    ai_confidence REAL,            -- AI 置信度 0-1
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 事件表
CREATE TABLE events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    person_id INTEGER NOT NULL,
    year INTEGER,
    age INTEGER,
    place TEXT NOT NULL,
    lat REAL,
    lon REAL,
    coord_system TEXT DEFAULT 'wgs84', -- wgs84 / gcj02
    title TEXT NOT NULL,
    detail TEXT,
    event_order INTEGER NOT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (person_id) REFERENCES persons(id) ON DELETE CASCADE
);

-- 人名来源表（Excel/手动录入的允许列表）
CREATE TABLE name_allowlist (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    source TEXT,                   -- 来自哪个文件
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 搜索黑名单
CREATE TABLE name_blocklist (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    reason TEXT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 审核日志
CREATE TABLE audit_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    person_id INTEGER,
    action TEXT NOT NULL,          -- create / approve / reject / regenerate
    operator TEXT,                 -- 操作人，系统则为 system
    note TEXT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 地理编码缓存
CREATE TABLE geocode_cache (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    place TEXT NOT NULL UNIQUE,
    lat REAL,
    lon REAL,
    coord_system TEXT DEFAULT 'wgs84',
    provider TEXT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);
```

**数据迁移与回滚方案**：
1. 迁移前自动备份 `backend/people.json` 和 `backend/people.json.tmp` 到 `data/backups/<timestamp>/`
2. 迁移脚本记录日志：导入人数、事件数、失败条数
3. 标记所有现有人物为 `approved`
4. 若启动失败或数据校验不通过，可通过环境变量 `USE_JSON_FALLBACK=true` 回退到 JSON 模式
5. 回滚命令：`cp data/backups/<timestamp>/people.json backend/people.json`

#### 6.4 缓存策略重构

- 内存缓存保留，但变成 SQLite 之上的读缓存
- 写操作先写 SQLite，再更新内存
- AI 生成的新人物默认状态为 `pending`，需要审核或达到置信度阈值才变为 `approved`
- 被拒绝/低质量的人物可以重新生成，不污染主数据

#### 6.5 搜索入口控流

**改动文件**：
- `frontend/src/app.js`
- `backend/main.go`
- `backend/services/validator.go`（新增）

**具体改动**：
1. 前端搜索增加：
   - 最少输入 2 个字符才展示下拉
   - 输入防抖 300ms
   - 空输入不触发下拉
2. 后端增加：
   - 人名长度校验（2-50 字符）
   - 非法字符过滤（只允许中文、英文、数字、常见间隔号）
   - 黑名单拦截（查询 `name_blocklist` 表）
   - 非 allowlist 人名触发 AI 时，需达到置信度阈值才展示

#### 6.6 默认人物逻辑

**改动文件**：
- `frontend/src/app.js`
- `frontend/src/state.js`
- `backend/config/config.go`

**具体改动**：
1. 移除 `state.js` 中写死的 `currentPerson: '赵今麦'`
2. 首页从 `/api/names` 获取第一个 `approved` 状态的人物
3. 若 allowlist 为空，展示引导状态而非默认人物
4. 可选配置 `DEFAULT_PERSON_NAME`，后端保证该人物为 `approved`

**验收标准**：
- [ ] SQLite 数据库自动初始化，启动无报错
- [ ] JSON 迁移脚本可跑通，人数和事件数与旧数据一致
- [ ] 迁移失败时可一键回滚到 JSON 模式
- [ ] 输入少于 2 个字符不展示下拉
- [ ] 黑名单人物无法搜索和生成
- [ ] 首页默认人物从后端 approved 列表获取

---

### 阶段三：AI 和地理编码加固（第 3-4 周）

目标：将 AI 层统一为 Go，并提升地理编码准确度。

#### 6.7 AI 层迁移前梳理

**输出迁移清单**：
- 梳理 `ai_agent/deepseek.py` 和 `ai_agent/kimi.py` 的所有逻辑分支
- 明确两套 API 的差异（function calling vs json_object response_format）
- 设计统一的 Go 接口：`LLMProvider` 接口 + `KimiProvider`、`DeepSeekProvider` 实现

#### 6.8 AI 层 Go 化

**新增文件**：
- `backend/services/llm.go`：统一 LLM 调用接口
- `backend/services/llm_kimi.go`：Kimi 适配器
- `backend/services/llm_deepseek.go`：DeepSeek 适配器
- `backend/services/prompt.go`：Prompt 模板
- `backend/services/validator.go`：AI 输出校验和置信度计算

**改动文件**：
- `backend/services/aiagent.go`：改为调用 Go LLM 服务
- `backend/config/config.go`：
  - 删除 `UseAIAgentService` 和 `AIAgentServiceURL`
  - 新增 `LLM_ENABLED`、`LLM_PROVIDER`、`MOONSHOT_API_KEY`、`DEEPSEEK_API_KEY`
- `backend/main.go`：初始化 LLM 服务

**AI Prompt 设计（最终版）**：

```go
const PersonTimelinePrompt = `
请根据权威百科资料，生成人物 "%s" 的生平轨迹事件。

要求：
1. 调用 produce_events 函数返回 events 数组
2. events 包含 5-15 个事件，按年份升序排列
3. 每个事件字段：
   - year: 4 位整数年份（如 1990），不确定填 null
   - age: 该事件发生时的年龄（整数），不确定填 null
   - place: 事件地点中文名，优先使用行政区划名称
   - lat: 纬度浮点数，不确定填 null
   - lon: 经度浮点数，不确定填 null
   - title: 事件标题，10 字以内
   - detail: 事件详情，50 字以内
4. 事实约束：
   - 只输出可查证的事件
   - 年份和年龄必须自洽
   - 地点必须真实存在
5. 禁止输出函数参数以外的任何文字
`

var TimelineTools = []openai.Tool{
    {
        Type: openai.ToolTypeFunction,
        Function: &openai.FunctionDefinition{
            Name: "produce_events",
            Parameters: jsonschema.Definition{
                Type: jsonschema.Object,
                Properties: map[string]jsonschema.Definition{
                    "events": {
                        Type: jsonschema.Array,
                        MinItems: intptr(5),
                        MaxItems: intptr(15),
                        Items: &jsonschema.Definition{
                            Type: jsonschema.Object,
                            Properties: map[string]jsonschema.Definition{
                                "year":  {Type: jsonschema.Integer},
                                "age":   {Type: jsonschema.Integer},
                                "place": {Type: jsonschema.String, MinLength: intptr(1)},
                                "lat":   {Type: jsonschema.Number},
                                "lon":   {Type: jsonschema.Number},
                                "title": {Type: jsonschema.String, MinLength: intptr(1), MaxLength: intptr(20)},
                                "detail": {Type: jsonschema.String, MaxLength: intptr(100)},
                            },
                            Required: []string{"year", "age", "place", "lat", "lon", "title", "detail"},
                        },
                    },
                },
                Required: []string{"events"},
            },
        },
    },
}
```

**校验逻辑**：
- 字段完整度：必填字段非 null 比例
- 坐标合理度：lat/lon 在合理范围
- 时间自洽度：age 与 year 是否匹配出生年份
- 综合置信度 = 加权平均，低于 0.6 标记为 `pending`

#### 6.9 地理编码国内化

**改动文件**：
- `backend/services/geocode.go`（重构为接口 + 多实现）
- 新增 `backend/services/geocode_nominatim.go`
- 新增 `backend/services/geocode_amap.go`

**具体改动**：
1. 定义 `GeocodeProvider` 接口
2. Nominatim 实现（WGS-84，默认）
3. 高德实现（GCJ-02，需 `AMAP_API_KEY`）
4. 地理编码结果持久化到 `geocode_cache` 表
5. 根据 `GEOCODE_PROVIDER` 配置选择实现

**验收标准**：
- [ ] Go 后端可直接调用 Kimi/DeepSeek，无需 Python 服务
- [ ] LLM 输出统一经过 `validator.go` 校验
- [ ] 置信度低于阈值的人物状态为 `pending`
- [ ] 地理编码支持 Nominatim 和高德切换
- [ ] 用 10-20 个真实人名做 AI 回归测试，输出格式与字段完整性 100% 通过

---

### 阶段四：部署和文档对齐（第 5 周）

目标：让项目可以稳定部署、交接，并且本地调试极简。

#### 6.10 Docker 修复与简化

**改动文件**：
- `Dockerfile`
- `docker-compose.yml`
- `build.sh`
- 删除/归档 `ai_agent/Dockerfile`

**具体改动**：
1. `Dockerfile` 改为多阶段构建 Go 后端（单镜像）
2. `docker-compose.yml` 只定义一个 `fetrace` 服务：
   - Go 后端 + 前端静态文件 + SQLite 数据
3. 挂载数据卷 `./data:/app/data` 持久化 SQLite
4. `build.sh` 适配新 compose 配置
5. 本地开发无需 Docker，直接 `npm run dev` 或 `go run main.go`

#### 6.11 本地开发体验优化

**改动文件**：
- `scripts/dev.js`
- `scripts/dev.sh`
- `scripts/dev.ps1`
- `package.json`
- 新增 `.env.example`
- 新增 `Makefile`
- 新增 `.air.toml`（可选）

**具体改动**：
1. `npm run dev` 改为：
   - 自动读取 `.env`
   - 自动执行 `go mod tidy`
   - 自动创建 SQLite 数据库
   - 启动单 Go 服务
2. 移除 Python 虚拟环境和 AI Agent 启动逻辑
3. 新增根目录 `.env.example`：
   ```bash
   LLM_PROVIDER=kimi           # 或 deepseek
   MOONSHOT_API_KEY=sk-xxx     # Kimi Key
   # DEEPSEEK_API_KEY=sk-xxx   # DeepSeek Key
   GEOCODE_PROVIDER=nominatim  # 可选 amap（需 AMAP_API_KEY）
   # AMAP_API_KEY=xxx
   DATABASE_PATH=./data/fetrace.db
   ```
4. 删除/归档 `ai_agent/env.example`
5. `Makefile` 封装常用命令：
   - `make dev`
   - `make build`
   - `make test`
   - `make migrate`
6. 启动时打印：服务地址、数据库路径、LLM 提供商、地图默认源
7. 新增 `/api/health` 端点

#### 6.12 文档统一

**改动文件**：
- `README.md`
- `backend/README.md`
- 删除/归档 `ai_agent/README.md`
- 新增 `DEPLOY.md`

**内容**：
- 更新目录结构说明
- 补充环境变量清单
- 补充地图坐标系说明
- 补充 AI 提供商切换说明
- 补充数据迁移说明

#### 6.13 基础埋点和错误处理

**改动文件**：
- `frontend/src/api.js`
- `frontend/src/app.js`
- `backend/main.go`

**埋点事件**：
- 地图加载成功/失败
- 人物搜索次数
- AI 生成成功/失败
- 生成数据置信度分布

**验收标准**：
- [ ] 新成员只需安装 Go 1.24+ 即可本地运行
- [ ] `npm run dev` 一键启动，无需 Python 虚拟环境
- [ ] `.env.example` 复制为 `.env` 后只需填写 LLM API Key
- [ ] `docker compose up -d` 可一键启动全部服务
- [ ] README 描述与代码结构一致
- [ ] 数据持久化到 `./data` 目录

---

## 7. 测试计划

| 测试类型 | 阶段 | 内容 |
|----------|------|------|
| 地图加载测试 | 阶段一 | 国内网络下测试首屏 5 秒内加载，测试底图切换和失败状态 |
| AI 字段校验测试 | 阶段一 | 构造异常 AI 输出，验证校验器过滤逻辑 |
| 迁移脚本测试 | 阶段二 | 用备份数据跑通导入，比对人数、事件数、字段类型 |
| 搜索控流测试 | 阶段二 | 测试短输入、非法字符、黑名单、allowlist 逻辑 |
| AI 回归测试 | 阶段三 | 用 10-20 个真实人名验证输出格式与字段完整性 |
| LLM 切换测试 | 阶段三 | 验证 Kimi/DeepSeek 切换、API 异常处理 |
| 地理编码测试 | 阶段三 | 测试 Nominatim/高德切换、坐标系一致性 |
| 部署测试 | 阶段四 | 测试 `docker compose up -d`、数据持久化、健康检查 |
| 本地启动测试 | 阶段四 | 测试 `npm run dev` 一键启动、无 Python 环境依赖 |

## 8. 关键文件改动清单

| 文件 | 改动类型 | 说明 |
|------|----------|------|
| `frontend/src/app.js` | 修改 | 地图底图策略、搜索防抖、错误状态、默认人物 |
| `frontend/src/api.js` | 修改 | 增加错误上报、超时处理 |
| `frontend/src/state.js` | 修改 | 移除默认人物、增加错误态 |
| `frontend/index.html` | 修改 | 地图配置说明 |
| `frontend/src/styles.css` | 修改 | 增加错误提示样式 |
| `backend/main.go` | 修改 | 初始化数据库、LLM 服务、增加中间件 |
| `backend/config/config.go` | 修改 | 新增数据库/LLM 配置，移除 AI Agent 配置 |
| `backend/models/person.go` | 修改 | 按类型映射表调整字段类型 |
| `backend/services/cache.go` | 重写 | 基于 SQLite 的缓存 |
| `backend/services/aiagent.go` | 重写 | 改为调用 Go LLM 服务 |
| `backend/services/llm*.go` | 新增 | LLM 调用层和适配器 |
| `backend/services/prompt.go` | 新增 | Prompt 模板 |
| `backend/services/validator.go` | 新增 | AI 输出校验和置信度 |
| `backend/services/geocode.go` | 重写 | 地理编码接口 |
| `backend/services/geocode_*.go` | 新增 | Nominatim/高德实现 |
| `backend/services/excel.go` | 修改 | 导入 allowlist |
| `backend/storage/*` | 新增 | SQLite 访问层和迁移脚本 |
| `scripts/migrate_json_to_sqlite.go` | 新增 | JSON 迁移脚本 |
| `Dockerfile` | 重写 | Go 单镜像多阶段构建 |
| `docker-compose.yml` | 重写 | 单服务编排 |
| `scripts/dev.js` | 重写 | 移除 Python 相关逻辑，单服务启动 |
| `scripts/dev.sh` / `scripts/dev.ps1` | 重写 | 单服务启动脚本 |
| `.env.example` | 新增 | 最小化环境变量模板 |
| `Makefile` | 新增 | 常用命令封装 |
| `.air.toml` | 新增 | 可选热重载配置 |
| `README.md` | 重写 | 与代码一致，强调本地一键启动 |
| `DEPLOY.md` | 新增 | 部署指南 |

## 9. 风险与应对

| 风险 | 影响 | 应对 |
|------|------|------|
| 坐标系不一致导致地点偏移 | 高 | 阶段一明确 WGS-84 默认策略，GCJ-02 作为可选 |
| SQLite 迁移丢失旧数据 | 高 | 迁移前自动备份，支持 JSON fallback 回滚 |
| AI 输出数量约束不一致 | 中 | 统一为 5-15 个，共用常量 |
| 数据类型迁移导致解析错误 | 中 | 阶段二前输出类型映射表，统一三端类型 |
| AI 层迁移成本超预期 | 中 | 阶段三前输出迁移清单，为 Kimi/DeepSeek 分别设计适配器 |
| 高德 API 需要 key 和费用 | 中 | 默认 Nominatim，高德作为可选优化 |
| 阶段一范围过宽导致延期 | 中 | 阶段一聚焦地图+AI 校验，搜索控流后移 |
| 重构周期拉长 | 中 | 每周末交付一个可运行版本，不追求一次完美 |

## 10. 回滚与备份方案

1. **自动备份**：
   - 每次启动时，如果 `people.json` 存在且比 SQLite 新，自动备份到 `data/backups/<timestamp>/`
   - 迁移脚本执行前强制备份

2. **一键回滚**：
   - 环境变量 `USE_JSON_FALLBACK=true` 可回退到 JSON 模式
   - 手动回滚：`cp data/backups/<timestamp>/people.json backend/people.json`

3. **迁移日志**：
   - 记录导入人数、事件数、失败条数
   - 记录校验不通过的人物名和原因

## 11. 推荐方案

**执行本次 5 周定向重构，将 AI 层统一为 Go，并优先优化本地开发体验。**

理由：
- 业务主链路已验证，不需要推倒重来
- 核心问题是实现质量 + 维护复杂度 + 本地调试成本
- 统一为 Go 后，本地只需一个命令即可启动全部服务
- 单容器部署 + SQLite 是最适合当前规模的架构
- 5 周后得到一个“单栈、可交付、可治理、本地调试极简”的 MVP

如果未来出现以下情况，再考虑全面重做：
- 产品定位变为 UGC 平台或 SaaS
- 需要支撑高并发（>1k QPS）
- AI 后处理变得极其复杂，必须用 Python 生态
