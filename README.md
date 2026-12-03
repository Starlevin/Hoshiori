# Hoshiori 星栞 · Flutter 重构

这是 Android 应用 Hoshiori 的 Flutter 版本。原生 Kotlin 版本保留在 `main`。本分支包名 `com.glasssign.app`，版本 `0.9.2+24`。

## 本地构建

需要 Flutter 3.24.5、JDK 17 和 Android SDK（API 33／34）。Gradle Wrapper 会下载并校验 Gradle 8.3。设置好 Android SDK 后，Flutter 会在本机生成 `android/local.properties`，不要提交该文件。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub
```

APK 路径：`build/app/outputs/flutter-apk/app-debug.apk`。调试包使用调试签名；签名不同的同包名版本不能覆盖安装。

推送到 `flutter-refactor` 后，GitHub Actions 会执行分析、测试和 debug 构建，生成 `hoshiori-flutter-debug-apk`。CI 输出全部分析诊断，只有 error 阻止继续构建。

## 正式发布前

后续主线用 Flutter；在正式版通过验收前，`main` 保留 Kotlin 原版。当前 Flutter 调试包只提供手动签到，后台计划及已有账号的续授权尚未开放。自动化测试不替代手机上的实际登录、授权、签到与删除流程验收，也不替代浅色、深色、纯黑和大字号下的玻璃效果检查。

正式包须使用已验证的发布签名；若要覆盖同包名的 Kotlin 版本，先用旧 APK 验证证书一致，并完成从旧版升级时的本地数据迁移检查。不要用调试签名包当正式版。
