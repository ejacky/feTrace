#!/usr/bin/env bash
set -euo pipefail

# 一键开发环境管理脚本（不依赖 Docker）
# 用法：
#   bash scripts/dev.sh start   # 安装依赖并启动服务
#   bash scripts/dev.sh stop    # 停止服务
#   bash scripts/dev.sh status  # 查看服务状态
#   bash scripts/dev.sh logs    # 查看实时日志

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BACKEND_DIR="$ROOT_DIR/backend"
AI_AGENT_DIR="$ROOT_DIR/ai_agent"
LOGS_DIR="$ROOT_DIR/logs"
PIDS_DIR="$ROOT_DIR/.pids"
VENV_DIR="$AI_AGENT_DIR/.venv"
DEV_LOG="$LOGS_DIR/dev.log"

mkdir -p "$LOGS_DIR" "$PIDS_DIR"

# 检测 Python 解释器
find_python() {
  if command -v python3 >/dev/null 2>&1; then
    echo "python3"
  elif command -v python >/dev/null 2>&1; then
    echo "python"
  else
    echo ""
  fi
}

PYTHON_CMD="${PYTHON_CMD:-$(find_python)}"
if [ -z "$PYTHON_CMD" ]; then
  echo "[dev] 错误：未找到 python 或 python3，请先安装 Python 3.9+"
  exit 1
fi

# 检测 venv 中的 Python 路径（Windows 与 Unix 布局不同）
resolve_venv_python() {
  if [ -f "$VENV_DIR/Scripts/python.exe" ]; then
    echo "$VENV_DIR/Scripts/python"
  else
    echo "$VENV_DIR/bin/python"
  fi
}

PYTHON_BIN=""

# 检查并初始化 Python 虚拟环境
setup_python() {
  if [ ! -d "$VENV_DIR" ]; then
    echo "[dev] 创建 Python 虚拟环境..."
    "$PYTHON_CMD" -m venv "$VENV_DIR"
  fi

  PYTHON_BIN="$(resolve_venv_python)"

  echo "[dev] 安装/更新 Python 依赖..."
  "$PYTHON_BIN" -m pip install -q --upgrade pip
  "$PYTHON_BIN" -m pip install -q -r "$AI_AGENT_DIR/requirements.txt"
}

# 构建 Go 后端
setup_go() {
  if ! command -v go >/dev/null 2>&1; then
    echo "[dev] 错误：未找到 go，请先安装 Go 1.24+"
    exit 1
  fi

  echo "[dev] 构建 Go 后端..."
  (
    cd "$BACKEND_DIR"
    go mod tidy
    go build -o backend_go main.go
  )
}

# 初始化配置文件
setup_config() {
  # AI Agent .env
  if [ ! -f "$AI_AGENT_DIR/.env" ]; then
    echo "[dev] 创建 ai_agent/.env（请编辑并填入 DEEPSEEK_API_KEY）..."
    cp "$AI_AGENT_DIR/env.example" "$AI_AGENT_DIR/.env"
  fi

  # 后端 config.json：开启 AI Agent 并指向本地 8002
  if [ -f "$BACKEND_DIR/config/config.json" ]; then
    "$PYTHON_BIN" - "$BACKEND_DIR/config/config.json" <<'PYEOF'
import json
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

changed = False
if not cfg.get("USE_AI_AGENT_SERVICE"):
    cfg["USE_AI_AGENT_SERVICE"] = True
    changed = True
if cfg.get("AI_AGENT_SERVICE_URL") != "http://localhost:8002":
    cfg["AI_AGENT_SERVICE_URL"] = "http://localhost:8002"
    changed = True

if changed:
    with open(path, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
    print("[dev] 已更新 backend/config/config.json，启用本地 AI Agent")
PYEOF
  fi
}

# 启动所有服务
start_services() {
  setup_python
  setup_go
  setup_config

  # 先清理可能残留的进程与日志
  stop_services 2>/dev/null || true
  : > "$DEV_LOG"

  echo "[dev] 启动 AI Agent 服务（http://localhost:8002）..."
  (
    cd "$AI_AGENT_DIR"
    nohup "$PYTHON_BIN" ai_service.py >>"$DEV_LOG" 2>&1 &
    echo $! >"$PIDS_DIR/ai-agent.pid"
  )

  echo "[dev] 启动 Go 后端（http://localhost:8001）..."
  (
    cd "$BACKEND_DIR"
    nohup ./backend_go >>"$DEV_LOG" 2>&1 &
    echo $! >"$PIDS_DIR/backend.pid"
  )

  echo ""
  echo "[dev] 开发环境已启动"
  echo "[dev] 前端地址：http://localhost:8001"
  echo "[dev] 后端 API：http://localhost:8001/api"
  echo "[dev] AI Agent：http://localhost:8002"
  echo "[dev] 合并日志：$DEV_LOG"
  echo "[dev] 查看日志：bash scripts/dev.sh logs"
  echo "[dev] 停止服务：bash scripts/dev.sh stop"
  echo ""

  # 等待服务就绪
  sleep 1
  status_services
}

# 停止服务
stop_services() {
  local any_stopped=0
  for svc in ai-agent backend; do
    local pid_file="$PIDS_DIR/$svc.pid"
    if [ -f "$pid_file" ]; then
      local pid
      pid="$(cat "$pid_file")"
      if kill -0 "$pid" 2>/dev/null; then
        echo "[dev] 停止 $svc (pid $pid)..."
        kill "$pid" || true
        any_stopped=1
      fi
      rm -f "$pid_file"
    fi
  done
  if [ "$any_stopped" -eq 0 ]; then
    echo "[dev] 没有运行中的服务"
  fi
}

# 查看状态
status_services() {
  for svc in ai-agent backend; do
    local pid_file="$PIDS_DIR/$svc.pid"
    local name
    case "$svc" in
      ai-agent) name="AI Agent " ;;
      backend)  name="Go 后端  " ;;
    esac

    if [ -f "$pid_file" ]; then
      local pid
      pid="$(cat "$pid_file")"
      if kill -0 "$pid" 2>/dev/null; then
        echo "[dev] $name 运行中 (pid $pid)"
      else
        echo "[dev] $name 未运行（pid 文件已过期）"
      fi
    else
      echo "[dev] $name 未运行"
    fi
  done
}

# 查看日志
show_logs() {
  if [ ! -f "$DEV_LOG" ]; then
    echo "[dev] 暂无日志文件"
    return
  fi
  echo "[dev] 按 Ctrl+C 退出日志查看（不会停止服务）"
  tail -f "$DEV_LOG"
}

# 入口
case "${1:-start}" in
  start|up)
    start_services
    ;;
  stop|down)
    stop_services
    ;;
  status)
    status_services
    ;;
  logs|log)
    show_logs
    ;;
  *)
    echo "用法: $0 {start|stop|status|logs}"
    exit 1
    ;;
esac
