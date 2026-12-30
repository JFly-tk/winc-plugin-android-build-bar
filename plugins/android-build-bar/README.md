# Android 构建调试栏

一款面向 Android Gradle 工程的 Winc 声明式插件，在标签栏下方的插件栏（`toolbar`）提供 3 个快捷按钮：构建、安装启动、强停。执行构建或安装时通过 Winc 原生输入选择框选择 Debug / Release 变体。支持 Windows。

## 环境依赖

| 程序 | 用途 |
| --- | --- |
| `gradlew.bat` | 工程自带的 Gradle Wrapper，用于构建与安装 APK（需配置 JDK 与 Android SDK） |
| `adb` | 启动、停止应用，需来自 Android SDK Platform-Tools 并加入 `PATH` |
| `pwsh.exe` | PowerShell 7，用于串联变体任务与安装启动步骤 |

使用前请确保已通过 `adb devices` 连接好测试设备。

## 按钮与变体选择

工具栏从左到右显示 3 个按钮：

| 按钮 | 功能 |
| --- | --- |
| 构建 | 点击后弹出 `Debug（调试）` / `Release（发布）` 下拉选择框，选中后执行对应的 `assembleDebug` 或 `assembleRelease` |
| 安装启动 | 点击后弹出变体选择框，选中后执行对应的 `installDebug` / `installRelease`，成功后通过 `adb` 启动指定 Activity |
| 强停 | 直接通过 `adb shell am force-stop` 停止目标应用，不弹变体选择框 |

变体选择使用 Winc 原生 `inputs`（`choice`）机制。**每次点击「构建」或「安装启动」都会强制弹出选择框**：已设置 `"remember": false` 且不写 `default`——因为 Winc 在输入项已有默认值或缓存记忆值时会跳过弹框直接执行，必须让运行前取值为空才会弹出询问，无需插件自行写状态文件。

## 注意事项

- Release 构建使用发布签名并启用了混淆/压缩。若设备上已安装 Debug 签名的同名应用，`installRelease` 会因签名冲突失败，需要先卸载设备上的旧版本。
- 按钮仅在当前窗口项目根目录存在 `baidusdkdemo/build.gradle` 时显示（命令的 `when.projectFiles` 控制）。
- `toolbar`（标签栏下方的插件栏）需要窗口中有打开的文件标签页；更新布局后如未自动刷新，重载一次 Winc 窗口即可。

## 适配其他工程

复用到其他 Android 项目时，修改 `plugin.json` 中命令的 Gradle 模块名、`when.projectFiles` 条件、`adb` 包名与启动 Activity 即可，无需其他依赖文件。

## 权限与许可证

- 权限：申请 `process` 权限，用于启动上述 PowerShell 构建脚本与 `adb` 子进程。
- 许可证：MIT（见 `LICENSE`）。
