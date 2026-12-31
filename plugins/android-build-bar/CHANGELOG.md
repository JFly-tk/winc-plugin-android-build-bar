# Changelog

## 0.0.1

Initial release of `jfly-tk.android-build-bar` (Windows, Winc >= 0.4.0).

- Pure declarative plugin (`type: declarative`) with native `contributes.settings` for build type, module name, package name, and launch activity.
- Four toolbar buttons (`强停`, `构建安装启动`, `清理`, `配置`), visible only when `gradlew.bat` exists in the project root.
- Zero input popups on action buttons; live streaming output in Winc's integrated terminal, with auto-save before build/clean/install.
- Automatic detection of Gradle module, applicationId/package, and launcher Activity when settings are left empty; `adb` lookup via PATH, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, or `local.properties`.
- Requires only `pwsh.exe` (PowerShell 7) and declares scoped `process` permission for `pwsh.exe`.
