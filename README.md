# x downloader

一个粘贴链接就能下载社交媒体媒体文件的桌面小工具。把 X / Instagram / Threads / Reddit / YouTube 的帖子链接丢进窗口，视频、图片、GIF 自动按站点分文件夹存好 —— 不用记命令，不用手动选画质。

底层是 [yt-dlp](https://github.com/yt-dlp/yt-dlp)（Threads 走 [threads-dlp](https://github.com/nanaelie/threads-dlp)），外面套了一层 Tkinter GUI 和一层 PowerShell 调度脚本。

## 界面预览

**Liquid Glass 版**（推荐）—— 靛蓝紫玻璃风格，站点徽章自动点亮，进度显示速度 / ETA：

![Liquid Glass 版界面](docs/screenshots/gui-liquid-glass.png)

**经典版** —— 深色主题，标准 Tkinter 控件，界面更朴素：

![经典版界面](docs/screenshots/gui-classic.png)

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
| 配置 | 同款 `config.json`，留空自动探测 | `config.json`，留空自动探测 |
| 可移植性 | 用 `%~dp0`，整个文件夹可搬家 | 用 `%~dp0`，整个文件夹可搬家 |
| 进度 | 百分比 + 脉冲进度条 | 文件大小 / 速度 / ETA + 取消下载 |
| 图片帖兜底 | — | gallery-dl / 自带 `threads_img.py` |
| GIF 转换 | — | 自动生成真 `.gif`，参数可调 |
| 适合 | 想要最简实现 / 自己改 | 日常使用（推荐） |

两版的配置格式完全一致，都读各自目录下的 `config.json`。**日常用 `xdl-liquid-glass/`。** 它是 `xdl/` 的功能超集，只是界面换成预渲染风格：没有 WebView2 和 GPU 进程，只有一个 pythonw 进程，空闲时 CPU 几乎为零。

> `xdl/` 的 Tkinter 界面是标准控件，代码更易读改；`xdl-liquid-glass/` 把界面预渲染成贴图，视觉更精致但窗口尺寸固定。功能差异见上表。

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

两个版本各自目录下都有一份 `config.json`（格式相同），改完重启 GUI 生效；留空的项会自动探测。仓库里放的是**通用示例配置**，按下面说明改成你自己的即可。

```json
{
  "root": "",
  "browser": "chrome",
  "browserProfile": "",
  "threadsDlp": "",
  "galleryDlp": "",
  "proxyCandidates": [],
  "xGif": "both",
  "gifMaxSeconds": 20,
  "gifMaxWidth": 640,
  "gifFps": 15
}
```

| 字段 | 说明 |
|---|---|
| `root` | 下载根目录，子文件夹按站点自动建（X / instagram / threads / reddit / youtube）。**留空 = 系统的「下载」文件夹**（如 `C:\Users\你\Downloads\X-Media`）；也可填绝对路径如 `D:\媒体\社媒` |
| `browser` | 取 cookie 的浏览器：`chrome` / `edge` / `firefox` / `brave` 等。Zen 浏览器基于 Firefox，用 Zen 就填 `firefox` |
| `browserProfile` | 浏览器 profile 路径；一般留空自动探测；装了多个浏览器时可显式指定你登录的那个 |
| `threadsDlp` | threads-dlp.exe 路径；留空自动从 PATH / Python Scripts 找 |
| `galleryDlp` | gallery-dl.exe 路径；留空自动探测 |
| `proxyCandidates` | 代理候选，按顺序选第一个能真正出网的。**海外用户留空 = 直连**；国内用户填你代理软件的实际端口，如 `"http://127.0.0.1:7890"` |
| `xGif` | X 的 GIF 处理：`both`（MP4 + .gif 并存）/ `gif`（只要 .gif）/ `mp4`（不转换） |
| `gifMaxSeconds` | 多短的无声 MP4 算 GIF，默认 20 秒 |
| `gifMaxWidth` / `gifFps` | 转出 .gif 的最大宽度 / 帧率，默认 640 / 15 |

国内用户一份典型的 `proxyCandidates` 写法（按你实际开启的代理端口选）：

```json
"proxyCandidates": [
  "http://127.0.0.1:7890",
  "http://127.0.0.1:10808",
  "http://127.0.0.1:2080"
]
```

两个版本的 `config.json` 字段完全相同，改哪个目录就影响哪个版本。不需要的字段保持空字符串即可。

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
