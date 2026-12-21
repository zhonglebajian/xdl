#Requires -Version 5.1
<#
  x.ps1 - One-shot social media downloader
  Supports: X.com / Twitter, Instagram, Threads, Reddit, YouTube
  Usage:
    x <url>              download a post's media (auto-detects site)
    x <url1> <url2>      batch download
    x                    read URL(s) from clipboard
    x -f <url>           list available formats (yt-dlp sites)
    x -audio <url>       extract audio only as mp3 (yt-dlp sites)
    x -gif <url>         force-convert the download to a real .gif (X)

  Proxy: auto-selects the first working port among 7890 / 2080 / 10808.
  Paths come from config.json next to this script (all optional):
    root, browser, browserProfile, threadsDlp, galleryDlp, proxyCandidates,
    xGif ("both" | "mp4" | "gif"), gifMaxSeconds, gifMaxWidth, gifFps
  Browser profile and threads-dlp are auto-detected when not configured.
#>
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ---------- config ----------
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = @{}
$cfgPath = Join-Path $ScriptDir 'config.json'
if (Test-Path $cfgPath) {
    try {
        (Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties |
            ForEach-Object { if ($null -ne $_.Value -and $_.Value -ne '') { $cfg[$_.Name] = $_.Value } }
    } catch { Write-Host "Warning: config.json unreadable, using defaults" -ForegroundColor Yellow }
}

$BaseDir = if ($cfg.root) { $cfg.root } else { 'Z:\图片' }
$DirX       = Join-Path $BaseDir 'X'
$DirThreads = Join-Path $BaseDir 'threads'
$DirIG      = Join-Path $BaseDir 'instagram'
$DirReddit  = Join-Path $BaseDir 'reddit'
$DirYouTube = Join-Path $BaseDir 'youtube'
$Browser    = if ($cfg.browser) { $cfg.browser } else { 'firefox' }  # ZEN is Firefox-based
$ProxyCandidates = if ($cfg.proxyCandidates) { @($cfg.proxyCandidates) } else {
    @('http://127.0.0.1:7890', 'http://127.0.0.1:2080', 'http://127.0.0.1:10808')
}

# Browser profile: config wins; otherwise auto-find the Zen (then Firefox) profile.
$Profile = $cfg.browserProfile
if (-not $Profile -or -not (Test-Path $Profile)) {
    $Profile = $null
    foreach ($base in @("$env:APPDATA\zen\Profiles", "$env:APPDATA\Mozilla\Firefox\Profiles")) {
        $found = Get-ChildItem $base -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'Default' } | Select-Object -First 1
        if ($found) { $Profile = $found.FullName; break }
    }
}

# threads-dlp: config -> PATH -> Python Scripts folders.
$ThreadsDlp = $cfg.threadsDlp
if (-not $ThreadsDlp -or -not (Test-Path $ThreadsDlp)) {
    $ThreadsDlp = (Get-Command threads-dlp -ErrorAction SilentlyContinue).Source
}
if (-not $ThreadsDlp) {
    $ThreadsDlp = Get-ChildItem "$env:APPDATA\Python\Python*\Scripts\threads-dlp.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python*\Scripts\threads-dlp.exe" `
        -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}

# gallery-dl (optional): image-post fallback for X / Instagram / Reddit,
# where yt-dlp often finds no video and fails. Same lookup order.
$GalleryDlp = $cfg.galleryDlp
if (-not $GalleryDlp -or -not (Test-Path $GalleryDlp)) {
    $GalleryDlp = (Get-Command gallery-dl -ErrorAction SilentlyContinue).Source
}
if (-not $GalleryDlp) {
    $GalleryDlp = Get-ChildItem "$env:APPDATA\Python\Python*\Scripts\gallery-dl.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python*\Scripts\gallery-dl.exe" `
        -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}
# ----------------------------

# ---------- proxy auto-select ----------
function Test-PortOpen([string]$url) {
    $uri = [Uri]$url
    $client = New-Object Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($uri.Host, $uri.Port, $null, $null)
        return ($iar.AsyncWaitHandle.WaitOne(300) -and $client.Connected)
    } catch { return $false }
    finally { $client.Close() }
}

