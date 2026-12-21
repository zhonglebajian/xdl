# x downloader

一个粘贴链接就能下载社交媒体媒体文件的桌面小工具。把 X / Instagram / Threads / Reddit / YouTube 的帖子链接丢进窗口，视频、图片、GIF 自动按站点分文件夹存好 —— 不用记命令，不用手动选画质。

底层是 [yt-dlp](https://github.com/yt-dlp/yt-dlp)（Threads 走 [threads-dlp](https://github.com/nanaelie/threads-dlp)），外面套了一层 Tkinter GUI 和一层 PowerShell 调度脚本。

## 支持站点

| 站点 | 视频 | 图片帖 | 列画质 `-f` | 提音频 `-audio` |
|---|:---:|:---:|:---:|:---:|
| X / Twitter | ✅ | ✅ | ✅ | ✅ |
| Instagram | ✅ | ✅ | ✅ | ✅ |
| Threads | ✅ | ✅ | — | — |
| Reddit | ✅ | ✅ | ✅ | ✅ |
| YouTube | ✅ | — | ✅ | ✅ |

> X 上的 GIF 实际是无声 MP4，工具会自动识别短无声视频并额外转出真正的 `.gif`。

## 两个版本

仓库里放了两代界面，后端都是 `x.ps1`，下载行为一致：

| | `xdl/` | `xdl-liquid-glass/` |
|---|---|---|
| 界面 | 深色主题，标准 Tkinter 控件 | 靛蓝紫「玻璃」风格，离线预渲染贴图 |
| 配置 | 路径写死在脚本里（需自行修改） | 全部移到 `config.json`，留空自动探测 |
| 可移植性 | 启动脚本是绝对路径，绑定本机 | 用 `%~dp0`，整个文件夹可搬家 |
| 进度 | 百分比 + 脉冲进度条 | 文件大小 / 速度 / ETA + 取消下载 |
| 图片帖兜底 | — | gallery-dl / 自带 `threads_img.py` |
| GIF 转换 | — | 自动生成真 `.gif`，参数可调 |
| 适合 | 想看最简实现 / 自己改 | 日常使用（推荐） |

**日常用 `xdl-liquid-glass/`。** 它是 `xdl/` 的功能超集，只是界面换成预渲染风格：没有 WebView2 和 GPU 进程，只有一个 pythonw 进程，空闲时 CPU 几乎为零。

## 快速开始

1. 装好 Python 3（带 Tkinter）、yt-dlp、ffmpeg，详见 [依赖](#依赖)。
2. 进入 `xdl-liquid-glass/`，双击 `xgui.cmd` 打开窗口。
3. 粘贴帖子链接，回车 —— 自动开始下载。支持一次粘贴多个链接。
4. 下载完点「打开文件」直接用系统默认程序查看，或点「文件夹」去目录里挑。

窗口底部可以收起日志、查看进度；站点徽章会随输入自动点亮。

### 命令行

不开 GUI 也能用，两种版本通用（`x` 是 `x.cmd` 的简写）：

```powershell
x <url>              # 下载（自动识别站点）
x <url1> <url2>      # 批量下载
x                    # 读剪贴板里的链接
x -f <url>           # 列出可用画质
x -audio <url>       # 只提取音频，输出 mp3
x -gif <url>         # 强制转成真 .gif（仅 Liquid Glass 版）
```

## 配置

`xdl-liquid-glass/config.json` 是唯一需要改的地方，改完重启 GUI 生效；留空的项会自动探测。

```json
{
  "root": "Z:\\图片",
  "browser": "firefox",
  "browserProfile": "",
  "threadsDlp": "",
  "galleryDlp": "",
  "proxyCandidates": [
    "http://127.0.0.1:7890",
    "http://127.0.0.1:2080",
    "http://127.0.0.1:10808"
  ],
  "xGif": "both",
  "gifMaxSeconds": 20,
  "gifMaxWidth": 640,
  "gifFps": 15
}
```

| 字段 | 说明 |
|---|---|
| `root` | 下载根目录，子文件夹按站点自动建（X / instagram / threads / reddit / youtube） |
| `browser` | 取 cookie 的浏览器；Zen 浏览器基于 Firefox，填 `firefox` |
| `browserProfile` | 浏览器 profile 路径；留空自动找 Zen / Firefox 的 Default profile |
| `threadsDlp` | threads-dlp.exe 路径；留空自动从 PATH / Python Scripts 找 |
| `galleryDlp` | gallery-dl.exe 路径；留空自动探测 |
| `proxyCandidates` | 代理候选，按顺序选第一个能真正出网的 |
| `xGif` | X 的 GIF 处理：`both`（MP4 + .gif 并存）/ `gif`（只要 .gif）/ `mp4`（不转换） |
| `gifMaxSeconds` | 多短的无声 MP4 算 GIF，默认 20 秒 |
| `gifMaxWidth` / `gifFps` | 转出 .gif 的最大宽度 / 帧率，默认 640 / 15 |

`xdl/` 版本的这些值是直接写在 `x.ps1` 顶部的配置区里的，改法相同。

## 依赖

| 组件 | 用途 | 是否必需 |
|---|---|---|
| Python 3 + Tkinter | GUI | 必需（Tkinter 随 Python 自带） |
| yt-dlp | 下载引擎（X/IG/Reddit/YouTube） | 必需 |
| ffmpeg | 音视频合并、GIF 转换 | 必需（YouTube 高清需要） |
| deno | YouTube 的 JS 解密 | YouTube 必需 |
| threads-dlp | Threads 站点（yt-dlp 无对应 extractor） | Threads 必需 |
| gallery-dl | X/IG/Reddit 纯图片帖兜底 | 可选，首次遇到图片帖自动安装 |

Liquid Glass 版会主动找 ffmpeg / gallery-dl（PATH、scoop、choco、winget 目录都扫），确实没有时用 winget 装一次；不想让它自动装就在 `config.json` 里设 `"autoInstallFfmpeg": false`。

## 代理

脚本按 `proxyCandidates` 的顺序探测：先用 TCP 看端口是否监听，再用 `curl` 经代理请求一个轻量地址，返回 200/204 才算可用，取第一个通过的。这样「端口开着但节点没连上」不会被误选。全都不通时退回第一个仅监听的端口并给警告。日志首行会打印实际选中的代理。

**海外用户**：把 `proxyCandidates` 清空即可直连。

**cookie**：私密帖、年龄限制内容、高清画质需要登录态。工具从 `browser` 指定的浏览器读取 cookie，所以先用浏览器登录对应网站。Threads 是公开抓取，不需要登录。

## 已知取舍

- Liquid Glass 的「玻璃」是预渲染贴图，不是实时模糊；窗口固定 680×620 不能拉伸，也不支持把链接拖进窗口 —— 换来的是零依赖和低占用。
- 图文混合帖只下视频，不补图片（避免重复）。
- Threads 图片只支持公开帖。
- `.gif` 通常是 MP4 的几倍大，介意就把 `xGif` 设成 `mp4` 或调小 `gifMaxWidth` / `gifFps`。
- 代理是在**下载开始时**选定的，中途节点挂掉不会自动切换，重跑一次即可重新探测。
