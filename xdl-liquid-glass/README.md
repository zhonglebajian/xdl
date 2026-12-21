# x downloader · Liquid Glass 版

粘贴链接即自动下载 X / Instagram / Threads / Reddit / YouTube 的小工具。
界面是靛蓝紫扁平风格（近黑靛蓝底 + 发丝边框卡片 + 单一靛蓝强调色，预渲染成图），
下载后端仍是原来的 `x.ps1`（yt-dlp + threads-dlp），用法不变。
零依赖 Tkinter 实现：只有一个 pythonw 进程，没有 WebView2 的一串子进程
（含 GPU 进程），内存几十 MB 量级，空闲不跑动画、CPU 基本为零。

## 安装（覆盖旧版）

1. 先把旧的 `D:\Applications\xdl\xgui.pyw` 改名备份（比如 `xgui-old.pyw.bak`），
   不满意随时换回来。
2. 把本文件夹里的文件全部复制到 `D:\Applications\xdl\`，覆盖同名文件。
3. 双击 `xgui.cmd` 即可，不需要装任何东西（Python 自带 Tkinter）。
   之前为 WebView 版装过的 pywebview 可以不管它，也可以
   `python -m pip uninstall pywebview` 卸掉。

命令行用法不变：`x <url>` / `x`（读剪贴板）/ `x -f <url>` / `x -audio <url>`，
新增 `x -gif <url>` 强制把下载转成真 .gif（只留 .gif）。

gallery-dl（X/IG/Reddit 纯图片帖兜底）不用手动装：第一次碰到图片帖时
脚本会走代理自动装一次，之后直接用。Threads 图片帖走自带的
`threads_img.py`（纯标准库，零新依赖），覆盖时别漏了这个文件。

ffmpeg（音视频合并 + GIF 转换）也不用手动装：脚本先在 PATH、scoop、
chocolatey 和 winget 的安装目录里深层查找（GUI 进程的 PATH 可能是旧的，
找不到不等于没装）；确实没装时自动用 winget 装一次（走代理，失败不
反复重试，想再试删掉脚本旁的 `.ffmpeg-install-attempted`）。不想自动
装就在 config.json 里写 `"autoInstallFfmpeg": false`。下载后若仍留下
成对的 `.f编号` 分离文件，脚本会自动合并，下次运行也会补合并旧文件。

## 配置 config.json

所有路径都挪到 `config.json`，改完重启 GUI 生效；留空 = 自动探测。

| 字段 | 说明 |
|---|---|
| `root` | 下载根目录（默认 `Z:\图片`，子文件夹按站点自动建） |
| `browser` | 取 cookie 的浏览器，Zen 用 `firefox` |
| `browserProfile` | 浏览器 profile 路径；留空自动找 Zen/Firefox 的 Default profile |
| `threadsDlp` | threads-dlp.exe 路径；留空自动从 PATH / Python Scripts 找 |
| `proxyCandidates` | 代理候选，按顺序选第一个能出网的 |
| `galleryDlp` | gallery-dl.exe 路径；留空自动探测 |
| `xGif` | X 的 GIF 处理：`both`（默认，MP4+.gif 都有）/ `gif`（只要 .gif）/ `mp4`（不转换） |
| `gifMaxSeconds` | 多短的无声 MP4 算 GIF（默认 20 秒） |
| `gifMaxWidth` / `gifFps` | 转出 .gif 的最大宽度 / 帧率（默认 640 / 15，调小文件更小） |

## 这版改了什么

界面
- 深海玻璃预渲染：深蓝绿背景、玻璃卡片、按钮/徽章的悬停按下状态
  全部离线渲染成图嵌进 `xgui.pyw`，Tkinter 只负责贴图和画进度条。
  没有 WebView2 依赖和 GPU 进程，占用回到小工具该有的水平。
- 站点徽章：粘贴/输入时自动点亮对应站点（X/IG/Threads/Reddit/YouTube）。
- 进度显示补上文件大小、速度、ETA；新增「取消下载」按钮
  （连 yt-dlp 子进程一起杀，不再残留）。
- 日志可收起（窗口随之变矮）、自动限长防卡顿；
  Win11 深色标题栏 + 圆角与界面统一。

脚本优化
- 修 bug：`x.ps1` 有失败项时退出码仍是 0，GUI 会误报「完成」→ 现在返回 1。
- 去硬编码：`C:\Users\Kelvi\...`、pythonw 绝对路径全删，
  profile / threads-dlp 自动探测，启动脚本用 `%~dp0`，整个文件夹可搬家。
- 代理探测只对开着的端口做上游连通检查，死端口不再白等 5 秒。
- yt-dlp 增加 `--newline`（进度解析更稳）、`--windows-filenames` +
  标题截断 180（防非法字符/路径过长）、重试 5 次、分片并发 4（提速）。
- 站点识别锚定域名，`evilx.com` 这类不会再误判成 X；
  剪贴板链接尾部的标点会自动去掉。
- 「打开文件」的新文件检测改为递归两层，工具建子目录也能找到。
- 纯图片帖兜底：X/Instagram/Reddit 链接 yt-dlp 失败时自动改用
  gallery-dl 重试（首次自动安装），图片进同一站点文件夹；Threads
  纯图片帖由自带 `threads_img.py` 兜底，轮播多图全下（图文混合帖
  下到视频即算成功，不补图片，避免重复）。
- X 的 GIF：X 把 GIF 存成无声 MP4，下载后自动识别（无声+短时长）并用
  ffmpeg 调色板转换额外生成真 .gif，默认与 MP4 并存；带声音或长视频不误转。

## 已知取舍

- 玻璃是预渲染贴图，不是实时模糊：窗口固定 680×620 不能拉伸，
  也不支持把链接拖进窗口（Tkinter 拖放需要第三方库）。
  换来的是零依赖和低占用。
- 纯图片帖靠 gallery-dl / threads_img.py 兜底（见上）；图文混合帖只下视频不补图。Threads 图片只支持公开帖（和 threads-dlp 一样不带 cookie）。
- .gif 体积通常是 MP4 的几倍，介意的话把 `xGif` 改成 `mp4`，
  或调小 `gifMaxWidth`/`gifFps`。
