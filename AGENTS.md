# Hoshiori 工作区规范（精简版）

> 能脚本查的别靠嘴说：改完先跑 `python scripts/check.py`，看 PASS/FAIL。

## 目标与目录职责
- `lib/`：Flutter 源码（入口 `lib/main.dart`，界面 `lib/ui/`，核心逻辑 `lib/core/`）。
- `android/`：Android 壳与资源，正式图标在 `android/app/src/main/res/drawable-nodpi/`。
- `test/`：单元/流程测试；`licenses/`：第三方许可原文。
- `.github/workflows/flutter-android.yml`：CI 只构建 Release APK。
- `scripts/check.py`：硬门禁检查脚本（仅标准库）。

## 硬门禁命令（交付前必过）
```bash
flutter analyze
flutter test
python scripts/check.py
```

## 红线（Anti-Job）
- 未经用户实测验收通过，严禁发布正式 GitHub Release 或覆盖 Latest。
- 严禁发布 Debug APK；发行包统一 `flutter build apk --release`（AOT）。
- 严禁回归默认蓝色背景（默认中性灰白/深黑，`colorStyle = 'neutral'`），严禁丢掉正式图标。
- 严禁提交私钥 / keystore / `key.properties` / `.env` / 真实账号凭据。
- 界面与 GitHub 文案保持简洁人话，不写 AI 腔长篇废话。
- 不删源码/配置/文档；临时垃圾只清构建产物，不动标准目录结构。
