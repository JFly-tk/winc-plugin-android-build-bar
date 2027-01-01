# Android Build Bar

[中文文档](README.zh-CN.md)

General-purpose Android toolbar plugin for [Winc](https://winc.si) (`jfly-tk.android-build-bar`), built as a pure **declarative** plugin (`type: declarative`) with native plugin settings and terminal commands. Supports Windows, macOS and Linux. Command configuration is adapted automatically to the host platform Winc detects (PowerShell script on Windows, POSIX `sh` script on macOS/Linux). Works with any Android Gradle project whose root contains `gradlew.bat` or `gradlew`.

## Toolbar buttons

The plugin contributes **4 buttons** on the plugin toolbar and only appears in projects that contain a Gradle wrapper (`gradlew.bat` or `gradlew`, via `when.projectFiles`):

| Button | Icon | Action |
| --- | --- | --- |
| 强停 | stop | Runs `adb shell am force-stop <package>` to stop the app on a connected device/emulator. The package includes flavor and build-type `applicationIdSuffix` (e.g. `com.example.app.free.debug`). |
| 构建安装启动 | run | Runs `:<module>:install<Variant>` and launches the main activity via `adb shell am start -W -n ...`. `<Variant>` is `<Flavor><BuildType>` (e.g. `FreeDebug`) when the project uses product flavors, otherwise `<BuildType>` (e.g. `Debug`). |
| 清理 | clean | Runs `:<module>:clean`. |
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
| `pwshPath` | PowerShell 7 路径（Windows） | `""` | **Windows only**: path to `pwsh.exe`; empty looks up `pwsh` in `PATH`. Linux/macOS use the system `sh` and ignore this setting. |

When fields are left empty, the script auto-detects them on each run from the current project, so the same configuration works out of the box for most Android projects. Values entered in the settings page are saved immediately and re-displayed when you reopen settings.

### Product flavors and `applicationIdSuffix`

- With product flavors (e.g. `free` / `paid`), install tasks are variant-specific: `installFreeDebug` instead of `installDebug`. Set the `flavor` setting to choose which one to install; `仅构建` without a flavor keeps using the aggregate task `assembleDebug`.
- `applicationIdSuffix` on build types and flavors is applied when detecting the package name, so projects that append `.debug`, `.free`, etc. launch and force-stop the correct package.
- If auto-detection cannot decide (multiple flavors that change the package, with `flavor` empty), the script stops with a clear message instead of acting on the wrong package.

## Requirements and external tools

- Supported platforms: Windows, macOS and Linux (listed explicitly in the top-level `platforms`); Winc `>= 0.4.0`.
- **Automatic platform detection and adaptation** (Winc's recommended manifest form):
  - Each command is declared once, with `command` and `args` written as per-platform value objects: `default` selects `sh` + `scripts/android-build.sh`, and `windows` overrides it with `pwsh.exe` + `scripts/android-build.ps1`. Winc determines the host platform and picks the matching value; `default` covers macOS, Linux and any platform without its own key.
  - Host determination follows Winc's rules: the local machine for local projects, Linux for WSL projects, and the remote host for remote projects. This plugin's commands reference `${plugin:dir}`, so they only run on the machine running Winc.
  - Every command passes Winc's detected host platform to the script as the environment variable `ANDROID_BAR_HOST_OS: "${host:os}"`. Scripts prefer that value; when run manually outside Winc, the PowerShell script falls back to the built-in `$IsWindows` / `$IsMacOS` / `$IsLinux` automatic variables and the `sh` script falls back to POSIX `uname -s` (`Darwin` → `macos`, `Linux` → `linux`). When neither can identify the platform, it is reported as `unknown` and no OS-specific directories are guessed.
  - Behavior adapted to the result: `windows` uses `gradlew.bat` and `adb.exe`; `macos` / `linux` use `sh ./gradlew` and `adb`. Default SDK locations for `adb` are only added for an identified platform: `~/Library/Android/sdk` on macOS and `~/Android/Sdk` / `~/Android/sdk` on Linux; for `unknown` no default directory is added and the generic lookup below is used. Each run prints `平台：<value>` so the detected platform can be verified.
- Platform-specific runner scripts with identical behavior:
  - **Windows**: requires PowerShell 7 (`pwsh.exe` in `PATH`) and runs `scripts/android-build.ps1`. When it is missing, the plugin page and the pre-run notice point to the install page; you can also set `pwshPath` to the `pwsh.exe` location.
  - **macOS / Linux**: **no PowerShell needed** — runs `scripts/android-build.sh`, a POSIX shell + `awk` script that uses only the tools shipped with the system.
  - **Python is not required** on any platform.
- A Java JDK and Android SDK configured for your project; the project root must contain the Gradle wrapper (`gradlew.bat` on Windows, `gradlew` on macOS/Linux). On macOS/Linux the wrapper is started with `sh ./gradlew`, so a missing executable bit (e.g. after extracting a zip or cloning with `core.filemode=false`) does not break it.
- `adb` (Android SDK Platform-Tools): looked up in `PATH`, then `ANDROID_HOME/platform-tools`, `ANDROID_SDK_ROOT/platform-tools`, default SDK folders (added according to the detected platform described above), or `sdk.dir` from `local.properties`. `adb` and build/install tasks only run when the corresponding action button is clicked.

## Permissions and data behavior

- Minimal declared permissions: `{"kind": "process", "command": "sh", "args": ["${plugin:dir}/scripts/android-build.sh"]}` (only allows starting the plugin's own shell script) and `{"kind": "process", "command": "pwsh", "args": ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "${plugin:dir}/scripts/android-build.ps1"]}` (only allows starting the plugin's own PowerShell script with those exact leading arguments; `pwsh` covers `pwsh.exe` on Windows); no blanket `process`. At runtime Windows only starts `pwsh.exe`, macOS/Linux only starts `sh <plugin folder>/scripts/android-build.sh`; `gradlew.bat`/`gradlew` and `adb` run as its child processes.
- **First install / permission change prompt**: Winc holds newly declared or changed permissions as *pending* and shows a yellow permission notice. Until you approve it, Winc skips registering the plugin's commands, so the execution buttons cannot run yet and Settings → Plugins may list button-target warnings for them (this is Winc's normal permission mechanism, not a plugin fault). To grant it:
  1. Click **Allow (允许)** on the yellow permission notification, **or**
  2. Open **Settings → Plugins → Android Build Bar (Android 构建调试栏)** and turn on the `pwsh ... android-build.ps1` and `sh .../scripts/android-build.sh` process permission toggles.
- After granting once, all execution buttons work immediately and no prompt appears again on restart. The **配置** button uses Winc's built-in `settings` action and needs no process permission.
- The script reads local project files (`settings.gradle*`, module `build.gradle*`, `AndroidManifest.xml`, `gradle/*.versions.toml`, `local.properties`) to detect module, flavor, package, and activity names, and invokes the project's Gradle wrapper and `adb` locally.
- The plugin itself makes **no network requests and uploads no data**. Winc stores plugin settings locally in its own settings/state files. Note that the Gradle wrapper and `adb` themselves may access the network (e.g. Gradle dependency downloads) or communicate with your connected device as normal.
