# HarmonyOS NEXT（纯血鸿蒙手机端）一键初始化与 HAP 打包脚本
# 前置要求：已配置 OpenHarmony 社区版 Flutter SDK (https://gitcode.com/openharmony-tpc/flutter_flutter) 与 DevEco Studio
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root

Write-Host "1. 备份核心文件并生成 ohos 鸿蒙手机工程目录..." -ForegroundColor Cyan
$backupDir = Join-Path $env:TEMP "cc_ohos_backup"
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
Copy-Item "lib\main.dart" "$backupDir\main.dart" -Force
Copy-Item "pubspec.yaml" "$backupDir\pubspec.yaml" -Force

flutter create --platforms=ohos --org com.dallying --project-name chrono_campus .

Copy-Item "$backupDir\main.dart" "lib\main.dart" -Force
Copy-Item "$backupDir\pubspec.yaml" "pubspec.yaml" -Force
Remove-Item -Recurse -Force $backupDir

$pubspecText = Get-Content -Raw "pubspec.yaml" -Encoding UTF8
if ($pubspecText -notmatch "dependency_overrides:") {
    $overrides = Get-Content -Raw "ohos\pubspec_ohos_overrides.yaml" -Encoding UTF8
    Add-Content -Path "pubspec.yaml" -Value "`n$overrides" -Encoding UTF8
    Write-Host "已自动附加 OpenHarmony TPC 插件覆盖配置至 pubspec.yaml" -ForegroundColor Yellow
}

# 注入鸿蒙网络权限 ohos.permission.INTERNET 与竖屏锁定
$modJsonPath = "ohos\entry\src\main\module.json5"
if (Test-Path $modJsonPath) {
    $mj = Get-Content -Raw $modJsonPath -Encoding UTF8
    if ($mj -notmatch "ohos\.permission\.INTERNET") {
        $mj = $mj -replace '"module"\s*:\s*\{', "`"module`": {`n    `"requestPermissions`": [{ `"name`": `"ohos.permission.INTERNET`" }],"
        Set-Content -Path $modJsonPath -Value $mj -Encoding UTF8
        Write-Host "已向 ohos/entry/src/main/module.json5 注入 INTERNET 网络权限" -ForegroundColor Green
    }
}

flutter pub get
Write-Host "鸿蒙工程准备就绪！你现在可以在 DevEco Studio 打开 ohos 目录签名真机运行，或执行 'flutter build hap --release' 构建鸿蒙安装包。" -ForegroundColor Green
Pop-Location
