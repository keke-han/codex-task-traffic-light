# Codex Island 2.0 · Codex 任务红绿灯

> **仅支持 macOS · macOS ONLY**
>
> **不支持 Windows 或 Linux。** 预编译包面向 Apple Silicon（M 系列），最低系统目标 macOS 13。刘海显示需要带刘海的 MacBook。无刘海屏使用菜单栏或桌面模式，尚未实机验证。

[下载 v2.0.0](https://github.com/keke-han/codex-task-traffic-light/releases/tag/v2.0.0) · [旧版说明](README-v1.md) · [MIT](LICENSE)

为本地 Codex 会话提供状态提示。自动模式下，桌面空闲时显示可拖动的立体红绿灯，有普通应用窗口时收回到刘海。点击菜单栏圆点可切换自动、灵动岛、菜单栏、桌面模式，调整音量或试听。桌面灯的关闭键切回灵动岛，退出请使用菜单栏。

| 颜色 | 含义 |
| --- | --- |
| 红 | 有任务进行中。长时间思考不会仅因超时而变绿。 |
| 黄 | 检测到等待回答的工具请求或已接入的权限请求，优先于红灯。 |
| 绿 | 收到本轮结束事件且没有其他已知活动任务，约 5 秒后收起。不表示代码或测试一定成功。 |

## 安装与升级

1. 需要本机 Codex 在 `~/.codex/sessions` 写入兼容的 rollout 日志，以及可用的 `/usr/bin/python3`。可运行 `/usr/bin/python3 --version` 检查，缺少时通过 `xcode-select --install` 安装 Apple 命令行工具。
2. 若用过本仓库 v1 的自动启动，先检查并运行旧版的 `uninstall-autostart.command`，退出旧灯；不要再运行 v1 的安装脚本。已有 v2 请先从菜单栏退出。
3. 从 Release 下载 arm64 ZIP，对照发布页 SHA-256，解压后将 Codex Island.app 拖到「应用程序」并打开。仅有本地临时签名，未经 Apple 公证；如被拦截可选择从源码构建，不要关闭系统安全保护。
4. 登录启动可在「系统设置 → 通用 → 登录项」添加应用。工具不会自动修改登录项。卸载时移除登录项、退出并移除应用；自行配置的 hook 也需单独移除。

## 语音和隐私

- 默认使用系统语音。可自行将有权使用的两段音频放在 `~/Library/Application Support/CodexIsland/Voices/`，命名为 `C-waiting.mp3` 和 `C-done.mp3`，重启后选择 C。音乐模式可读取 `~/.codex/traffic-light-sounds/done.mp3`。发布包不含个人音频。
- 本地 Python 子进程读取会话日志（可能含聊天内容），向界面传递任务编号、状态和时间，不上传聊天记录。不依赖屏幕截图；自动模式依据本机窗口列表判断，部分浮窗或多显示器布局可能误判。
- 普通文本提问不一定亮黄灯。独立安装可识别支持的结构化问题；权限弹窗需要额外接入 `codex-light-hook`，该脚本兼容旧版，可能写入旧版状态和事件日志，不会自动安装。日志格式变化、应用重启或丢失事件都可能影响显示。

## 从源码构建

安装 Xcode 命令行工具，在仓库目录执行：

```sh
/usr/bin/python3 -B -m unittest discover
zsh build-island.command
```

应用及 ZIP 输出至 `dist/`。旧版的 `build.command` 和桌面快捷脚本不适用于 v2。

独立维护的衍生项目，基于 [st44464322/codex-honglvdeng-traffic-light](https://github.com/st44464322/codex-honglvdeng-traffic-light)，保留原作者 MIT 版权声明。非 OpenAI 官方产品。
