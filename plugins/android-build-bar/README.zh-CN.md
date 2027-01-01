# Android 构建调试栏

[English README](README.md)

通用 Android 工具栏插件（`jfly-tk.android-build-bar`），纯声明式实现（`type: declarative`），使用 Winc 原生插件设置与终端命令，支持 Windows、macOS 与 Linux。命令参数按 Winc 判定出的宿主平台自动适配（Windows 用 PowerShell 脚本，macOS/Linux 用 POSIX `sh` 脚本）。适用于根目录包含 `gradlew.bat` 或 `gradlew` 的 Android Gradle 工程。

## 工具栏按钮（固定 4 个）

仅当项目根目录存在任一 Gradle wrapper（`gradlew.bat` 或 `gradlew`，`when.projectFiles`）时显示命令与按钮，平时不会污染非 Android 项目的工具栏：

| 按钮 | 图标 | 行为 |
| --- | --- | --- |
| 强停 | `winc:stop` | 执行 `adb shell am force-stop <包名>` 强停设备/模拟器上的 App；包名会叠加 flavor 与构建类型的 `applicationIdSuffix`（如 `com.example.app.free.debug`） |
| 构建安装启动 | `winc:run` | 执行 `:<模块>:install<变体>`，随后用 `adb shell am start -W -n ...` 启动指定 Activity；工程带 product flavor 时变体为 `<Flavor><BuildType>`（如 `FreeDebug`），否则为 `<BuildType>`（如 `Debug`） |
| 清理 | `winc:clean` | 执行 `:<模块>:clean` |
| 配置 | `winc:configure` | 调用内置 `settings` 命令打开 Winc 设置页，在左侧列表选择「Android 构建调试栏」即可修改参数 |

**点执行按钮永不弹输入框**：点击后立即在 Winc 集成终端实时流式输出 Gradle / adb 日志。命令面板的「强停 App」「构建安装启动」「清理」「仅构建」也可随时调用。

## 参数配置（原生插件设置）

参数通过 `contributes.settings` 声明，存放在 Winc 原生「设置 → 插件」页中，重启后自动保留并回显已保存的值；不同项目需要不同参数时，可在设置页开启 Winc 的「仅对当前项目单独设置」。

| 设置项 key | 标题 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `buildType` | 构建类型 | `Debug` | `Debug` 或 `Release` |
| `moduleName` | Gradle 模块名 | 留空（自动检测） | 如 `app` 或 `:feature:demo`；留空时从 `settings.gradle(.kts)` 自动选择应用模块，支持 `id("com.android.application")` 与版本目录写法 `alias(libs.plugins.android.application)`（从 `gradle/libs.versions.toml` 解析插件 id） |
| `flavor` | Flavor 产品风味 | 留空（自动检测） | 要构建/安装的 product flavor，如 `free`。留空时：无 flavor 直接使用构建类型；仅有一个 flavor 自动选择；存在多个 flavor 时安装/强停会提示填写。多维度 flavor 用拼接名，如 `paidGlobal` |
| `packageName` | 应用包名 | 留空（自动检测） | 用于 `adb start` / `force-stop` 的包名；留空时自动读取 `applicationId`（或 `namespace`、Manifest `package`），并叠加所选 flavor 的 `applicationId`/`applicationIdSuffix` 与构建类型的 `applicationIdSuffix`，如 `com.example.app.free.debug` |
| `activity` | 启动 Activity | 留空（自动检测） | 支持完整类名（`com.example.app.MainActivity`）或短名（`.MainActivity`）；留空时自动解析 `AndroidManifest.xml` 中的 `MAIN` + `LAUNCHER` Activity |
| `pwshPath` | PowerShell 7 路径（Windows） | 留空 | **仅 Windows 使用**：`pwsh.exe` 的路径；留空则在 `PATH` 中查找 `pwsh`。Linux / macOS 使用系统自带 `sh`，不读取此项 |

留空字段每次运行时按当前工程自动检测，保存过的非空值会一直保存在设置页并直接复用。

### product flavor 与 `applicationIdSuffix`

- 工程带 product flavor（如 `free` / `paid`）时，安装任务是按变体命名的（如 `installFreeDebug`，不再存在 `installDebug`）。在设置中填写 `flavor` 选择要安装的变体；未选 flavor 时「仅构建」仍使用聚合任务 `assembleDebug`。
- 构建类型与 flavor 上的 `applicationIdSuffix` 会在检测包名时自动叠加，因此带 `.debug`、`.free` 等后缀的工程可以正确启动与强停。
- 若自动检测无法确定（多个 flavor 会改变包名且 `flavor` 留空），脚本会明确报错提示，而不是对错误的包名执行操作。

## 运行环境与外部工具依赖

