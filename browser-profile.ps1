# Shared by vlc-queue.ps1 and watch-later.ps1.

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
