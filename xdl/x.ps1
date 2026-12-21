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

  Proxy: auto-selects the first working port among 7890 / 2080 / 10808.

  Output folders (auto-created):
    Z:\图片\X           X / Twitter
    Z:\图片\instagram   Instagram
    Z:\图片\threads     Threads
    Z:\图片\reddit      Reddit
    Z:\图片\youtube     YouTube
#>
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# ---------- config ----------
$BaseDir    = 'Z:\图片'
$DirX       = Join-Path $BaseDir 'X'
$DirThreads = Join-Path $BaseDir 'threads'
$DirIG      = Join-Path $BaseDir 'instagram'
$DirReddit  = Join-Path $BaseDir 'reddit'
$DirYouTube = Join-Path $BaseDir 'youtube'
$Profile    = 'C:\Users\Kelvi\AppData\Roaming\zen\Profiles\vuqsyef2.Default (alpha)'
$Browser    = 'firefox'   # ZEN is Firefox-based
$ProxyCandidates = @(
    'http://127.0.0.1:7890',   # Clash Verge
    'http://127.0.0.1:2080',   # sing-box
    'http://127.0.0.1:10808'   # v2rayN
)
$ThreadsDlp = 'C:\Users\Kelvi\AppData\Roaming\Python\Python312\Scripts\threads-dlp.exe'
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
    if (-not (Test-PortOpen $url)) { return $false }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { return $true }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $code = [string](& curl.exe -s -o NUL -w '%{http_code}' --max-time 5 `
            --proxy $url 'https://www.gstatic.com/generate_204' 2>$null)
    } catch { return $false }
    finally { $ErrorActionPreference = $old }
    return ($code -match '^(200|204)$')
}

# Pick the first candidate with a working upstream; fall back to a merely open port.
$ProxyUrl = $ProxyCandidates | Where-Object { Test-ProxyReachable $_ } | Select-Object -First 1
if (-not $ProxyUrl) {
    $ProxyUrl = $ProxyCandidates | Where-Object { Test-PortOpen $_ } | Select-Object -First 1
}
if (-not $ProxyUrl) {
    $ProxyUrl = $ProxyCandidates[0]
    Write-Host 'Warning: no proxy port is open; using 7890 anyway' -ForegroundColor Yellow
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

$listFmt = $Rest -contains '-f'
$audio   = $Rest -contains '-audio'
$urls    = @($Rest | Where-Object { $_ -match '^https?://' })

if ($urls.Count -eq 0) {
    $clip = Get-Clipboard -Raw -ErrorAction SilentlyContinue
    if ($clip) {
        $urls = @([regex]::Matches($clip, 'https?://\S+') | ForEach-Object { $_.Value })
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

$common = @(
    '--cookies-from-browser', "$Browser`:$Profile",
    '--proxy', $ProxyUrl,
    '--no-warnings',
    '--no-playlist'
)

function Get-Site([string]$url) {
    if ($url -match 'threads\.(com|net)')        { return 'threads' }
    if ($url -match 'instagram\.com')            { return 'instagram' }
    if ($url -match 'reddit\.com|redd\.it')      { return 'reddit' }
    if ($url -match 'youtube\.com|youtu\.be|youtube-nocookie\.com') { return 'youtube' }
    if ($url -match 'x\.com|twitter\.com')       { return 'x' }
    return 'other'
}

$failed = 0

foreach ($u in $urls) {
    $site = Get-Site $u
    Write-Host "`n>>> [$site] $u" -ForegroundColor Cyan

    switch ($site) {
        'threads' {
            $out = $DirThreads
            if ($listFmt -or $audio) {
                Write-Host '  -f / -audio not supported for Threads; downloading video instead' -ForegroundColor DarkYellow
            }
            if (-not (Test-Path $ThreadsDlp)) {
                Write-Host '  threads-dlp not found; skipping' -ForegroundColor Red
                $failed++
                continue
            }
            & $ThreadsDlp --url $u --output $out
            if ($LASTEXITCODE -ne 0) { $failed++ }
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
        continue
    }

    if ($audio) {
        $tpl = Join-Path $out '%(uploader)s_%(id)s.%(ext)s'
        & $yt @common -f 'bestaudio/best' -x --audio-format mp3 --audio-quality 0 -o $tpl $u
        if ($LASTEXITCODE -ne 0) { $failed++ }
        continue
    }

    # video: best quality, merge to mp4; clean naming
    $tpl = Join-Path $out '%(uploader)s_%(upload_date>%Y%m%d)s_%(id)s.%(ext)s'
    $dlArgs = $common + @('-f', 'bv*+ba/b', '--merge-output-format', 'mp4', '-o', $tpl)
    & $yt @dlArgs $u
    if ($LASTEXITCODE -ne 0) { $failed++ }
}

Write-Host "`nDone. Root: $BaseDir" -ForegroundColor Green
Write-Host "  X: $DirX" -ForegroundColor DarkGray
Write-Host "  Instagram: $DirIG" -ForegroundColor DarkGray
Write-Host "  Threads: $DirThreads" -ForegroundColor DarkGray
Write-Host "  Reddit: $DirReddit" -ForegroundColor DarkGray
Write-Host "  YouTube: $DirYouTube" -ForegroundColor DarkGray
if ($failed -gt 0) { Write-Host "  ($failed item(s) failed)" -ForegroundColor Yellow }