function Test-ProxyReachable([string]$url) {
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { return $true }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $code = [string](& curl.exe -s -o NUL -w '%{http_code}' --max-time 4 `
            --proxy $url 'https://www.gstatic.com/generate_204' 2>$null)
    } catch { return $false }
    finally { $ErrorActionPreference = $old }
    return ($code -match '^(200|204)$')
}

# Only spend the (slow) upstream check on ports that are actually open.
$openPorts = @($ProxyCandidates | Where-Object { Test-PortOpen $_ })
$ProxyUrl = $openPorts | Where-Object { Test-ProxyReachable $_ } | Select-Object -First 1
if (-not $ProxyUrl) { $ProxyUrl = $openPorts | Select-Object -First 1 }
if (-not $ProxyUrl) {
    $ProxyUrl = $ProxyCandidates[0]
    Write-Host 'Warning: no proxy port is open; using first candidate anyway' -ForegroundColor Yellow
}
Write-Host "Proxy: $ProxyUrl" -ForegroundColor DarkGray
# ---------------------------------------

# threads-dlp (Python requests) needs lowercase proxy env vars too
$env:HTTP_PROXY  = $ProxyUrl
$env:HTTPS_PROXY = $ProxyUrl
$env:http_proxy  = $ProxyUrl
$env:https_proxy = $ProxyUrl

$yt = (Get-Command yt-dlp -ErrorAction SilentlyContinue).Source
if (-not $yt) { Write-Error 'yt-dlp not found'; exit 1 }

$listFmt  = $Rest -contains '-f'
$audio    = $Rest -contains '-audio'
$forceGif = $Rest -contains '-gif'

# X serves GIFs as silent MP4s. xGif=both (default) keeps the MP4 and adds a
# real .gif next to it; "gif" keeps only the .gif; "mp4" disables conversion.
$XGifMode      = if ($cfg.xGif) { [string]$cfg.xGif } else { 'both' }
$GifMaxSeconds = if ($cfg.gifMaxSeconds) { [double]$cfg.gifMaxSeconds } else { 20 }
$GifMaxWidth   = if ($cfg.gifMaxWidth)   { [int]$cfg.gifMaxWidth }      else { 640 }
$GifFps        = if ($cfg.gifFps)        { [int]$cfg.gifFps }           else { 15 }
$urls    = @($Rest | Where-Object { $_ -match '^https?://' } |
             ForEach-Object { $_ -replace '[.,;)]+$', '' })

if ($urls.Count -eq 0) {
    $clip = Get-Clipboard -Raw -ErrorAction SilentlyContinue
    if ($clip) {
        $urls = @([regex]::Matches($clip, 'https?://\S+') |
                  ForEach-Object { $_.Value -replace '[.,;)]+$', '' })
    }
    if ($urls.Count -eq 0) {
        Write-Host 'No link. Copy a post URL then run x, or: x <url>' -ForegroundColor Yellow
        exit 1
    }
    Write-Host "From clipboard: $($urls.Count) link(s)" -ForegroundColor Cyan
}

foreach ($d in @($DirX, $DirThreads, $DirIG, $DirReddit, $DirYouTube)) {
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

# ffmpeg: yt-dlp needs it to merge separate video+audio streams. If it is
# only reachable via a stale PATH (GUI-launched processes inherit the env
# from logon time), yt-dlp silently leaves two files behind. Locate it
# explicitly and hand yt-dlp the path. Note the winget layout is deep:
# Packages\Gyan.FFmpeg_<hash>\ffmpeg-<ver>-full_build\bin\ffmpeg.exe,
# so a one-level glob misses it; search recursively (depth-limited).
function Find-Ffmpeg {
    $found = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
    if ($found) { return $found }
    $found = Get-ChildItem "$env:USERPROFILE\scoop\apps\ffmpeg\current\bin\ffmpeg.exe",
        'C:\ProgramData\chocolatey\bin\ffmpeg.exe' `
        -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if ($found) { return $found }
    return Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" `
        -Filter 'ffmpeg.exe' -Recurse -Depth 4 -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}
$Ffmpeg = Find-Ffmpeg
if (-not $Ffmpeg -and $cfg.autoInstallFfmpeg -ne $false) {
    # Not installed at all: install it once, automatically, via winget
    # (proxy env vars are already set above). A marker file stops every
    # later run from retrying a failed install; delete the marker (or
    # install manually) to try again. Opt out with
    # "autoInstallFfmpeg": false in config.json.
    $marker = Join-Path $ScriptDir '.ffmpeg-install-attempted'
    $winget = (Get-Command winget -ErrorAction SilentlyContinue).Source
    if ($winget -and -not (Test-Path $marker)) {
        Write-Host 'ffmpeg not found; installing it once via winget (a minute or two)...' -ForegroundColor Cyan
        $oldEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $winget install --id Gyan.FFmpeg --exact --silent `
                --accept-package-agreements --accept-source-agreements | Out-Host
        } catch { }
        finally { $ErrorActionPreference = $oldEap }
        New-Item -ItemType File -Force -Path $marker | Out-Null
        $Ffmpeg = Find-Ffmpeg
        if ($Ffmpeg) { Write-Host "ffmpeg ready: $Ffmpeg" -ForegroundColor Green }
    }
}
if (-not $Ffmpeg) {
    Write-Host 'Warning: ffmpeg not found; video+audio may stay as separate files.' -ForegroundColor Yellow
    Write-Host '  Install once:  winget install Gyan.FFmpeg' -ForegroundColor Yellow
}

$common = @('--proxy', $ProxyUrl, '--no-playlist', '--newline',
            '--windows-filenames', '--trim-filenames', '180',
            '--retries', '5', '--fragment-retries', '5', '--concurrent-fragments', '4')
if ($Ffmpeg) {
    $common = @('--ffmpeg-location', (Split-Path $Ffmpeg)) + $common
}
if ($Profile) {
    $common = @('--cookies-from-browser', "$Browser`:$Profile") + $common
} else {
    Write-Host 'Warning: no browser profile found; downloading without cookies' -ForegroundColor Yellow
}

function Get-Site([string]$url) {
    if ($url -match 'threads\.(com|net)')        { return 'threads' }
    if ($url -match 'instagram\.com')            { return 'instagram' }
    if ($url -match 'reddit\.com|redd\.it')      { return 'reddit' }
    if ($url -match 'youtube\.com|youtu\.be|youtube-nocookie\.com') { return 'youtube' }
    if ($url -match '(^|//|\.)(x|twitter)\.com') { return 'x' }
    return 'other'
}

function Find-GalleryDl {
    $found = (Get-Command gallery-dl -ErrorAction SilentlyContinue).Source
    if (-not $found) {
        $found = Get-ChildItem "$env:APPDATA\Python\Python*\Scripts\gallery-dl.exe",
            "$env:LOCALAPPDATA\Programs\Python\Python*\Scripts\gallery-dl.exe" `
            -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    }
    return $found
}

function Invoke-GalleryDlFallback([string]$url, [string]$outDir) {
    if (-not $GalleryDlp -or -not (Test-Path $GalleryDlp)) {
        # First image post on this machine: install gallery-dl once,
        # automatically, through the same proxy, then carry on.
        Write-Host '  Image post detected; gallery-dl not installed yet, installing it once...' -ForegroundColor Cyan
        $python = (Get-Command python -ErrorAction SilentlyContinue).Source
        if ($python) {
            $oldHttp = $env:HTTP_PROXY; $oldHttps = $env:HTTPS_PROXY
            $env:HTTP_PROXY = $ProxyUrl; $env:HTTPS_PROXY = $ProxyUrl
            try { & $python -m pip install --user -q gallery-dl | Out-Host }
            finally { $env:HTTP_PROXY = $oldHttp; $env:HTTPS_PROXY = $oldHttps }
            $script:GalleryDlp = Find-GalleryDl
        }
    }
    if (-not $GalleryDlp -or -not (Test-Path $GalleryDlp)) {
        Write-Host '  gallery-dl unavailable; image post skipped.' -ForegroundColor DarkYellow
        Write-Host '  Manual install:  python -m pip install gallery-dl' -ForegroundColor DarkYellow
        return $false
    }
    Write-Host '  yt-dlp failed; retrying with gallery-dl (image fallback)...' -ForegroundColor Cyan
    $gArgs = @('--proxy', $ProxyUrl, '--windows-filenames', '-D', $outDir)
    if ($Profile) { $gArgs += @('--cookies-from-browser', "$Browser`:$Profile") }
    # Out-Host: keep gallery-dl output on screen, out of the return value
    & $GalleryDlp @gArgs $url | Out-Host
    return ($LASTEXITCODE -eq 0)
}

function Get-Mp4Snapshot([string]$dir) {
    $snap = @{}
    Get-ChildItem $dir -Filter *.mp4 -File -ErrorAction SilentlyContinue | ForEach-Object {
        $snap[$_.Name] = "$($_.Length)|$($_.LastWriteTimeUtc.Ticks)"
    }
    return $snap
}

function Convert-GifLikeMp4($before, [string]$dir, [bool]$force) {
    # New/changed MP4s that look like X GIFs (silent + short) get a real .gif
    # sibling via ffmpeg palette conversion. -gif forces it for any MP4.
    if ($XGifMode -eq 'mp4' -and -not $force) { return }
    # Use the ffmpeg located at startup (PATH may be stale); ffprobe
    # normally sits next to it.
    $ffmpeg  = $Ffmpeg
    $ffprobe = (Get-Command ffprobe -ErrorAction SilentlyContinue).Source
    if (-not $ffprobe -and $ffmpeg) {
        $sibling = Join-Path (Split-Path $ffmpeg) 'ffprobe.exe'
        if (Test-Path $sibling) { $ffprobe = $sibling }
    }
    if (-not $ffmpeg -or -not $ffprobe) {
        Write-Host '  ffmpeg/ffprobe not found; skipping .gif conversion' -ForegroundColor DarkYellow
        return
    }
    $after = Get-Mp4Snapshot $dir
    foreach ($name in $after.Keys) {
        if ($before.ContainsKey($name) -and $before[$name] -eq $after[$name]) { continue }
        $mp4 = Join-Path $dir $name
        if (-not $force) {
            try {
                $probe = & $ffprobe -v error -show_entries stream=codec_type `
                    -show_entries format=duration -of json $mp4 2>$null | ConvertFrom-Json
                $hasAudio = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }).Count -gt 0
                $duration = [double]$probe.format.duration
            } catch { continue }
            if ($hasAudio -or $duration -le 0 -or $duration -gt $GifMaxSeconds) { continue }
        }
        $gif = [IO.Path]::ChangeExtension($mp4, 'gif')
        $vf = "fps=$GifFps,scale='min($GifMaxWidth,iw)':-2:flags=lanczos," +
              'split[s0][s1];[s0]palettegen=max_colors=256[p];' +
              '[s1][p]paletteuse=dither=bayer:bayer_scale=5'
        Write-Host "  GIF detected; converting to .gif: $(Split-Path $gif -Leaf)" -ForegroundColor Cyan
        & $ffmpeg -y -v error -i $mp4 -vf $vf -loop 0 $gif
        if ($LASTEXITCODE -eq 0 -and (Test-Path $gif)) {
            if ($XGifMode -eq 'gif' -or $force) { Remove-Item $mp4 -Force }
        } else {
            Write-Host '  .gif conversion failed; MP4 kept' -ForegroundColor DarkYellow
            if (Test-Path $gif) { Remove-Item $gif -Force }
        }
    }
}

function Merge-OrphanParts([string]$dir) {
    # yt-dlp leaves name.f137.mp4 + name.f140.m4a behind when the merge
    # step fails or ffmpeg was missing. Pair them up and merge ourselves.
    if (-not $Ffmpeg -or -not (Test-Path $dir)) { return }
    $parts = Get-ChildItem $dir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(.*)\.f\d+\.(mp4|m4a|webm|mkv)$' }
    foreach ($group in ($parts | Group-Object { $_.Name -replace '\.f\d+\.[^.]+$', '' })) {
        if ($group.Count -ne 2) { continue }
        $out = Join-Path $dir ($group.Name + '.mp4')
        if (Test-Path $out) { continue }
        Write-Host "  Merging separate video+audio: $($group.Name).mp4" -ForegroundColor Cyan
        & $Ffmpeg -y -v error -i $group.Group[0].FullName -i $group.Group[1].FullName `
            -c copy -movflags +faststart $out
        if ($LASTEXITCODE -eq 0 -and (Test-Path $out)) {
            $group.Group | Remove-Item -Force
        } else {
            Write-Host '  Merge failed; parts kept' -ForegroundColor DarkYellow
            if (Test-Path $out) { Remove-Item $out -Force }
        }
    }
}

$failed = 0

foreach ($d in @($DirX, $DirIG, $DirReddit, $DirYouTube)) { Merge-OrphanParts $d }

foreach ($u in $urls) {
    $site = Get-Site $u
    Write-Host "`n>>> [$site] $u" -ForegroundColor Cyan

    switch ($site) {
        'threads' {
            $out = $DirThreads
            if ($listFmt -or $audio) {
                Write-Host '  -f / -audio not supported for Threads; downloading video instead' -ForegroundColor DarkYellow
            }
            $threadsOk = $false
            if ($ThreadsDlp -and (Test-Path $ThreadsDlp)) {
                & $ThreadsDlp --url $u --output $out
                $threadsOk = ($LASTEXITCODE -eq 0)
            } else {
                Write-Host '  threads-dlp not found; trying image fallback' -ForegroundColor DarkYellow
            }
            if (-not $threadsOk) {
                # Pure image post (or no threads-dlp): bundled stdlib helper
                # pulls the post's images, carousel included. No new deps.
                $helper = Join-Path $ScriptDir 'threads_img.py'
                $python = (Get-Command python -ErrorAction SilentlyContinue).Source
                if (-not $python) { $python = (Get-Command py -ErrorAction SilentlyContinue).Source }
                if ($python -and (Test-Path $helper)) {
                    & $python $helper $u $out | Out-Host
                    $threadsOk = ($LASTEXITCODE -eq 0)
                }
            }
            if (-not $threadsOk) { $failed++ }
            continue
        }
        'x'         { $out = $DirX }
        'instagram' { $out = $DirIG }
        'reddit'    { $out = $DirReddit }
        'youtube'   { $out = $DirYouTube }
        default {
            Write-Host '  Unsupported site; skipping' -ForegroundColor DarkYellow
            $failed++
            continue
        }
    }

    if ($listFmt) {
        & $yt @common -F $u
        if ($LASTEXITCODE -ne 0) { $failed++ }
        continue
    }

    if ($audio) {
        $tpl = Join-Path $out '%(uploader)s_%(id)s.%(ext)s'
        & $yt @common -f 'bestaudio/best' -x --audio-format mp3 --audio-quality 0 -o $tpl $u
        if ($LASTEXITCODE -ne 0) { $failed++ }
        continue
    }

    # video: best quality, merge to mp4; clean naming
    $beforeMp4 = if ($site -eq 'x') { Get-Mp4Snapshot $out } else { @{} }
    $tpl = Join-Path $out '%(uploader)s_%(upload_date>%Y%m%d)s_%(id)s.%(ext)s'
    $dlArgs = $common + @('-f', 'bv*[vcodec^=avc]+ba[acodec^=mp4a]/bv*+ba/b',
                          '--merge-output-format', 'mp4', '-o', $tpl)
    & $yt @dlArgs $u
    $okThis = ($LASTEXITCODE -eq 0)
    Merge-OrphanParts $out
    if (-not $okThis -and $site -in @('x', 'instagram', 'reddit')) {
        # Pure image posts have no video for yt-dlp; gallery-dl covers
        # X / Instagram / Reddit images (YouTube/Threads keep their path).
        $okThis = Invoke-GalleryDlFallback $u $out
    }
    if (-not $okThis) { $failed++ }
    elseif ($site -eq 'x') { Convert-GifLikeMp4 $beforeMp4 $out $forceGif }
}

Write-Host "`nDone. Root: $BaseDir" -ForegroundColor Green
Write-Host "  X: $DirX" -ForegroundColor DarkGray
Write-Host "  Instagram: $DirIG" -ForegroundColor DarkGray
Write-Host "  Threads: $DirThreads" -ForegroundColor DarkGray
Write-Host "  Reddit: $DirReddit" -ForegroundColor DarkGray
Write-Host "  YouTube: $DirYouTube" -ForegroundColor DarkGray
if ($failed -gt 0) {
    Write-Host "  ($failed item(s) failed)" -ForegroundColor Yellow
    exit 1   # let the GUI (and scripts) see the failure
}
exit 0
