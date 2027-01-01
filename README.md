# Hoshiori 星栞 · Flutter 1.0.0

Android 多平台游戏签到与角色 Box 助手（Flutter 主线）。包名 `com.glasssign.app`，当前版本 **`1.0.0+28`**。

> 历史原生 Kotlin Compose 版本保留在归档分支/标签（如 `v0.8.0`）。

## 主要特性

- **FlClash 同款 `prism_ui` 液态玻璃**：接入 [`chen08209/prism_ui`](https://github.com/chen08209/prism_ui)（`LiquidGlassScope` / `LiquidGlassHost` / `LiquidGlass` / `NavigationDock`），支持标准与增强两档实时折射、果冻弹性拖拽透镜，并在「简洁」、深色纯黑、高对比或不支持着色器的设备上自动回退为实底。
- **角色 Box 同步与 AI 助手读取**：
  - 新增「Box」页，支持调用官方只读接口整理脱敏角色清单（如明日方舟干员详情、原神角色列表、鸣潮/战双/终末地/异环角色概要）与今日签到状态；
  - 导出为本地 `hoshiori_box.md` / `hoshiori_box.json`，支持一键复制 Markdown 摘要或完整 JSON 给 AI 助手；
  - 内置默认关闭的**只读局域网 HTTP / MCP 服务**（启动时生成随机 16 位访问口令，支持 `/box.md`、`/box.json` 和 `POST /mcp` 的 `get_hoshiori_box` 工具）。
  - 经 `BoxSanitizer` 递归清洗，绝不包含任何 Cookie、Token、密钥、密码或设备指纹。
- **多平台签到与可靠性修复**：
  - 支持原神、崩坏：星穹铁道、绝区零、崩坏3、明日方舟、终末地、异环、鸣潮、战双帕弥什；
  - 修复森空岛缺失 `/auth/refresh` 刷新短期 `signToken` 导致的跨天失效问题，兼容旧版 JSON 格式 `dId`，补上明日方舟签到前只读日历预检查；
  - 修复米游社与塔吉多签到后复核异常可能引发重复提交的问题，遵循 `0.8.0` 契约将业务码 `402` 归为协议异常；
  - 签到执行前自动调用 `recoverInterrupted()` 恢复被系统强杀的 `running` 任务，防止永久跳过；
  - 接入 `SignScheduler`（WorkManager）每日自动签到开关与时间选择器，以及账号页「重新登录 / 验证授权 / 单账号签到 / 暂停恢复」和记录页近 90 天历史汇总。

## 本地构建

需要 **Flutter 3.50.1+**（已用 3.50.4 验证）、Dart 3.14+、JDK 17 和 Android SDK（API 36，Build Tools 36.0.0，NDK 28.2.13676358）：

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub
```

> 发布提醒：统一构建并分发 AOT 优化的 **Release APK**（不要发布卡顿的 Debug 包）。如需同包名覆盖安装既有正式版 APK，请在 `android/key.properties` 中配置**原发布签名证书**（或在 GitHub Actions 配置 `ANDROID_KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`）；未提供时默认回退为调试密钥签署的 Release AOT 包。

## 许可证

- Hoshiori 自有代码沿用 [MIT](LICENSE) 许可证；
- 本分支直接集成了 [`chen08209/prism_ui`](https://github.com/chen08209/prism_ui)（**GPL-3.0**），完整许可证副本见 [licenses/prism_ui-LICENSE.txt](licenses/prism_ui-LICENSE.txt) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。按 GPL-3.0 要求，基于该依赖组合分发的产物应遵循 GPL-3.0 条款并提供对应源代码。
