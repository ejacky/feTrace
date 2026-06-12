#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet("start", "stop", "status", "logs")]
    [string]$Command = "start"
)

$ErrorActionPreference = "Stop"

# 统一使用 UTF-8 输出，避免中文乱码
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
    chcp 65001 | Out-Null
} catch {}

$ROOT_DIR = Split-Path -Parent $PSScriptRoot
$BACKEND_DIR = Join-Path $ROOT_DIR "backend"
$AI_AGENT_DIR = Join-Path $ROOT_DIR "ai_agent"
$LOGS_DIR = Join-Path $ROOT_DIR "logs"
$PIDS_DIR = Join-Path $ROOT_DIR ".pids"
$VENV_DIR = Join-Path $AI_AGENT_DIR ".venv"
$DEV_LOG = Join-Path $LOGS_DIR "dev.log"

New-Item -ItemType Directory -Force -Path $LOGS_DIR | Out-Null
New-Item -ItemType Directory -Force -Path $PIDS_DIR | Out-Null

function Find-Python {
    if (Get-Command python -ErrorAction SilentlyContinue) { return "python" }
    if (Get-Command python3 -ErrorAction SilentlyContinue) { return "python3" }
    return $null
}

$PYTHON_CMD = Find-Python
if (-not $PYTHON_CMD) {
    Write-Host "[dev] 错误：未找到 python 或 python3，请先安装 Python 3.9+" -ForegroundColor Red
    exit 1
}

function Resolve-VenvPython {
    $winPath = Join-Path $VENV_DIR "Scripts/python.exe"
    $unixPath = Join-Path $VENV_DIR "bin/python"
    if (Test-Path $winPath) { return $winPath }
    return $unixPath
}

$PYTHON_BIN = $null

function Setup-Python {
    if (-not (Test-Path $VENV_DIR)) {
        Write-Host "[dev] 创建 Python 虚拟环境..."
        & $PYTHON_CMD -m venv $VENV_DIR
    }
    $script:PYTHON_BIN = Resolve-VenvPython
    Write-Host "[dev] 安装/更新 Python 依赖..."
    & $PYTHON_BIN -m pip install -q --upgrade pip
    & $PYTHON_BIN -m pip install -q -r (Join-Path $AI_AGENT_DIR "requirements.txt")
}

function Setup-Go {
    if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
        Write-Host "[dev] 错误：未找到 go，请先安装 Go 1.24+" -ForegroundColor Red
        exit 1
    }
    Write-Host "[dev] 构建 Go 后端..."
    Push-Location $BACKEND_DIR
    try {
        go mod tidy
        go build -o backend_go main.go
    } finally {
        Pop-Location
    }
}

function Setup-Config {
    $envFile = Join-Path $AI_AGENT_DIR ".env"
    if (-not (Test-Path $envFile)) {
        Write-Host "[dev] 创建 ai_agent/.env（请编辑并填入 DEEPSEEK_API_KEY）..."
        Copy-Item (Join-Path $AI_AGENT_DIR "env.example") $envFile
    }

    $configFile = Join-Path $BACKEND_DIR "config/config.json"
    if (Test-Path $configFile) {
        $cfg = Get-Content $configFile -Raw | ConvertFrom-Json
        $changed = $false
        if (-not $cfg.USE_AI_AGENT_SERVICE) {
            $cfg.USE_AI_AGENT_SERVICE = $true
            $changed = $true
        }
        if ($cfg.AI_AGENT_SERVICE_URL -ne "http://localhost:8002") {
            $cfg.AI_AGENT_SERVICE_URL = "http://localhost:8002"
            $changed = $true
        }
        if ($changed) {
            $cfg | ConvertTo-Json -Depth 10 | Set-Content $configFile -Encoding UTF8
            Write-Host "[dev] 已更新 backend/config/config.json，启用本地 AI Agent"
        }
    }
}

function Start-Services {
    Setup-Python
    Setup-Go
    Setup-Config

    Stop-Services

    # 清空合并日志
    if (Test-Path $DEV_LOG) { Remove-Item $DEV_LOG -Force }

    Write-Host "[dev] 启动 AI Agent 服务（http://localhost:8002）..."
    $aiProcess = Start-Process `
        -FilePath $PYTHON_BIN `
        -ArgumentList "ai_service.py" `
        -WorkingDirectory $AI_AGENT_DIR `
        -NoNewWindow `
        -RedirectStandardOutput $DEV_LOG `
        -RedirectStandardError $DEV_LOG `
        -PassThru
    $aiProcess.Id | Set-Content (Join-Path $PIDS_DIR "ai-agent.pid")

    Write-Host "[dev] 启动 Go 后端（http://localhost:8001）..."
    $backendProcess = Start-Process `
        -FilePath (Join-Path $BACKEND_DIR "backend_go") `
        -WorkingDirectory $BACKEND_DIR `
        -NoNewWindow `
        -RedirectStandardOutput $DEV_LOG `
        -RedirectStandardError $DEV_LOG `
        -PassThru
    $backendProcess.Id | Set-Content (Join-Path $PIDS_DIR "backend.pid")

    Write-Host ""
    Write-Host "[dev] 开发环境已启动"
    Write-Host "[dev] 前端地址：http://localhost:8001"
    Write-Host "[dev] 后端 API：http://localhost:8001/api"
    Write-Host "[dev] AI Agent：http://localhost:8002"
    Write-Host "[dev] 合并日志：$DEV_LOG"
    Write-Host "[dev] 查看日志：.\scripts\dev.ps1 logs"
    Write-Host "[dev] 停止服务：.\scripts\dev.ps1 stop"
    Write-Host ""

    Start-Sleep -Seconds 1
    Show-Status
}

function Stop-Services {
    $stopped = $false
    foreach ($svc in @("ai-agent", "backend")) {
        $pidFile = Join-Path $PIDS_DIR "$svc.pid"
        if (Test-Path $pidFile) {
            $pid = Get-Content $pidFile
            $proc = Get-Process -Id $pid -ErrorAction SilentlyContinue
            if ($proc) {
                Write-Host "[dev] 停止 $svc (pid $pid)..."
                Stop-Process -Id $pid -Force -ErrorAction SilentlyContinue
                $stopped = $true
            }
            Remove-Item $pidFile -Force
        }
    }
    if (-not $stopped) {
        Write-Host "[dev] 没有运行中的服务"
    }
}

function Show-Status {
    foreach ($svc in @("ai-agent", "backend")) {
        $pidFile = Join-Path $PIDS_DIR "$svc.pid"
        $name = if ($svc -eq "ai-agent") { "AI Agent " } else { "Go 后端  " }
        if (Test-Path $pidFile) {
            $pid = Get-Content $pidFile
            $proc = Get-Process -Id $pid -ErrorAction SilentlyContinue
            if ($proc) {
                Write-Host "[dev] $name 运行中 (pid $pid)"
            } else {
                Write-Host "[dev] $name 未运行（pid 文件已过期）"
            }
        } else {
            Write-Host "[dev] $name 未运行"
        }
    }
}

function Show-Logs {
    Write-Host "[dev] 按 Ctrl+C 退出日志查看（不会停止服务）"
    if (-not (Test-Path $DEV_LOG)) {
        Write-Host "[dev] 暂无日志文件"
        return
    }
    Get-Content $DEV_LOG -Wait -Tail 50
}

switch ($Command) {
    "start" { Start-Services }
    "stop" { Stop-Services }
    "status" { Show-Status }
    "logs" { Show-Logs }
    default {
        Write-Host "用法: .\scripts\dev.ps1 {start|stop|status|logs}"
        exit 1
    }
}
