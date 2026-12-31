# Android 构建调试栏

通用 Android 工具栏插件（`jfly-tk.android-build-bar`），纯声明式实现（`type: declarative`），使用 Winc 原生插件设置与终端命令，支持 Windows。适用于任意根目录包含 `gradlew.bat` 的 Android Gradle 工程。

## 工具栏按钮（固定 4 个）

仅当项目根目录存在 `gradlew.bat` 时显示（`when.projectFiles`），平时不会污染非 Android 项目的工具栏：

| 按钮 | 图标 | 行为 |
| --- | --- | --- |
| 强停 | `winc:stop` | 执行 `adb shell am force-stop <包名>` 强停设备/模拟器上的 App；包名会叠加 flavor 与构建类型的 `applicationIdSuffix`（如 `com.example.app.free.debug`） |
| 构建安装启动 | `winc:run` | 执行 `.\gradlew.bat :<模块>:install<变体>`，随后用 `adb shell am start -W -n ...` 启动指定 Activity；工程带 product flavor 时变体为 `<Flavor><BuildType>`（如 `FreeDebug`），否则为 `<BuildType>`（如 `Debug`） |
| 清理 | `winc:clean` | 执行 `.\gradlew.bat :<模块>:clean` |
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

留空字段每次运行时按当前工程自动检测，保存过的非空值会一直保存在设置页并直接复用。

### product flavor 与 `applicationIdSuffix`

- 工程带 product flavor（如 `free` / `paid`）时，安装任务是按变体命名的（如 `installFreeDebug`，不再存在 `installDebug`）。在设置中填写 `flavor` 选择要安装的变体；未选 flavor 时「仅构建」仍使用聚合任务 `assembleDebug`。
- 构建类型与 flavor 上的 `applicationIdSuffix` 会在检测包名时自动叠加，因此带 `.debug`、`.free` 等后缀的工程可以正确启动与强停。
- 若自动检测无法确定（多个 flavor 会改变包名且 `flavor` 留空），脚本会明确报错提示，而不是对错误的包名执行操作。

## 运行环境与外部工具依赖

- Windows、Winc `>= 0.4.0`。
- PowerShell 7（`pwsh.exe` 在 `PATH` 中），**不需要安装 Python**。
- 本机已配置 JDK 与 Android SDK，工程根目录带 `gradlew.bat`（优先使用工程自带 wrapper，不依赖全局 gradle）。
- `adb` 查找顺序：`PATH` → `ANDROID_HOME/platform-tools/adb.exe` → `ANDROID_SDK_ROOT/platform-tools/adb.exe` → 工程 `local.properties` 的 `sdk.dir`。只有点击「强停」或「构建安装启动」时才会调用 `adb`。

## 权限与数据说明

- 权限声明：仅申请 `pwsh.exe` 的 `process` 权限（`{"kind": "process", "command": "pwsh.exe"}`），不申请宽泛的 `"process"`。Winc 只直接启动这一个 `pwsh.exe`，脚本里的 `gradlew.bat`、`adb` 都作为它的子进程运行。
- **首次安装或权限声明变更后的授权提示**：Winc 对新增/变更的权限默认不自动授予，会显示黄色权限确认通知。在你点「允许」之前，Winc 会暂时跳过注册本插件的 `pwsh.exe` 命令，因此执行按钮暂时不能运行，「设置 → 插件」详情页也可能显示按钮目标警告——这是 Winc 的正常安全机制，不是插件故障。授权方式二选一：
  1. 点击黄色权限通知上的 **「允许」**；或
  2. 打开 **设置 → 插件 → Android 构建调试栏**，在权限区域打开 `pwsh.exe` 进程权限开关。
- 授权一次后所有执行按钮立即恢复正常，重启不再提示。「配置」按钮使用内置 `settings` 动作，不需要任何进程权限。
- 脚本只读本地工程文件（`settings.gradle*`、`build.gradle*`、`AndroidManifest.xml`、`gradle/*.versions.toml`、`local.properties`）用于参数自动检测，并调用本地 `gradlew.bat` 和 `adb`。
- 插件本身**不发起网络请求、不上传任何数据**；所有配置由 Winc 本地存储。`gradlew.bat`（依赖下载）和 `adb`（连接本机设备）自身的正常网络/设备通信除外。
