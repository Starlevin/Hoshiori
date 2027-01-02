# 星栞 Hoshiori

Android 游戏签到工具，本地保存账号和记录，支持原神、星穹铁道、绝区零、崩坏3、明日方舟、终末地、异环、鸣潮和战双帕弥什。

主分支已切换为 Flutter（`1.0.1`），旧版 Kotlin 代码保留在 `legacy/kotlin-main` 分支。

## 主要功能

- 多账号、多角色本地签到，支持每日定时任务
- 悬浮液态玻璃底栏（基于 `prism_ui`），默认浅灰白/深黑中性外观，可切换主题色
- 角色 Box 页面，可同步角色信息并导出文本 / JSON，或按需打开局域网只读访问（默认关闭，带随机口令）

## 构建

需要 Flutter 3.50+、JDK 17 和 Android SDK 36：

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub
```

安装包统一发 Release 版本。如需覆盖安装旧正式版保留数据，请在 `android/key.properties` 中配置原签名证书，或在仓库 Secrets 中设置 `ANDROID_KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`。

## 协议

自有代码为 MIT，依赖的 [`chen08209/prism_ui`](https://github.com/chen08209/prism_ui) 为 GPL-3.0，完整说明见 `THIRD_PARTY_NOTICES.md` 和 `licenses/prism_ui-LICENSE.txt`。
