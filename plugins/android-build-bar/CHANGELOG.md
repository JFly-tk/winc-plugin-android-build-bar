# Changelog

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
