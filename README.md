# feTrace

人物生平轨迹可视化项目。通过地图展示人物在关键时间点发生的重要事件。

## 技术栈

- **前端**：HTML + CSS + JavaScript（原生，无构建步骤）
- **后端**：Go 1.24（HTTP API + 静态文件服务）
- **AI 服务**：Python 3.9+（Flask，调用 DeepSeek / Kimi 生成人物时间线）
- **数据存储**：JSON 文件 + Excel 名录

## 端口说明

| 服务 | 端口 | 说明 |
|------|------|------|
| Go 后端 | 8001 | 提供 `/api/*` 并托管前端静态文件 |
| AI Agent | 8002 | 提供 `/api/timeline` 等 AI 接口 |

## 开发环境一键启动（推荐，无需 Docker）

### 前置条件

- [Go 1.24+](https://go.dev/dl/)
- [Python 3.9+](https://www.python.org/downloads/)
- [Node.js](https://nodejs.org/)（用于执行 npm 脚本，可选）

### 1. 安装根目录 npm 依赖

```bash
npm install
```

### 2. 配置 AI API Key

```bash
cp ai_agent/env.example ai_agent/.env
# 编辑 ai_agent/.env，填入 DEEPSEEK_API_KEY 或 KIMI 相关密钥
```

> AI Agent 默认使用 Kimi 提供商（`AI_PROVIDER=kimi`）。如需切换为 DeepSeek，请修改 `ai_agent/.env` 中的 `AI_PROVIDER`。

### 3. 一键启动

```bash
npm run dev
```

启动后会自动完成：

1. 创建 `ai_agent/.venv` Python 虚拟环境并安装依赖
2. 构建 Go 后端 `backend/backend_go`
3. 自动修改 `backend/config/config.json`，启用本地 AI Agent（`http://localhost:8002`）
4. 后台启动 AI Agent 与 Go 后端
5. 输出访问地址：`http://localhost:8001`

### 常用命令

```bash
npm run dev        # 启动/重启开发环境
npm run dev:stop   # 停止服务
npm run dev:status # 查看服务运行状态
npm run dev:logs   # 查看实时合并日志（Ctrl+C 退出，不停止服务）
```

也可以直接调用脚本：

```bash
# Windows PowerShell
.\scripts\dev.ps1 start
.\scripts\dev.ps1 stop

# Linux / macOS / Git Bash
bash scripts/dev.sh start
bash scripts/dev.sh stop
```

## 手动启动（不使用脚本）

如果你想分别启动各个服务：

```bash
# 1. 启动 AI Agent
cd ai_agent
python -m venv .venv
# Windows
.venv\Scripts\python -m pip install -r requirements.txt
.venv\Scripts\python ai_service.py
# Linux / macOS
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python ai_service.py

# 2. 启动 Go 后端
cd backend
go mod tidy
go build -o backend_go main.go
# 确保 config/config.json 中 USE_AI_AGENT_SERVICE=true
./backend_go

# 3. 打开前端
open http://localhost:8001
```

## Docker 部署（当前状态）

> ⚠️ 项目后端已迁移为 Go 实现，但仓库根目录的 `Dockerfile`、`docker-compose.yml` 与 `build.sh` 仍按旧版 Python 后端配置，**目前 Docker 一键构建不可用**。建议开发时使用上方“一键启动”脚本。

如果需要在生产环境使用 Docker，请按以下思路更新：

- `Dockerfile`：基于 `golang:1.24` 多阶段构建 Go 后端
- `docker-compose.yml`：分别构建 Go 后端、AI Agent、Nginx 前端三个服务
- 可参考 `nginx.conf` 中的反向代理配置

## 项目结构

```
.
├── frontend/          # 前端静态文件
├── backend/           # Go 后端
│   ├── config/        # 配置文件
│   ├── services/      # 业务逻辑（缓存、Excel、地理编码、AI Agent 客户端）
│   ├── main.go        # 入口
│   └── go.mod
├── ai_agent/          # Python AI 服务
│   ├── ai_service.py  # Flask 服务入口
│   ├── kimi.py        # Kimi 实现
│   ├── deepseek.py    # DeepSeek 实现
│   ├── requirements.txt
│   └── env.example
├── scripts/           # 开发环境脚本
│   ├── dev.js         # npm 脚本入口
│   ├── dev.ps1        # Windows PowerShell 脚本
│   └── dev.sh         # Linux / macOS / Git Bash 脚本
├── nginx.conf         # Nginx 生产配置参考
├── docker-compose.yml # Docker 编排（待修复）
├── build.sh           # Docker 构建脚本（待修复）
└── README.md
```

## 主要 API

| 端点 | 说明 |
|------|------|
| `GET /api/people` | 返回所有人物数据 |
| `GET /api/names` | 返回所有可用人物姓名 |
| `GET /api/person?name=xxx` | 查询单个人物时间线，未命中时调用 AI Agent |
| `GET /api/timeline?name=xxx` | AI Agent：生成人物时间线 |
| `GET /health` | AI Agent 健康检查 |

## 配置说明

Go 后端支持 `backend/config/config.json` 与环境变量两种配置，环境变量优先级更高。

关键配置项：

```json
{
  "PORT": 8001,
  "USE_AI_AGENT_SERVICE": true,
  "AI_AGENT_SERVICE_URL": "http://localhost:8002",
  "FRONTEND_DIR": "../frontend",
  "PEOPLE_DATA_FILE": "people.json",
  "EXCEL_DIR": "data",
  "GEOCODE_ENABLED": true,
  "GEOCODE_MAX_CALLS": 3
}
```

对应环境变量：

```bash
export PORT=8001
export USE_AI_AGENT_SERVICE=true
export AI_AGENT_SERVICE_URL=http://localhost:8002
export GEOCODE_ENABLED=true
```

## 文档索引

- [AI_GUIDE.md](./AI_GUIDE.md) — 项目协作与编码规范
- [AI_AGENT_setup.md](./AI_AGENT_setup.md) — AI Agent 集成说明
- [backend/README.md](./backend/README.md) — Go 后端实现说明
- [ai_agent/README.md](./ai_agent/README.md) — AI Agent 服务说明
