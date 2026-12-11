# CLAUDE.md

轻量原生 macOS 菜单栏工具：Codex 周额度、ChatGPT / Google 连通性、快捷启动与低打扰提醒。开始任何修改前，先读[产品定位与路线图](PRODUCT.md)、[验证记录](VALIDATION.md)和[README](README.md)。

## 关键事实

- Swift + AppKit，无第三方依赖。源码 `Sources/main.swift`、`Sources/Localization.swift`；资源 `Resources/`。
- 构建仅限 macOS 14+：`bash build.sh`，产物 `build/AI Dock.app`，随后运行 `'build/AI Dock.app/Contents/MacOS/CodexCompanion' --self-test`。Linux 沙盒无法编译 Swift/AppKit——改动的编译、自测和界面验收必须由博扬在本机或 CI 完成。
- CI：`.github/workflows/ci.yml` 在每次 push / PR 上执行同样的构建与自测（`macos-26`）。
- 版本号与 build 号写在 `build.sh` 里生成 Info.plist 的段落（当前 `1.0.0-rc.14` / build 35）；递增发布候选时同步更新 README 和 `RELEASE_NOTES.md`。
- 额度读取依赖 `/Applications/ChatGPT.app` 内置的 Codex CLI（`app-server --stdio`、`account/rateLimits/read`）；应用不直接读取认证文件，也不索取凭据。
- 连通性每 30 秒独立探测：`chatgpt.com/cdn-cgi/trace`（HTTPS 200）与 `google.com/generate_204`（HTTPS 204）；异常只更新图标和面板，不弹模态警告。
- 仓库位于同步目录（iCloud / 文件提供者管理）时 `codesign` 会偶发失败。`build.sh` 在 `TMPDIR` 副本上签名后拷回，不要改回原地签名。

## 约定

- 行为变更要同时更新 `README.md`、`PRODUCT.md`、`VALIDATION.md`，涉及版本时更新 `RELEASE_NOTES.md`——这是仓库已有的习惯。
- 不改变用户的网络、代理设置、账号或登录状态；不默认开机启动；不新增缺少验证依据的多 AI / 多账号功能。
- 保持本地 ad-hoc 签名，不做公开分发签名或公证。
- 改动走独立分支和 PR，不直接推 `main`。PR 中注明哪些行为只能在博扬的 Mac 上实机验证。
