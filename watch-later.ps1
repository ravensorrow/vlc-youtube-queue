<#
    watch-later.ps1

    Syncs your YouTube Watch Later playlist to a folder for offline viewing.

      1. Downloads every Watch Later video it hasn't downloaded before.
      2. Rebuilds watchlater.m3u from the videos in the folder, oldest
         download first.

    Nothing is deleted automatically. Delete videos once you've watched them;
    they won't be downloaded again, and they drop out of watchlater.m3u on
    the next run. Separate from vlc-queue.ps1, which clears its own folder.

    USAGE:
      .\watch-later.ps1                 # download everything new
      .\watch-later.ps1 -MaxVideos 5    # download at most 5 new videos
      Then open D:\WatchLater\watchlater.m3u in VLC.
#>

param(
    [string]$DownloadDir    = "D:\WatchLater",
    [int]$MaxVideos         = 0,   # 0 = no limit
    [string]$Quality        = "bestvideo[height<=2160]+bestaudio/best[height<=2160]",
    [string]$CookieArgs,           # default: find the Firefox (or Zen) profile; "" to disable
    [string]$PlaylistUrl    = "https://www.youtube.com/playlist?list=WL"
)

# --- Dependencies ---
foreach ($tool in 'yt-dlp','ffmpeg') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Error "$tool not found on PATH. Install it (winget) and reopen the terminal."
        exit 1
    }
}

New-Item -ItemType Directory -Force -Path $DownloadDir -ErrorAction Stop | Out-Null
$archiveFile  = Join-Path $DownloadDir ".archive"
$playlistFile = Join-Path $DownloadDir "watchlater.m3u"
$logFile      = Join-Path $DownloadDir "yt-dlp.log"

# Keep yt-dlp current (at most once per 24h; never fatal). Shares its timestamp
# with vlc-queue.ps1, and waits for another day if yt-dlp.exe is in use.
$stamp = Join-Path $PSScriptRoot ".ytdlp_last_update"
if ((-not (Test-Path $stamp) -or (Get-Item $stamp -Force).LastWriteTime -lt (Get-Date).AddHours(-24)) -and
    (Get-Command winget -ErrorAction SilentlyContinue) -and
    -not (Get-Process yt-dlp -ErrorAction SilentlyContinue)) {
    Write-Host "Checking for yt-dlp updates..."
    winget upgrade --id yt-dlp.yt-dlp -e --silent `
        --accept-source-agreements --accept-package-agreements --disable-interactivity | Out-Host
    Set-Content -Path $stamp -Value (Get-Date -Format o)
}

# --- Browser sign-in ---
# Firefox lists its profiles in profiles.ini, including ones stored elsewhere.
# Returns the most recently used profile. Zen is only checked if Firefox has none.
function Find-BrowserProfile {
    $roots = "$env:APPDATA\Mozilla\Firefox",
             "$env:LOCALAPPDATA\Packages\Mozilla.Firefox_n80bbvh6b1yt2\LocalCache\Roaming\Mozilla\Firefox",
             "$env:APPDATA\zen"
    foreach ($root in $roots) {
        $ini = Join-Path $root "profiles.ini"
        if (-not (Test-Path -LiteralPath $ini)) { continue }

        $newest = Get-Content -LiteralPath $ini -Encoding UTF8 |
            Where-Object { $_ -match '^Path=(.+)$' } |
            ForEach-Object {
                $dir = $Matches[1].Trim()
                if (-not [IO.Path]::IsPathRooted($dir)) { $dir = Join-Path $root $dir }
                Get-Item -LiteralPath ([IO.Path]::Combine($dir, "cookies.sqlite")) -ErrorAction SilentlyContinue
            } |
            Sort-Object LastWriteTime | Select-Object -Last 1
        if ($newest) { return $newest.DirectoryName }
    }
}

if (-not $PSBoundParameters.ContainsKey('CookieArgs')) {
    $browserProfile = Find-BrowserProfile
    if (-not $browserProfile) {
        Write-Error "No Firefox or Zen profile found. Pass its folder: -CookieArgs '--cookies-from-browser firefox:D:\path\to\profile'"
        exit 1
    }
    Write-Host "Using the YouTube sign-in from $browserProfile"
    $CookieArgs = "--cookies-from-browser firefox:$browserProfile"
}

# --- Download ---
$ytArgs = @(
    '-f', $Quality
    '--merge-output-format', 'mp4'
    '--restrict-filenames'
    '--download-archive', $archiveFile
    '--match-filters', '!is_live'   # a stream that's still live would never finish
    '-t', 'sleep'                   # pause between videos; this uses your account
    '-P', $DownloadDir
    '-o', '%(title)s [%(id)s].%(ext)s'
)
if ($MaxVideos -gt 0) { $ytArgs += '--max-downloads', $MaxVideos }
if ($CookieArgs)      { $ytArgs += $CookieArgs -split ' ', 2 }   # the path may contain spaces

Write-Host "Syncing Watch Later to $DownloadDir..."
& yt-dlp @ytArgs $PlaylistUrl 2> $logFile   # progress to the screen, errors to the log
$ytExit = $LASTEXITCODE

# --- Rebuild the playlist ---
# Finished files end in "[id].mp4"; leftovers from an interrupted download
# ("[id].f137.mp4", "[id].mp4.part") don't, so they stay out.
$videos = @(Get-ChildItem -LiteralPath $DownloadDir -File |
    Where-Object { $_.Name -match '\]\.(mp4|mkv|webm)$' } |
    Sort-Object CreationTime)

Set-Content -LiteralPath $playlistFile -Value @($videos.FullName)
Write-Host "`n$($videos.Count) video(s) in $playlistFile"

# --- Report problems (exit code 101 = stopped at -MaxVideos, which is fine) ---
$problems = @(Select-String -LiteralPath $logFile -Pattern 'ERROR:.*' |
    ForEach-Object { $_.Matches[0].Value })

if ($problems.Count -gt 0 -or $ytExit -notin 0, 101) {
    if ($problems -match '\[youtube:tab\]|cookies database') {
        Write-Warning "Couldn't read Watch Later. Check that you're signed in to YouTube in that browser profile, or choose another with -CookieArgs '--cookies-from-browser firefox:D:\path\to\profile'"
    } else {
        Write-Warning "Some videos weren't downloaded. They'll be tried again next run (private or removed ones will keep failing):"
    }
    $problems | ForEach-Object { Write-Host "  $_" }
    Write-Host "  Full log: $logFile"
    exit 1
}