- 支持平台：Windows、macOS、Linux（插件清单顶层 `platforms` 显式列出三者），Winc `>= 0.4.0`。
- **平台自动识别与适配**（Winc 官方推荐写法）：
  - 插件清单每个命令只写一份，`command` / `args` 使用按平台取值的对象：`default` 为 `sh` + `scripts/android-build.sh`，`windows` 覆盖为 `pwsh.exe` + `scripts/android-build.ps1`。Winc 自动判定宿主平台并选取对应值；`default` 用于 macOS、Linux 以及没有单独配置键的平台。
  - 宿主平台的判定遵循 Winc 规则：本地工程为本机，WSL 工程为 Linux，远程工程为远端主机；本插件命令引用 `${plugin:dir}`，因此只在运行 Winc 的本机执行。
  - 每个命令通过环境变量 `ANDROID_BAR_HOST_OS: "${host:os}"` 把 Winc 判定出的宿主平台传给脚本。脚本优先采用该值；脱离 Winc 手动运行时，PowerShell 脚本退回内置自动变量 `$IsWindows` / `$IsMacOS` / `$IsLinux`，`sh` 脚本退回 POSIX `uname -s`（`Darwin` → `macos`、`Linux` → `linux`）。二者都无法识别时记为 `unknown`，不猜测系统专属目录。
  - 按识别结果适配行为：`windows` 使用 `gradlew.bat` 与 `adb.exe`；`macos` / `linux` 使用 `sh ./gradlew` 与 `adb`。`adb` 默认 SDK 目录只在识别出平台时补充：macOS 为 `~/Library/Android/sdk`，Linux 为 `~/Android/Sdk`、`~/Android/sdk`；`unknown` 不补默认目录，仍按下面的通用查找顺序处理。脚本开头会输出 `平台：<值>` 便于确认识别结果。
- 运行脚本按平台区分，两个脚本功能一致：
  - **Windows**：需要 PowerShell 7（`pwsh.exe` 在 `PATH` 中），执行 `scripts/android-build.ps1`。未安装时插件页与命令执行前会提示并给出安装链接；也可在设置 `pwshPath` 中指出 `pwsh.exe` 的实际路径。
  - **macOS / Linux**：**不需要 PowerShell**，只用系统自带的 `sh` 与 `awk`，执行 `scripts/android-build.sh`（POSIX sh 脚本，无任何额外依赖）。
  - **不需要安装 Python**。
- 本机已配置 JDK 与 Android SDK，工程根目录带 Gradle wrapper：Windows 为 `gradlew.bat`，macOS/Linux 为 `gradlew`（由 `sh ./gradlew` 启动，避免缺少可执行位时失败；优先使用工程自带 wrapper，不依赖全局 gradle）。
- `adb` 查找顺序：`PATH` → `ANDROID_HOME/platform-tools` → `ANDROID_SDK_ROOT/platform-tools` → 默认 SDK 目录（按上文平台识别结果补充）→ 工程 `local.properties` 的 `sdk.dir`。只有点击「强停」或「构建安装启动」时才会调用 `adb`。

## 权限与数据说明

- 权限声明（最小化）：`{"kind": "process", "command": "sh", "args": ["${plugin:dir}/scripts/android-build.sh"]}`（只允许启动插件自带的 sh 脚本）与 `{"kind": "process", "command": "pwsh", "args": ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "${plugin:dir}/scripts/android-build.ps1"]}`（只允许按这组固定参数启动插件自带的 PowerShell 脚本，Windows 上 `pwsh` 按规则匹配 `pwsh.exe`），不申请宽泛的 `"process"`。实际执行时：Windows 只启动 `pwsh.exe`，macOS/Linux 只启动 `sh <插件目录>/scripts/android-build.sh`；脚本里的 `gradlew.bat`/`gradlew`、`adb` 都作为它的子进程运行。
- **首次安装或权限声明变更后的授权提示**：Winc 对新增/变更的权限默认不自动授予，会显示黄色权限确认通知。在你点「允许」之前，Winc 会暂时跳过注册本插件对应的命令，因此执行按钮暂时不能运行，「设置 → 插件」详情页也可能显示按钮目标警告——这是 Winc 的正常安全机制，不是插件故障。授权方式二选一：
  1. 点击黄色权限通知上的 **「允许」**；或
  2. 打开 **设置 → 插件 → Android 构建调试栏**，在权限区域打开 `pwsh ... android-build.ps1`（启动 PowerShell 脚本）与 `sh .../scripts/android-build.sh`（启动 sh 脚本）的开关。
- 授权一次后所有执行按钮立即恢复正常，重启不再提示。「配置」按钮使用内置 `settings` 动作，不需要任何进程权限。
- 脚本只读本地工程文件（`settings.gradle*`、`build.gradle*`、`AndroidManifest.xml`、`gradle/*.versions.toml`、`local.properties`）用于参数自动检测，并调用本地 Gradle wrapper 和 `adb`。
- 插件本身**不发起网络请求、不上传任何数据**；所有配置由 Winc 本地存储。Gradle wrapper（依赖下载）和 `adb`（连接本机设备）自身的正常网络/设备通信除外。
