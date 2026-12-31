#requires -Version 7.0
<#
.SYNOPSIS
  Winc 插件「Android 构建调试栏」的一键构建脚本（自动检测、零弹窗）。

.DESCRIPTION
  动作通过 -Action 传入（build / install-launch / clean / force-stop）；
  变体与可选覆盖项通过环境变量 ANDROID_BAR_* 传入，留空即自动检测。
  -DryRun 只打印解析后的参数与命令，不实际调用 gradlew / adb。
#>
[CmdletBinding()]
param(
  [string]$ProjectRoot = '',
  [string]$Action = '',
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# Gradle（JDK 18+）默认以 UTF-8 输出中文，PowerShell 默认按 GBK 解码子进程输出会乱码，统一改为 UTF-8
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function ConvertFrom-AutoValue([string]$Value) {
  if (-not $Value) { return '' }
  if ($Value -match '^\$\{(input|setting):[A-Za-z0-9_.-]+\}$') { return '' }
  return $Value.Trim()
}

function Get-ModuleBuildFile([string]$Dir) {
  foreach ($name in @('build.gradle', 'build.gradle.kts')) {
    $p = Join-Path $Dir $name
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
  }
  return $null
}

function Find-Module([string]$Root) {
  $names = @()
  foreach ($sfName in @('settings.gradle', 'settings.gradle.kts')) {
    $settings = Join-Path $Root $sfName
    if (-not (Test-Path -LiteralPath $settings -PathType Leaf)) { continue }
    $raw = Get-Content -LiteralPath $settings -Raw -Encoding UTF8
    $clean = [regex]::Replace($raw, '/\*[\s\S]*?\*/', '')
    $clean = [regex]::Replace($clean, '(?m)^\s*//.*$', '')
    foreach ($inc in [regex]::Matches($clean, '(?m)^\s*include\s*(?:\((?<body>[^)]*)\)|(?<body>[^\r\n;]+))')) {
      foreach ($s in [regex]::Matches($inc.Groups['body'].Value, "['""]([^'""]+)['""]")) {
        $mod = ($s.Groups[1].Value.Trim().TrimStart(':') -replace ':', '/')
        if ($mod -and $names -notcontains $mod) { $names += $mod }
      }
    }
    break
  }
  if (-not $names) {
    foreach ($dir in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
      if (Get-ModuleBuildFile $dir.FullName) { $names += $dir.Name }
    }
  }
  foreach ($name in $names) {
    $bp = Get-ModuleBuildFile (Join-Path $Root $name)
    if ($bp -and (Get-Content -LiteralPath $bp -Raw -Encoding UTF8) -match 'com\.android\.application') { return $name }
  }
  if ($names.Count -gt 0) { return $names[0] }
  return ''
}

function Find-Package([string]$Root, [string]$Module) {
  $moduleDir = Join-Path $Root $Module
  $bp = Get-ModuleBuildFile $moduleDir
  $text = if ($bp) { Get-Content -LiteralPath $bp -Raw -Encoding UTF8 } else { '' }
  foreach ($key in @('applicationId', 'namespace')) {
    $m = [regex]::Match($text, "\b$key\s*(?:=\s*|\(\s*)?\s*['""]([A-Za-z0-9_.]+)['""]")
    if ($m.Success) { return $m.Groups[1].Value }
  }
  $manifest = Join-Path $moduleDir 'src/main/AndroidManifest.xml'
  if (Test-Path -LiteralPath $manifest -PathType Leaf) {
    try {
      $doc = [xml](Get-Content -LiteralPath $manifest -Raw -Encoding UTF8)
      $pkg = $doc.DocumentElement.GetAttribute('package')
      if ($pkg) { return $pkg }
    } catch { }
  }
  return ''
}

function Find-Activity([string]$Root, [string]$Module, [string]$FallbackPkg) {
  $androidNs = 'http://schemas.android.com/apk/res/android'
  $moduleDir = Join-Path $Root $Module
  $ns = ''
  $bp = Get-ModuleBuildFile $moduleDir
  if ($bp) {
    $nm = [regex]::Match((Get-Content -LiteralPath $bp -Raw -Encoding UTF8), '\bnamespace\s*(?:=\s*|\(\s*)?\s*["'']([A-Za-z0-9_.]+)["'']')
    if ($nm.Success) { $ns = $nm.Groups[1].Value }
  }
  foreach ($sub in @('main', 'debug')) {
    $path = Join-Path $moduleDir "src/$sub/AndroidManifest.xml"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    try { $xml = [xml](Get-Content -LiteralPath $path -Raw -Encoding UTF8) } catch { continue }
    $pkg = $xml.DocumentElement.GetAttribute('package')
    if (-not $pkg) { $pkg = $(if ($ns) { $ns } else { $FallbackPkg }) }
    $nodes = $xml.SelectNodes("//*[local-name()='activity' or local-name()='activity-alias']")
    foreach ($act in $nodes) {
      foreach ($filter in $act.SelectNodes("./*[local-name()='intent-filter']")) {
        $hasMain = $false
        $hasLauncher = $false
        foreach ($child in $filter.ChildNodes) {
          if ($child.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
          $val = $child.GetAttribute('name', $androidNs)
          if (-not $val) { $val = $child.GetAttribute('name') }
          if ($child.LocalName -eq 'action' -and $val -eq 'android.intent.action.MAIN') { $hasMain = $true }
          if ($child.LocalName -eq 'category' -and $val -eq 'android.intent.category.LAUNCHER') { $hasLauncher = $true }
        }
        if ($hasMain -and $hasLauncher) {
          $name = $act.GetAttribute('name', $androidNs)
          if (-not $name) { $name = $act.GetAttribute('name') }
          if (-not $name) { continue }
          if ($name.StartsWith('.')) { return "$pkg$name" }
          if ($name -notmatch '\.') { return $(if ($pkg) { "$pkg.$name" } else { $name }) }
          return $name
        }
      }
    }
  }
  return ''
}

if (-not $ProjectRoot) { $ProjectRoot = (Get-Location).ProviderPath }
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
if (-not (Test-Path -LiteralPath (Join-Path $root 'gradlew.bat') -PathType Leaf)) {
  Write-Host "[错误] 项目根目录下找不到 gradlew.bat：$root" -ForegroundColor Red
  exit 1
}

$Action = (ConvertFrom-AutoValue $Action).ToLowerInvariant()
if (-not $Action) { $Action = (ConvertFrom-AutoValue $env:ANDROID_BAR_ACTION).ToLowerInvariant() }
if ($Action -notin @('build', 'install-launch', 'clean', 'force-stop')) {
  Write-Host "[错误] 未知操作：$Action（应为 build / install-launch / clean / force-stop）" -ForegroundColor Red
  exit 1
}

$module = ConvertFrom-AutoValue $env:ANDROID_BAR_MODULE
if (-not $module) { $module = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_MODULE }
if ($module) { $module = $module.TrimStart(':') -replace '\\', '/' -replace ':', '/' } else { $module = Find-Module $root }
$taskModule = $module -replace '/', ':'

$pkg = ConvertFrom-AutoValue $env:ANDROID_BAR_PACKAGE
if (-not $pkg) { $pkg = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_PACKAGE }
if (-not $pkg -and $module) { $pkg = Find-Package $root $module }

$activity = ConvertFrom-AutoValue $env:ANDROID_BAR_ACTIVITY
if (-not $activity) { $activity = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_ACTIVITY }
if (-not $activity -and $module) { $activity = Find-Activity $root $module $pkg }

$type = ConvertFrom-AutoValue $env:ANDROID_BAR_BUILD_TYPE
if (-not $type) { $type = 'Debug' }
if ($type -notin @('Debug', 'Release')) {
  Write-Host "[错误] 不支持的构建类型：$type（仅支持 Debug / Release）" -ForegroundColor Red
  exit 1
}

function Find-Adb {
  param([string]$ProjectDir)
  $cmd = Get-Command adb.exe -ErrorAction SilentlyContinue
  if ($cmd -and $cmd.Source) { return $cmd.Source }
  $sdkDirs = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)
  $localProps = Join-Path $ProjectDir 'local.properties'
  if (Test-Path -LiteralPath $localProps) {
    foreach ($line in Get-Content -LiteralPath $localProps -Encoding UTF8) {
      if ($line -match '^\s*sdk\.dir\s*=\s*(.+?)\s*$') {
        $sdkDirs += $Matches[1].Replace('\:', ':').Replace('\\', '\')
      }
    }
  }
  foreach ($sdk in $sdkDirs) {
    if (-not $sdk) { continue }
    $candidate = Join-Path $sdk 'platform-tools\adb.exe'
    if (Test-Path -LiteralPath $candidate) { return $candidate }
  }
  throw '未找到 adb.exe，请将 Android SDK platform-tools 加入 PATH，或配置 ANDROID_HOME / local.properties 的 sdk.dir'
}

Push-Location -LiteralPath $root
try {
  if (-not $module) { throw '未检测到 Gradle 模块，请在插件设置中填写「Gradle 模块名」' }
  Write-Host "项目目录：$root" -ForegroundColor DarkGray
  Write-Host "构建参数：类型=$type  模块=$taskModule  包名=$pkg  Activity=$activity" -ForegroundColor Cyan

  if ($Action -eq 'build') {
    $task = ":${taskModule}:assemble$type"
    Write-Host "▶ 执行：.\gradlew.bat $task" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    & .\gradlew.bat $task
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 构建成功' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'clean') {
    $task = ":${taskModule}:clean"
    Write-Host "▶ 执行：.\gradlew.bat $task" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    & .\gradlew.bat $task
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 清理成功' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'install-launch') {
    if (-not $pkg -or -not $activity) { throw '未检测到应用包名或启动 Activity，请在插件设置中填写包名与 Activity' }
    $task = ":${taskModule}:install$type"
    $component = if ($activity.Contains('/')) { $activity } else { "$pkg/$activity" }
    Write-Host "▶ 执行：.\gradlew.bat $task" -ForegroundColor Green
    if (-not $DryRun) {
      & .\gradlew.bat $task
      if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    $adb = if ($DryRun) { 'adb' } else { Find-Adb $root }
    Write-Host "▶ 启动：$adb shell am start -W -n $component" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    & $adb shell am start -W -n $component
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 已构建、安装并启动' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'force-stop') {
    if (-not $pkg) { throw '未检测到应用包名，请在插件设置中填写包名' }
    $adb = if ($DryRun) { 'adb' } else { Find-Adb $root }
    Write-Host "▶ 执行：$adb shell am force-stop $pkg" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    & $adb shell am force-stop $pkg
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 已强停应用' -ForegroundColor Green
    exit 0
  }
} catch {
  Write-Host "[错误] $($_.Exception.Message)" -ForegroundColor Red
  exit 1
} finally {
  Pop-Location
}
