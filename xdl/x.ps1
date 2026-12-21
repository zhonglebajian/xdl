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

  Config: reads config.json next to this script (all optional). See README.
  Proxy: auto-selects the first working proxy from config; empty = direct.

  Output folders (auto-created under root):
    X / instagram / threads / reddit / youtube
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

# root: config > default Downloads\X-Media
$BaseDir = $cfg.root
if (-not $BaseDir) {
    $BaseDir = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\X-Media'
}
$DirX       = Join-Path $BaseDir 'X'
$DirThreads = Join-Path $BaseDir 'threads'
$DirIG      = Join-Path $BaseDir 'instagram'
$DirReddit  = Join-Path $BaseDir 'reddit'
$DirYouTube = Join-Path $BaseDir 'youtube'

$Browser = if ($cfg.browser) { $cfg.browser } else { 'chrome' }

# browser profile: config wins; otherwise auto-detect common browsers
$Profile = $cfg.browserProfile
if (-not $Profile -or -not (Test-Path $Profile)) {
    $Profile = $null
    $bases = @()
    switch ($Browser) {
        'firefox' { $bases = @("$env:APPDATA\Mozilla\Firefox\Profiles", "$env:APPDATA\zen\Profiles") }
        'chrome'  { $bases = @("$env:LOCALAPPDATA\Google\Chrome\User Data") }
        'edge'    { $bases = @("$env:LOCALAPPDATA\Microsoft\Edge\User Data") }
        'brave'   { $bases = @("$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data") }
    }
    foreach ($base in $bases) {
        $found = Get-ChildItem $base -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'Default' } | Select-Object -First 1
        if ($found) { $Profile = $found.FullName; break }
    }
}

# threads-dlp: config -> PATH -> Python Scripts dirs
$ThreadsDlp = $cfg.threadsDlp
if (-not $ThreadsDlp -or -not (Test-Path $ThreadsDlp)) {
    $ThreadsDlp = (Get-Command threads-dlp -ErrorAction SilentlyContinue).Source
}
if (-not $ThreadsDlp) {
    foreach ($root in @("$env:APPDATA\Python", "$env:LOCALAPPDATA\Programs\Python")) {
        $found = Get-ChildItem $root -Filter 'threads-dlp.exe' -Recurse -Depth 4 -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($found) { $ThreadsDlp = $found.FullName; break }
    }
}

# proxy candidates from config; empty = direct
$ProxyCandidates = if ($cfg.proxyCandidates) { @($cfg.proxyCandidates) } else { @() }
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
# Empty candidate list = direct connection (no proxy at all).
if ($ProxyCandidates.Count -gt 0) {
    $ProxyUrl = $ProxyCandidates | Where-Object { Test-ProxyReachable $_ } | Select-Object -First 1
    if (-not $ProxyUrl) {
        $ProxyUrl = $ProxyCandidates | Where-Object { Test-PortOpen $_ } | Select-Object -First 1
    }
    if (-not $ProxyUrl) {
        $ProxyUrl = $ProxyCandidates[0]
        Write-Host 'Warning: no proxy port is reachable; using first candidate anyway' -ForegroundColor Yellow
    }
    Write-Host "Proxy: $ProxyUrl" -ForegroundColor DarkGray

    # threads-dlp (Python requests) needs lowercase proxy env vars too
    $env:HTTP_PROXY  = $ProxyUrl
    $env:HTTPS_PROXY = $ProxyUrl
    $env:http_proxy  = $ProxyUrl
    $env:https_proxy = $ProxyUrl
} else {
    $ProxyUrl = $null
    Write-Host 'Proxy: direct (no proxy configured)' -ForegroundColor DarkGray
}
# ---------------------------------------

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

$common = @()
if ($Profile) {
    $common += @('--cookies-from-browser', "$Browser`:$Profile")
} else {
    Write-Host 'Warning: no browser profile found; downloading without cookies' -ForegroundColor Yellow
}
if ($ProxyUrl) {
    $common += @('--proxy', $ProxyUrl)
}
$common += @('--no-warnings', '--no-playlist')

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
