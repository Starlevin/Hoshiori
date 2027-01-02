#!/usr/bin/env python3
"""Hoshiori 硬门禁检查（仅 Python 标准库，可直接运行）。"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

ICON_FOREGROUND = (
    ROOT / "android/app/src/main/res/drawable-nodpi/hoshiori_icon_v080_foreground.png"
)
ICON_DENSITIES = ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"]
WORKFLOW = ROOT / ".github/workflows/flutter-android.yml"
MAIN_DART = ROOT / "lib/main.dart"
SCREENS_DART = ROOT / "lib/ui/screens.dart"

BANNED_COPY = [
    "AI 助手导出（已脱敏）",
    "局域网只读 HTTP / MCP 服务",
    "本机执行 ·",
]
FORBIDDEN_PATTERNS = [
    re.compile(r"\.jks$", re.IGNORECASE),
    re.compile(r"\.keystore$", re.IGNORECASE),
    re.compile(r"(^|/)key\.properties$", re.IGNORECASE),
    re.compile(r"(^|/)\.env(\.|$)", re.IGNORECASE),
]


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def check_icons() -> list[str]:
    errs: list[str] = []
    if not ICON_FOREGROUND.is_file():
        errs.append(f"缺少正式前景图：{ICON_FOREGROUND.relative_to(ROOT)}")
    elif ICON_FOREGROUND.stat().st_size <= 0:
        errs.append("正式前景图大小为 0")
    for d in ICON_DENSITIES:
        icon = ROOT / f"android/app/src/main/res/mipmap-{d}/ic_launcher.png"
        if not icon.is_file():
            errs.append(f"缺少 {icon.relative_to(ROOT)}")
            continue
        size = icon.stat().st_size
        if size <= 1000:
            errs.append(f"{icon.relative_to(ROOT)} 仅 {size} 字节（要求 >1000）")
    return errs


def check_workflow() -> list[str]:
    errs: list[str] = []
    if not WORKFLOW.is_file():
        return [f"缺少 {WORKFLOW.relative_to(ROOT)}"]
    text = read_text(WORKFLOW)
    if "--release" not in text:
        errs.append("工作流未使用 --release")
    if re.search(r"flutter\s+build[^\n]*--debug", text):
        errs.append("工作流出现 flutter build --debug")
    if "app-release.apk" not in text:
        errs.append("工作流未上传/校验 app-release.apk")
    return errs


def check_default_theme() -> list[str]:
    errs: list[str] = []
    if not MAIN_DART.is_file():
        return [f"缺少 {MAIN_DART.relative_to(ROOT)}"]
    text = read_text(MAIN_DART)
    if not re.search(r"colorStyle\s*=\s*'neutral'", text):
        errs.append("lib/main.dart 默认 colorStyle 不是 'neutral'")
    if re.search(r"defaultSeedColor\s*=\s*0xFF5B8DEF", text, re.IGNORECASE):
        errs.append("lib/main.dart 默认 seedColor 仍是旧蓝色 0xFF5B8DEF")
    return errs


def check_git_files() -> list[str]:
    errs: list[str] = []
    try:
        result = subprocess.run(
            ["git", "ls-files"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        return [f"无法执行 git ls-files：{exc}"]
    for line in result.stdout.splitlines():
        path = line.strip()
        if path and any(p.search(path) for p in FORBIDDEN_PATTERNS):
            errs.append(f"仓库跟踪了敏感/禁止文件：{path}")
    return errs


def check_ai_copy() -> list[str]:
    errs: list[str] = []
    if not SCREENS_DART.is_file():
        return [f"缺少 {SCREENS_DART.relative_to(ROOT)}"]
    text = read_text(SCREENS_DART)
    for phrase in BANNED_COPY:
        if phrase in text:
            errs.append(f"lib/ui/screens.dart 含 AI 腔文案：{phrase}")
    return errs


CHECKS = [
    ("正式图标与各密度 launcher 图标", check_icons),
    ("CI 仅构建 Release（无 --debug）", check_workflow),
    ("默认中性主题、无旧蓝色 seed", check_default_theme),
    ("git 跟踪文件无私钥/keystore/key.properties/.env", check_git_files),
    ("界面文案无 AI 腔", check_ai_copy),
]


def main() -> int:
    failed = 0
    print("== Hoshiori 硬门禁检查 ==")
    for name, fn in CHECKS:
        errs = fn()
        if errs:
            failed += 1
            print(f"[FAIL] {name}")
            for e in errs:
                print(f"       - {e}")
        else:
            print(f"[PASS] {name}")
    total = len(CHECKS)
    print(f"-- 汇总：{total - failed}/{total} 通过，{failed} 项失败 --")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
