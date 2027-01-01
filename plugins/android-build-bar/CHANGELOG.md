# Changelog

## 0.0.3

Cross-platform support: Windows, macOS and Linux.

- `platforms` lists `windows`, `macos` and `linux`. Each command is declared once using Winc's per-platform values: `command` is `{ "default": "sh", "windows": "pwsh.exe" }` and `args` is `{ "default": [android-build.sh…], "windows": [android-build.ps1…] }`. Winc detects the host platform and picks the matching value, with `default` covering macOS, Linux and platforms without their own key. On Windows the PowerShell script needs PowerShell 7 (`pwsh.exe`); macOS/Linux run the new `scripts/android-build.sh`, a POSIX shell + `awk` script that needs nothing beyond the system's built-in tools. **PowerShell is no longer required on macOS/Linux.**
- Commands and buttons appear when either `gradlew.bat` or `gradlew` exists in the project root.
- Every command passes Winc's detected host platform to the script as `ANDROID_BAR_HOST_OS: "${host:os}"`. Scripts prefer it; when run manually they fall back to `$IsWindows` / `$IsMacOS` / `$IsLinux` (PowerShell) or `uname -s` (POSIX `sh`). When the platform cannot be identified, it is reported as `unknown` and no OS-specific SDK directory is guessed — `PATH`, `ANDROID_HOME`, `ANDROID_SDK_ROOT` and `local.properties` still apply.
- Platform-dependent behavior: Windows uses `gradlew.bat` and `adb.exe`; macOS/Linux use `sh ./gradlew` and `adb`. On macOS/Linux the wrapper is started with `sh ./gradlew`, so a missing executable bit (e.g. after extracting a zip or cloning with `core.filemode=false`) does not break it. Default SDK locations are added only for an identified platform: `~/Library/Android/sdk` on macOS and `~/Android/Sdk` / `~/Android/sdk` on Linux.
- `permissions` lists `sh` restricted to `${plugin:dir}/scripts/android-build.sh` via `args`, and `pwsh` restricted to `-NoProfile -ExecutionPolicy Bypass -File ${plugin:dir}/scripts/android-build.ps1` via `args`; no blanket `process`.
- The manifest declares a `requires` entry with a per-platform fallback (`${setting:pwshPath}`, `{ "windows": "pwsh", "default": "sh" }`), matching `cmake-build-bar`: when PowerShell 7 is missing on Windows the plugin page and pre-run notice point to the install page, and the optional `pwshPath` setting accepts a custom `pwsh.exe` path. Linux / macOS only require the always-present `sh`.
- `scripts/android-build.sh` mirrors `scripts/android-build.ps1` feature-for-feature: module detection through version-catalog aliases, flavor and `applicationIdSuffix` handling, build/install/clean/force-stop actions and `-DryRun`.
- Build type values are case-normalized in the PowerShell script too (matching the sh script), so a lowercase `debug` from a manual run no longer produces invalid task names like `assembledebug` (Gradle task names are case-sensitive).
- The multi-flavor guidance now also covers the build action: building a multi-flavor project without a flavor setting fails fast with the available flavor list instead of an invalid `assembleDebug` task.

## 0.0.2

Fixes for the review follow-ups on 0.0.1:

- Module detection now understands version-catalog plugin aliases (`alias(libs.plugins.android.application)` resolved through `gradle/libs.versions.toml`), and falls back to modules declaring `applicationId` before ever picking the first included module. Fixes library modules being selected as the build target in multi-module projects using the modern Android Studio template.
- Package detection now applies `applicationIdSuffix` from the selected product flavor and build type (e.g. `com.example.app.free.debug`), so `adb shell am start` and `force-stop` target the actual installed package.
- Added the native `flavor` setting. Install/assemble tasks now use the real variant task names (e.g. `installFreeDebug`, `assembleFreeDebug`); builds with product flavors install correctly, and multi-flavor projects prompt for a flavor instead of failing on a non-existent `installDebug` task. Single-flavor projects are auto-selected; multi-dimension flavors use the concatenated name (e.g. `paidGlobal`).
- Build-type and product-flavor configuration blocks are parsed in both Kotlin DSL and Groovy DSL.

## 0.0.1

Initial release of `jfly-tk.android-build-bar` (Windows, Winc >= 0.4.0).

- Pure declarative plugin (`type: declarative`) with native `contributes.settings` for build type, module name, package name, and launch activity.
- Four toolbar buttons (`强停`, `构建安装启动`, `清理`, `配置`), visible only when `gradlew.bat` exists in the project root.
- Zero input popups on action buttons; live streaming output in Winc's integrated terminal, with auto-save before build/clean/install.
- Automatic detection of Gradle module, applicationId/package, and launcher Activity when settings are left empty; `adb` lookup via PATH, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, or `local.properties`.
- Requires only `pwsh.exe` (PowerShell 7) and declares scoped `process` permission for `pwsh.exe`.
