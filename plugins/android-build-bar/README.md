# Android Build Bar

[中文文档](README.zh-CN.md)

General-purpose Android toolbar plugin for [Winc](https://winc.si) (`jfly-tk.android-build-bar`), built as a pure **declarative** plugin (`type: declarative`) with native plugin settings and terminal commands. Supports Windows.

## Toolbar buttons

The plugin contributes **4 buttons** on the plugin toolbar and only appears in projects that contain `gradlew.bat` at the root (`when.projectFiles`):

| Button | Icon | Action |
| --- | --- | --- |
| 强停 | stop | Runs `adb shell am force-stop <package>` to stop the app on a connected device/emulator. The package includes flavor and build-type `applicationIdSuffix` (e.g. `com.example.app.free.debug`). |
| 构建安装启动 | run | Runs `gradlew.bat :<module>:install<Variant>` and launches the main activity via `adb shell am start -W -n ...`. `<Variant>` is `<Flavor><BuildType>` (e.g. `FreeDebug`) when the project uses product flavors, otherwise `<BuildType>` (e.g. `Debug`). |
| 清理 | clean | Runs `gradlew.bat :<module>:clean`. |
| 配置 | configure | Opens Winc's native Settings window (`settings` command), where plugin settings are listed. |

Clicking an action button runs **immediately without input dialogs**. Gradle and adb output streams live in Winc's integrated terminal, and the same commands are also available from the Command Palette (`强停 App`, `构建安装启动`, `清理`, `仅构建`).

## Settings (插件设置)

Parameters are declared with `contributes.settings` and edited in **Settings → Plugins → Android 构建调试栏** (or click the toolbar **配置** button to open Settings, then choose the plugin in the sidebar). Settings are stored by Winc locally and persist across restarts. You can also enable Winc's per-project override to keep different settings for different Android projects.

| Setting key | Title | Default | Description |
| --- | --- | --- | --- |
| `buildType` | 构建类型 | `Debug` | `Debug` or `Release`. |
| `moduleName` | Gradle 模块名 | `""` (auto) | Module path such as `app` or `:feature:demo`. Leave empty to auto-select the `com.android.application` module from `settings.gradle` / `settings.gradle.kts`, including the version-catalog form `alias(libs.plugins.android.application)` (resolved through `gradle/libs.versions.toml`). |
| `flavor` | Flavor 产品风味 | `""` (auto) | Product flavor to build/install, e.g. `free`. Leave empty: no flavors → build type is used directly; exactly one flavor → selected automatically; multiple flavors → install/force-stop ask you to fill this setting. Multi-dimension flavors use the concatenated name, e.g. `paidGlobal`. |
| `packageName` | 应用包名 | `""` (auto) | Application package name for `adb start` / `force-stop`. Leave empty to auto-detect `applicationId` (or `namespace` / manifest `package`) and apply the selected flavor's `applicationId`/`applicationIdSuffix` plus the build type's `applicationIdSuffix`, e.g. `com.example.app.free.debug`. |
| `activity` | 启动 Activity | `""` (auto) | Full class name (`com.example.app.MainActivity`) or short name (`.MainActivity`). Leave empty to auto-detect the `MAIN` + `LAUNCHER` activity from `AndroidManifest.xml`. |

When fields are left empty, the script auto-detects them on each run from the current project, so the same configuration works out of the box for most Android projects. Values entered in the settings page are saved immediately and re-displayed when you reopen settings.

### Product flavors and `applicationIdSuffix`

- With product flavors (e.g. `free` / `paid`), install tasks are variant-specific: `installFreeDebug` instead of `installDebug`. Set the `flavor` setting to choose which one to install; `仅构建` without a flavor keeps using the aggregate task `assembleDebug`.
- `applicationIdSuffix` on build types and flavors is applied when detecting the package name, so projects that append `.debug`, `.free`, etc. launch and force-stop the correct package.
- If auto-detection cannot decide (multiple flavors that change the package, with `flavor` empty), the script stops with a clear message instead of acting on the wrong package.

## Requirements and external tools

- Windows, Winc `>= 0.4.0`.
- PowerShell 7 (`pwsh.exe` available in `PATH`). **Python is not required.**
- A Java JDK and Android SDK configured for your project; the project root must contain `gradlew.bat`.
- `adb` (Android SDK Platform-Tools): looked up in `PATH`, then `ANDROID_HOME/platform-tools/adb.exe`, `ANDROID_SDK_ROOT/platform-tools/adb.exe`, or `sdk.dir` from `local.properties`. `adb` and build/install tasks only run when the corresponding action button is clicked.

## Permissions and data behavior

- Declared permission: `process` limited to launching `pwsh.exe` (`{"kind": "process", "command": "pwsh.exe"}`), not blanket `process`. Only this PowerShell process is launched by Winc; child tools (`gradlew.bat`, `adb`) run as its child processes.
- **First install / permission change prompt**: Winc holds newly declared or changed permissions as *pending* and shows a yellow permission notice. Until you approve it, Winc skips registering the plugin's `pwsh.exe` commands, so the execution buttons cannot run yet and Settings → Plugins may list button-target warnings for them (this is Winc's normal permission mechanism, not a plugin fault). To grant it:
  1. Click **Allow (允许)** on the yellow permission notification, **or**
  2. Open **Settings → Plugins → Android Build Bar (Android 构建调试栏)** and turn on the `pwsh.exe` process permission toggle.
- After granting once, all execution buttons work immediately and no prompt appears again on restart. The **配置** button uses Winc's built-in `settings` action and needs no process permission.
- The script reads local project files (`settings.gradle*`, module `build.gradle*`, `AndroidManifest.xml`, `gradle/*.versions.toml`, `local.properties`) to detect module, flavor, package, and activity names, and invokes `gradlew.bat` and `adb` locally.
- The plugin itself makes **no network requests and uploads no data**. Winc stores plugin settings locally in its own settings/state files. Note that `gradlew.bat` and `adb` themselves may access the network (e.g. Gradle dependency downloads) or communicate with your connected device as normal.
