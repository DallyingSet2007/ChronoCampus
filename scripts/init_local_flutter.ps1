# 本地 Windows 初始化 Android / iOS 原生壳脚本（安装好 Flutter SDK 后首次运行一次即可）
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Error "未在 PATH 中检测到 flutter 命令，请先安装 Flutter SDK 并将其 bin 目录加入环境变量 PATH。"
}

Write-Host "1. 备份核心源码文件（防止 flutter create 默认模板覆盖）..." -ForegroundColor Cyan
$backupDir = Join-Path $env:TEMP "cc_flutter_init_backup"
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
Copy-Item "lib\main.dart" "$backupDir\main.dart" -Force
Copy-Item "pubspec.yaml" "$backupDir\pubspec.yaml" -Force
Copy-Item "analysis_options.yaml" "$backupDir\analysis_options.yaml" -Force
Copy-Item "README.md" "$backupDir\README.md" -Force

Write-Host "2. 生成 Android 与 iOS 原生工程目录..." -ForegroundColor Cyan
flutter create --platforms=android,ios --org com.dallying --project-name chrono_campus .

Write-Host "3. 还原知时课表源码与依赖定义..." -ForegroundColor Cyan
Copy-Item "$backupDir\main.dart" "lib\main.dart" -Force
Copy-Item "$backupDir\pubspec.yaml" "pubspec.yaml" -Force
Copy-Item "$backupDir\analysis_options.yaml" "analysis_options.yaml" -Force
Copy-Item "$backupDir\README.md" "README.md" -Force
if (Test-Path "test\widget_test.dart") { Remove-Item "test\widget_test.dart" -Force }
Remove-Item -Recurse -Force $backupDir

Write-Host "4. 注入手机端权限、中文名与应用图标..." -ForegroundColor Cyan
python scripts\apply_platform_configs.py
flutter pub get
dart run flutter_launcher_icons

Write-Host "初始化完成！现在连接 Android 手机运行 'flutter run' 即可 1 秒热重载调试！" -ForegroundColor Green
Pop-Location
