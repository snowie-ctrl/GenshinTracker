<#
  Copies your Genshin Impact wish history link to the clipboard, for Ad Astra's "Paste wish link".
  Open Wish History in-game first. The link (it contains a temporary authkey) is never printed or saved.

    powershell -ExecutionPolicy Bypass -File copy-wish-link.ps1
    powershell -ExecutionPolicy Bypass -File copy-wish-link.ps1 -GamePath "D:\Games\Genshin Impact"

  Read-only: it reads the game's log and web cache, nothing else, and sends nothing anywhere.
#>
param([string]$GamePath = "")
$ErrorActionPreference = 'Stop'
$DataNames = @('GenshinImpact_Data', 'YuanShen_Data')

function Get-DataDirs {
    if ($GamePath.Trim()) {
        $p = $GamePath.Trim().TrimEnd('\', '/')
        if ($DataNames -contains (Split-Path $p -Leaf)) { return @($p) }
        $out = @()
        foreach ($base in @($p, (Join-Path $p 'Genshin Impact game'))) {
            foreach ($n in $DataNames) { $out += (Join-Path $base $n) }
        }
        return $out
    }
    $locallow = Join-Path $env:USERPROFILE 'AppData\LocalLow'
    $cn = [string][char]0x539F + [char]0x795E
    foreach ($company in @('miHoYo', 'HoYoverse', 'Cognosphere')) {
        foreach ($game in @('Genshin Impact', $cn)) {
            foreach ($name in @('output_log.txt', 'Player.log')) {
                $log = Join-Path $locallow (Join-Path $company (Join-Path $game $name))
                if (-not (Test-Path -LiteralPath $log -PathType Leaf)) { continue }
                $text = [IO.File]::ReadAllText($log)
                $found = [regex]::Matches($text, '[A-Za-z]:/[^\n\r]*?/(?:GenshinImpact|YuanShen)_Data')
                return @($found | ForEach-Object { $_.Value } | Select-Object -Unique)
            }
        }
    }
    return @()
}

function Get-VersionKey([string]$name) {
    try { return [version]$name } catch { return [version]'0.0' }
}

function Find-Data2 {
    foreach ($d in Get-DataDirs) {
        $caches = Join-Path $d 'webCaches'
        if (-not (Test-Path -LiteralPath $caches -PathType Container)) { continue }
        $versions = Get-ChildItem -LiteralPath $caches -Directory |
            Sort-Object { Get-VersionKey $_.Name } -Descending
        foreach ($v in $versions) {
            $f = Join-Path $v.FullName 'Cache\Cache_Data\data_2'
            if (Test-Path -LiteralPath $f -PathType Leaf) { return $f }
        }
    }
    return $null
}

$data2 = Find-Data2
if (-not $data2) {
    Write-Host "Couldn't find the game's web cache. Run again with -GamePath `"<your Genshin Impact install folder>`"."
    exit 1
}

try {
    # The running game holds data_2 open with delete access, so share read, write and delete.
    $fs = [IO.File]::Open($data2, [IO.FileMode]::Open, [IO.FileAccess]::Read,
        [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try {
        $ms = New-Object IO.MemoryStream
        $fs.CopyTo($ms)
        $bytes = $ms.ToArray()
    } finally { $fs.Dispose() }
} catch {
    Write-Host "Couldn't read the game's web cache. Close Genshin Impact and try again."
    exit 1
}

$text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
$link = $null
foreach ($m in [regex]::Matches($text, 'https://[^\x00\s"''<>]+')) {
    if ($m.Value -match 'authkey=' -and $m.Value -match 'gacha') { $link = $m.Value }
}
if (-not $link) {
    Write-Host "No wish history link found. Open Wish History in-game once, then run this again."
    exit 1
}

Set-Clipboard -Value $link
Write-Host "Wish history link copied. Paste it into Ad Astra (Wishes -> Paste wish link). It stays valid for about a day."
