#requires -Version 7.0
<#
.SYNOPSIS
  Winc 插件「Android 构建调试栏」的一键构建脚本（Windows 版；macOS/Linux 使用同目录的 android-build.sh，无需 PowerShell）。

.DESCRIPTION
  动作通过 -Action 传入（build / install-launch / clean / force-stop）；
  变体与可选覆盖项通过环境变量 ANDROID_BAR_* 传入，留空即自动检测。
  运行平台优先取 ANDROID_BAR_HOST_OS（由 Winc 的 ${host:os} 传入），否则由 PowerShell 自动变量检测；无法识别时为 unknown，按本脚本的 Windows 语义处理。
  -DryRun 只打印解析后的参数与命令，不实际调用 gradlew / adb。
#>
[CmdletBinding()]
param(
  [string]$ProjectRoot = '',
  [string]$Action = '',
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# 当前运行平台：优先采用 Winc 按 ${host:os} 传入的 ANDROID_BAR_HOST_OS；
# 否则用 PowerShell 自动变量（$IsWindows / $IsMacOS / $IsLinux）检测；无法识别时为 unknown。
# Windows 使用 gradlew.bat / adb.exe，macOS 与 Linux 使用 gradlew / adb；unknown 按本脚本的 Windows 语义处理。
$HostOs = if ($env:ANDROID_BAR_HOST_OS) { $env:ANDROID_BAR_HOST_OS.Trim().ToLowerInvariant() } else { '' }
if ($HostOs -notin @('windows', 'macos', 'linux')) {
  $HostOs = if ($PSVersionTable.PSVersion.Major -lt 6 -or $IsWindows) { 'windows' }
            elseif ($IsMacOS) { 'macos' }
            elseif ($IsLinux) { 'linux' }
            else { 'unknown' }
}
$isWin = $HostOs -ne 'macos' -and $HostOs -ne 'linux'
$isMac = $HostOs -eq 'macos'

# Gradle（JDK 18+）默认以 UTF-8 输出中文，PowerShell 默认按 GBK 解码子进程输出会乱码，统一改为 UTF-8
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function ConvertFrom-AutoValue([string]$Value) {
  if (-not $Value) { return '' }
  if ($Value -match '^\$\{(input|setting):[A-Za-z0-9_.-]+\}$') { return '' }
  return $Value.Trim()
}

function Get-FileText([string]$Path) {
  if ($Path -and (Test-Path -LiteralPath $Path -PathType Leaf)) {
    return Get-Content -LiteralPath $Path -Raw -Encoding UTF8
  }
  return ''
}

function Get-ModuleBuildFile([string]$Dir) {
  foreach ($name in @('build.gradle', 'build.gradle.kts')) {
    $p = Join-Path $Dir $name
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
  }
  return $null
}

# 去掉 Gradle 脚本注释（保留字符串字面量），避免注释里的配置项干扰检测
function Remove-GradleComments([string]$Text) {
  if (-not $Text) { return '' }
  $sb = [System.Text.StringBuilder]::new($Text.Length)
  $i = 0; $n = $Text.Length; $quote = [char]0
  while ($i -lt $n) {
    $c = $Text[$i]
    if ($quote -ne [char]0) {
      [void]$sb.Append($c)
      if ($c -eq '\' -and $i + 1 -lt $n) { [void]$sb.Append($Text[$i + 1]); $i += 2; continue }
      if ($c -eq $quote) { $quote = [char]0 }
      $i++; continue
    }
    if ($c -eq '"' -or $c -eq "'") { $quote = $c; [void]$sb.Append($c); $i++; continue }
    if ($c -eq '/' -and $i + 1 -lt $n) {
      if ($Text[$i + 1] -eq '/') {
        while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }
        continue
      }
      if ($Text[$i + 1] -eq '*') {
        $i += 2
        while ($i + 1 -lt $n -and -not ($Text[$i] -eq '*' -and $Text[$i + 1] -eq '/')) { $i++ }
        $i = [Math]::Min($i + 2, $n)
        [void]$sb.Append(' ')
        continue
      }
    }
    [void]$sb.Append($c); $i++
  }
  return $sb.ToString()
}

# 返回第一个 `Name { ... }` 代码块的内容（不含外层花括号）
function Get-GradleBlock([string]$Text, [string]$Name) {
  if (-not $Text) { return $null }
  $m = [regex]::Match($Text, "\b$Name\s*\{")
  if (-not $m.Success) { return $null }
  $start = $m.Index + $m.Length
  $depth = 1; $i = $start; $n = $Text.Length; $quote = [char]0
  while ($i -lt $n -and $depth -gt 0) {
    $c = $Text[$i]
    if ($quote -ne [char]0) {
      if ($c -eq '\' -and $i + 1 -lt $n) { $i += 2; continue }
      if ($c -eq $quote) { $quote = [char]0 }
      $i++; continue
    }
    if ($c -eq '"' -or $c -eq "'") { $quote = $c; $i++; continue }
    if ($c -eq '{') { $depth++ }
    elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { break } }
    $i++
  }
  if ($depth -ne 0) { return $null }
  return $Text.Substring($start, $i - $start)
}

# 解析代码块内的直接子块，返回 Header（花括号前的文本）与 Body（花括号内的文本）
function Get-ChildBlocks([string]$Text) {
  $blocks = @()
  if (-not $Text) { return $blocks }
  $i = 0; $n = $Text.Length; $boundary = 0; $quote = [char]0
  while ($i -lt $n) {
    $c = $Text[$i]
    if ($quote -ne [char]0) {
      if ($c -eq '\' -and $i + 1 -lt $n) { $i += 2; continue }
      if ($c -eq $quote) { $quote = [char]0 }
      $i++; continue
    }
    if ($c -eq '"' -or $c -eq "'") { $quote = $c; $i++; continue }
    if ($c -eq '{') {
      $header = $Text.Substring($boundary, $i - $boundary).Trim()
      $depth = 1; $j = $i + 1; $q2 = [char]0
      while ($j -lt $n -and $depth -gt 0) {
        $d = $Text[$j]
        if ($q2 -ne [char]0) {
          if ($d -eq '\' -and $j + 1 -lt $n) { $j += 2; continue }
          if ($d -eq $q2) { $q2 = [char]0 }
          $j++; continue
        }
        if ($d -eq '"' -or $d -eq "'") { $q2 = $d; $j++; continue }
        if ($d -eq '{') { $depth++ }
        elseif ($d -eq '}') { $depth--; if ($depth -eq 0) { break } }
        $j++
      }
      if ($depth -ne 0) { break }
      $blocks += [pscustomobject]@{ Header = $header; Body = $Text.Substring($i + 1, $j - $i - 1) }
      $i = $j + 1; $boundary = $i; continue
    }
    if ($c -eq '}') { $boundary = $i + 1; $i++; continue }
    $i++
  }
  return $blocks
}

# 从子块 Header 提取 buildType / productFlavor 名称（兼容 Kotlin DSL create("x") 与 Groovy x { }）
function Get-BlockEntryName([string]$Header) {
  if (-not $Header) { return '' }
  $m = [regex]::Match($Header, '(?:create|register|maybeCreate|named|getByName)\s*\(\s*["'']([^"'']+)["'']')
  if ($m.Success) { return $m.Groups[1].Value }
  $m = [regex]::Match($Header, '([A-Za-z_][A-Za-z0-9_]*)\s*$')
  if ($m.Success) { return $m.Groups[1].Value }
  return ''
}

# 读取版本目录（gradle/libs.versions.toml 等）中 [plugins] 别名 -> 插件 id 的映射
function Get-CatalogPluginIds([string]$Root) {
  $map = @{}
  $catalogs = @()
  $default = Join-Path $Root 'gradle/libs.versions.toml'
  if (Test-Path -LiteralPath $default -PathType Leaf) { $catalogs += $default }
  $gradleDir = Join-Path $Root 'gradle'
  if (Test-Path -LiteralPath $gradleDir -PathType Container) {
    foreach ($f in @(Get-ChildItem -LiteralPath $gradleDir -Filter '*.versions.toml' -File -ErrorAction SilentlyContinue)) {
      if ($catalogs -notcontains $f.FullName) { $catalogs += $f.FullName }
    }
  }
  foreach ($file in $catalogs) {
    $section = ''
    foreach ($line in @(Get-Content -LiteralPath $file -Encoding UTF8)) {
      $t = $line.Trim()
      if (-not $t -or $t.StartsWith('#')) { continue }
      if ($t -match '^\[(.+)\]$') { $section = $Matches[1].Trim(); continue }
      if ($section -ne 'plugins') { continue }
      $idx = $t.IndexOf('=')
      if ($idx -lt 1) { continue }
      $key = $t.Substring(0, $idx).Trim().Trim([char]'"', [char]"'")
      $val = $t.Substring($idx + 1)
      $m = [regex]::Match($val, '\bid\s*=\s*["'']([^"'']+)["'']')
      if (-not $m.Success) { continue }
      $norm = ($key -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
      if ($norm) { $map[$norm] = $m.Groups[1].Value }
    }
  }
  return $map
}

# 判断模块构建脚本是否应用了 com.android.application（含版本目录 alias(libs.plugins.xxx) 写法）
function Test-AppPluginApplied([string]$BuildText, [hashtable]$CatalogPlugins) {
  $t = Remove-GradleComments $BuildText
  if ($t -match '\bid\s*\(?\s*["'']com\.android\.application["'']') { return $true }
  if ($t -match '\bapply\s+plugin\s*:\s*["'']com\.android\.application["'']') { return $true }
  foreach ($m in [regex]::Matches($t, '\balias\s*\(\s*libs\.plugins\.([A-Za-z0-9_.]+)\s*\)')) {
    $norm = ($m.Groups[1].Value -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
    if ($CatalogPlugins[$norm] -eq 'com.android.application') { return $true }
  }
  return $false
}

function Find-Module([string]$Root) {
  $names = @()
  foreach ($sfName in @('settings.gradle', 'settings.gradle.kts')) {
    $settings = Join-Path $Root $sfName
    if (-not (Test-Path -LiteralPath $settings -PathType Leaf)) { continue }
    $clean = Remove-GradleComments (Get-FileText $settings)
    foreach ($inc in [regex]::Matches($clean, '(?m)^\s*\.?include\s*(?:\((?<body>[^)]*)\)|(?<body>[^\r\n;]+))')) {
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
  $catalog = Get-CatalogPluginIds $Root
  # 1) 明确应用了 com.android.application 插件的模块（兼容版本目录 alias）
  foreach ($name in $names) {
    $bp = Get-ModuleBuildFile (Join-Path $Root $name)
    if ($bp -and (Test-AppPluginApplied (Get-FileText $bp) $catalog)) { return $name }
  }
  # 2) 插件 id 无法识别时（自定义 convention 插件等），优先带 applicationId 的模块，避免误选排在前面的库模块
  foreach ($name in $names) {
    $bp = Get-ModuleBuildFile (Join-Path $Root $name)
    if ($bp) {
      $t = Remove-GradleComments (Get-FileText $bp)
      if ($t -match '\bapplicationId\s*(?:=\s*|\(\s*)?["'']') { return $name }
    }
  }
  if ($names.Count -gt 0) { return $names[0] }
  return ''
}

# 解析 productFlavors 定义（名称、applicationId 覆盖、applicationIdSuffix）
function Get-ProductFlavors([string]$BuildText) {
  $list = @()
  $pfBlock = Get-GradleBlock $BuildText 'productFlavors'
  if (-not $pfBlock) { return $list }
  foreach ($child in @(Get-ChildBlocks $pfBlock)) {
    $name = Get-BlockEntryName $child.Header
    if (-not $name) { continue }
    $dup = $false
    foreach ($existing in $list) { if ($existing.Name -ieq $name) { $dup = $true; break } }
    if ($dup) { continue }
    $body = Remove-GradleComments $child.Body
    $suffix = ''
    $appId = ''
    $m = [regex]::Match($body, '\bapplicationIdSuffix\s*(?:=\s*|\(\s*)?["'']([^"'']*)["'']')
    if ($m.Success) { $suffix = $m.Groups[1].Value }
    $m2 = [regex]::Match($body, '\bapplicationId\s*(?:=\s*|\(\s*)?["'']([A-Za-z0-9_.]+)["'']')
    if ($m2.Success) { $appId = $m2.Groups[1].Value }
    $list += [pscustomobject]@{ Name = $name; ApplicationId = $appId; Suffix = $suffix }
  }
  return $list
}

# 将 Flavor 设置解析为 flavor 定义链：支持单个 flavor 名，也支持多维度拼接名（如 freeGlobal）
function Resolve-FlavorChain([string]$FlavorToken, $Flavors) {
  $result = @()
  if (-not $FlavorToken) { return $result }
  $token = $FlavorToken.Trim()
  foreach ($f in @($Flavors)) {
    if ($f.Name -ieq $token) { return @($f) }
  }
  $ordered = @($Flavors | Sort-Object @{ Expression = { $_.Name.Length }; Descending = $true })
  $rest = $token
  while ($rest.Length -gt 0) {
    $matched = $null
    foreach ($f in $ordered) {
      if ($rest.StartsWith($f.Name, [System.StringComparison]::OrdinalIgnoreCase)) { $matched = $f; break }
    }
    if (-not $matched) { return @() }
    $result += $matched
    $rest = $rest.Substring($matched.Name.Length)
  }
  return $result
}

# 按 Gradle 变体命名规则拼接 flavor 前缀（首段保持原名，后续段首字母大写）
function Join-FlavorPrefix($FlavorChain) {
  $parts = @()
  $idx = 0
  foreach ($f in @($FlavorChain)) {
    if (-not $f) { continue }
    if ($idx -gt 0 -and $f.Name.Length -gt 0) {
      $parts += ($f.Name.Substring(0, 1).ToUpperInvariant() + $f.Name.Substring(1))
    } else {
      $parts += $f.Name
    }
    $idx++
  }
  return ($parts -join '')
}

function Find-Package([string]$Root, [string]$Module, $FlavorChain, [string]$BuildType) {
  $moduleDir = Join-Path $Root $Module
  $bp = Get-ModuleBuildFile $moduleDir
  $text = if ($bp) { Remove-GradleComments (Get-FileText $bp) } else { '' }

  $base = ''
  $defaultBlock = Get-GradleBlock $text 'defaultConfig'
  if ($defaultBlock) {
    $m = [regex]::Match($defaultBlock, '\bapplicationId\s*(?:=\s*|\(\s*)?["'']([A-Za-z0-9_.]+)["'']')
    if ($m.Success) { $base = $m.Groups[1].Value }
  }
  if (-not $base) {
    $m = [regex]::Match($text, '\bapplicationId\s*(?:=\s*|\(\s*)?["'']([A-Za-z0-9_.]+)["'']')
    if ($m.Success) { $base = $m.Groups[1].Value }
  }
  if (-not $base) {
    $m = [regex]::Match($text, '\bnamespace\s*(?:=\s*|\(\s*)?["'']([A-Za-z0-9_.]+)["'']')
    if ($m.Success) { $base = $m.Groups[1].Value }
  }
  if (-not $base) {
    $manifest = Join-Path $moduleDir 'src/main/AndroidManifest.xml'
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
      try {
        $doc = [xml](Get-FileText $manifest)
        $base = $doc.DocumentElement.GetAttribute('package')
      } catch { }
    }
  }
  if (-not $base) { return '' }

  $pkg = $base
  if ($FlavorChain) {
    foreach ($f in @($FlavorChain)) {
      if (-not $f) { continue }
      if ($f.ApplicationId) { $pkg = $f.ApplicationId }
      if ($f.Suffix) { $pkg += $f.Suffix }
    }
  }

  # 构建类型上的 applicationIdSuffix（如 buildTypes.debug.applicationIdSuffix = ".debug"）
  $btBlock = Get-GradleBlock $text 'buildTypes'
  if ($btBlock) {
    $want = $BuildType.ToLowerInvariant()
    foreach ($child in @(Get-ChildBlocks $btBlock)) {
      $name = Get-BlockEntryName $child.Header
      if ($name -and $name.ToLowerInvariant() -eq $want) {
        $body = Remove-GradleComments $child.Body
        $m = [regex]::Match($body, '\bapplicationIdSuffix\s*(?:=\s*|\(\s*)?["'']([^"'']*)["'']')
        if ($m.Success) { $pkg += $m.Groups[1].Value }
        break
      }
    }
  }
  return $pkg
}

function Find-Activity([string]$Root, [string]$Module, [string]$FallbackPkg) {
  $androidNs = 'http://schemas.android.com/apk/res/android'
  $moduleDir = Join-Path $Root $Module
  $ns = ''
  $bp = Get-ModuleBuildFile $moduleDir
  if ($bp) {
    $nm = [regex]::Match((Get-FileText $bp), '\bnamespace\s*(?:=\s*|\(\s*)?\s*["'']([A-Za-z0-9_.]+)["'']')
    if ($nm.Success) { $ns = $nm.Groups[1].Value }
  }
  foreach ($sub in @('main', 'debug')) {
    $path = Join-Path $moduleDir "src/$sub/AndroidManifest.xml"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    try { $xml = [xml](Get-FileText $path) } catch { continue }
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
$wrapperName = if ($isWin) { 'gradlew.bat' } else { 'gradlew' }
if (-not (Test-Path -LiteralPath (Join-Path $root $wrapperName) -PathType Leaf)) {
  Write-Host "[错误] 项目根目录下找不到 $wrapperName：$root" -ForegroundColor Red
  exit 1
}
$gradleDisplay = if ($isWin) { '.\gradlew.bat' } else { 'sh ./gradlew' }

# 调用工程自带 Gradle wrapper：Windows 直接执行 gradlew.bat；
# macOS/Linux 用 sh 启动 gradlew，避免脚本缺少可执行位（如从 Windows 解压或 core.filemode=false 检出的仓库）时失败
function Invoke-Gradle([string]$Task) {
  if ($isWin) {
    & (Join-Path $root 'gradlew.bat') $Task
  } else {
    & sh (Join-Path $root 'gradlew') $Task
  }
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

$type = ConvertFrom-AutoValue $env:ANDROID_BAR_BUILD_TYPE
if (-not $type) { $type = 'Debug' }
# 与 sh 脚本一致：大小写归一化（Gradle 任务名大小写敏感，小写 debug 会拼出无效的 assembledebug）
$norm = $type.ToLowerInvariant()
if ($norm -eq 'debug') { $type = 'Debug' }
elseif ($norm -eq 'release') { $type = 'Release' }
else {
  Write-Host "[错误] 不支持的构建类型：$type（仅支持 Debug / Release）" -ForegroundColor Red
  exit 1
}

$moduleFile = if ($module) { Get-ModuleBuildFile (Join-Path $root $module) } else { $null }
$moduleText = if ($moduleFile) { Remove-GradleComments (Get-FileText $moduleFile) } else { '' }
$flavors = @(Get-ProductFlavors $moduleText)

$flavorToken = ConvertFrom-AutoValue $env:ANDROID_BAR_FLAVOR
if (-not $flavorToken) { $flavorToken = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_FLAVOR }
$flavorChain = @()
$flavorPrefix = ''
$hasFlavor = $false
if ($flavorToken) {
  $flavorChain = @(Resolve-FlavorChain $flavorToken $flavors)
  if ($flavors.Count -gt 0 -and $flavorChain.Count -eq 0) {
    $all = ($flavors | ForEach-Object { $_.Name }) -join ' / '
    Write-Host "[错误] 未识别的 Flavor：$flavorToken（当前工程可选：$all）" -ForegroundColor Red
    exit 1
  }
  $hasFlavor = $true
  if ($flavorChain.Count -gt 0) { $flavorPrefix = Join-FlavorPrefix $flavorChain } else { $flavorPrefix = $flavorToken }
} elseif ($flavors.Count -eq 1) {
  $flavorChain = @($flavors[0])
  $flavorPrefix = $flavors[0].Name
  $hasFlavor = $true
}

$flavorListText = ($flavors | ForEach-Object { $_.Name }) -join ' / '
if ($Action -in @('build', 'install-launch') -and $flavors.Count -gt 1 -and -not $flavorToken) {
  $verb = if ($Action -eq 'build') { '构建' } else { '安装' }
  Write-Host "[错误] 工程包含多个 product flavor（$flavorListText），请在插件设置中填写「Flavor 产品风味」后再执行$verb" -ForegroundColor Red
  exit 1
}

# 已设 Flavor 但仍解析不到定义（例如 flavor 由自定义插件生成）时，保留用户填写的名称用于任务名
$variant = if ($hasFlavor) { "$flavorPrefix$type" } else { $type }
# Gradle 的 assemble/install 任务名会把变体名首字母大写（freeDebug -> assembleFreeDebug / installFreeDebug）
$variantTask = if ($variant) { $variant.Substring(0, 1).ToUpperInvariant() + $variant.Substring(1) } else { $variant }

$pkgOverride = ConvertFrom-AutoValue $env:ANDROID_BAR_PACKAGE
if (-not $pkgOverride) { $pkgOverride = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_PACKAGE }
$pkg = $pkgOverride
if (-not $pkg -and $module) { $pkg = Find-Package $root $module $flavorChain $type }

# 多个 flavor 且未指定 Flavor、又无法确定包名规则时，强停/安装的包名不可靠，直接提示填写
if (-not $pkgOverride -and $module -and $flavors.Count -gt 1 -and -not $flavorToken) {
  $flavorChangesId = $false
  foreach ($f in $flavors) { if ($f.ApplicationId -or $f.Suffix) { $flavorChangesId = $true; break } }
  if ($flavorChangesId -and $Action -in @('install-launch', 'force-stop')) {
    Write-Host "[错误] 工程包含多个 product flavor（$flavorListText）且会改变应用包名，请在插件设置中填写「Flavor 产品风味」" -ForegroundColor Red
    exit 1
  }
}

$activity = ConvertFrom-AutoValue $env:ANDROID_BAR_ACTIVITY
if (-not $activity) { $activity = ConvertFrom-AutoValue $env:ANDROID_BAR_SETTING_ACTIVITY }
if (-not $activity -and $module) { $activity = Find-Activity $root $module $pkg }

function Find-Adb {
  param([string]$ProjectDir)
  $adbName = if ($isWin) { 'adb.exe' } else { 'adb' }
  $cmd = Get-Command $adbName -ErrorAction SilentlyContinue
  if (-not $cmd -and $isWin) { $cmd = Get-Command 'adb' -ErrorAction SilentlyContinue }
  if ($cmd -and $cmd.Source) { return $cmd.Source }
  $sdkDirs = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)
  # 仅按识别出的平台补默认 SDK 目录；未知平台不猜测，仍使用 PATH / ANDROID_HOME / ANDROID_SDK_ROOT / local.properties
  if (-not $isWin) {
    $homeDir = [Environment]::GetFolderPath('UserProfile')
    if ($homeDir) {
      if ($isMac) { $sdkDirs += (Join-Path $homeDir 'Library/Android/sdk') }
      else { $sdkDirs += (Join-Path $homeDir 'Android/Sdk'); $sdkDirs += (Join-Path $homeDir 'Android/sdk') }
    }
  }
  $localProps = Join-Path $ProjectDir 'local.properties'
  if (Test-Path -LiteralPath $localProps) {
    foreach ($line in Get-Content -LiteralPath $localProps -Encoding UTF8) {
      if ($line -match '^\s*sdk\.dir\s*=\s*(.+?)\s*$') {
        $sdkDir = $Matches[1].Replace('\:', ':').Replace('\\', '\')
        $sdkDirs += $sdkDir
      }
    }
  }
  foreach ($sdk in $sdkDirs) {
    if (-not $sdk) { continue }
    $candidate = Join-Path (Join-Path $sdk 'platform-tools') $adbName
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  }
  throw "未找到 $adbName，请将 Android SDK platform-tools 加入 PATH，或配置 ANDROID_HOME / ANDROID_SDK_ROOT / local.properties 的 sdk.dir"
}

Push-Location -LiteralPath $root
try {
  if (-not $module) { throw '未检测到 Gradle 模块，请在插件设置中填写「Gradle 模块名」' }
  $flavorLabel = if ($hasFlavor) { "  Flavor=$flavorPrefix" } else { '' }
  Write-Host "平台：$HostOs  项目目录：$root" -ForegroundColor DarkGray
  Write-Host "构建参数：类型=$type$flavorLabel  模块=$taskModule  包名=$pkg  Activity=$activity" -ForegroundColor Cyan

  if ($Action -eq 'build') {
    $task = if ($hasFlavor) { ":${taskModule}:assemble$variantTask" } else { ":${taskModule}:assemble$type" }
    Write-Host "▶ 执行：$gradleDisplay $task" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    Invoke-Gradle $task
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 构建成功' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'clean') {
    $task = ":${taskModule}:clean"
    Write-Host "▶ 执行：$gradleDisplay $task" -ForegroundColor Green
    if ($DryRun) { exit 0 }
    Invoke-Gradle $task
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Host '[完成] 清理成功' -ForegroundColor Green
    exit 0
  }

  if ($Action -eq 'install-launch') {
    if (-not $pkg -or -not $activity) { throw '未检测到应用包名或启动 Activity，请在插件设置中填写包名与 Activity' }
    $task = ":${taskModule}:install$variantTask"
    $component = if ($activity.Contains('/')) { $activity } else { "$pkg/$activity" }
    Write-Host "▶ 执行：$gradleDisplay $task" -ForegroundColor Green
    if (-not $DryRun) {
      Invoke-Gradle $task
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
