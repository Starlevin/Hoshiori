# Third-party references

This Flutter branch is the primary Hoshiori line (`1.0.0+28`).

## prism_ui (FlClash UI library)

This project integrates [chen08209/prism_ui](https://github.com/chen08209/prism_ui) (commit `e5ade9163d68d64f653ab2a76811056a7a569370`, version `0.2.0`) for its liquid glass rendering pipeline (`LiquidGlassScope`, `LiquidGlassHost`, `LiquidGlass`, `NavigationDock`, and `shaders/liquid_glass.frag`).

- License: **GNU General Public License v3.0 (GPL-3.0)**
- Full license text: `licenses/prism_ui-LICENSE.txt`
- Note: Combined distributions incorporating `prism_ui` must comply with GPL-3.0. Hoshiori's own source code remains under MIT where separable.

## NTE-Auto-Sign

Public account-login protocol compatibility was adapted with reference to [Candy-QAQ/NTE-Auto-Sign](https://github.com/Candy-QAQ/NTE-Auto-Sign/tree/38d77e1f7dc784f2baeb49c41cd4352deadf2b24), commit `38d77e1f7dc784f2baeb49c41cd4352deadf2b24`, MIT license, Copyright (c) 2023 xxyz30. The full upstream license is retained in `android/app/src/main/assets/NOTICE-NTE-Auto-Sign.txt` and packaged with the APK. No third-party device fingerprint, captcha solver or cloud execution code is included from that reference.

## FlClash

[chen08209/FlClash](https://github.com/chen08209/FlClash/tree/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7), GPL-3.0, was consulted for theme feature organization and liquid glass architecture.

## MiyoQian

The public [Marchen-orz/MiyoQian constants](https://github.com/Marchen-orz/MiyoQian/blob/master/miyouqian/constants.py) were consulted for the Honkai Impact 3 account game business identifier and check-in activity routes. Hoshiori's adapter implementation is its own; no captcha solving code was imported. Public service endpoints may change independently of this client.

## Runtime dependencies

Flutter SDK (BSD-3-Clause); Dio, Crypto, Path, Path Provider, Shared Preferences, Flutter Secure Storage, Sqflite, WorkManager, InAppWebView, Collection, Path Parsing, and AndroidX components retain their respective upstream licenses.
