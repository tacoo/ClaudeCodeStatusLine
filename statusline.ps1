# CWD@branch | tokens | %used | %remain | cache Xm | 5h bar in Xh | 7d bar in Xd
# One line; wraps onto more lines when the terminal (COLUMNS) is too narrow
# Windows-only PowerShell version of statusline.sh

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'SilentlyContinue'

$Version = "1.0.8"

if ($args -contains '--update') {
    $oldVersion = $Version
    try {
        $tmp = [System.IO.Path]::GetTempFileName()
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/tacoo/ClaudeCodeStatusLine/main/statusline.ps1" -OutFile $tmp
        $newVersion = (Select-String -Path $tmp -Pattern '^\$Version\s*=\s*"(.+)"' | Select-Object -First 1).Matches.Groups[1].Value
        Copy-Item $tmp $PSCommandPath -Force
        Remove-Item $tmp -Force
        "Updated: $PSCommandPath ($oldVersion -> $(if ($newVersion) { $newVersion } else { 'unknown' }))"
    } catch {
        if ($tmp -and (Test-Path $tmp)) { Remove-Item $tmp -Force }
        "Update failed: $_" | Write-Error
        exit 1
    }
    exit 0
}

$jsonInput = [Console]::In.ReadToEnd().Trim()

if (-not $jsonInput) {
    "Claude"
    exit 0
}

$data = $jsonInput | ConvertFrom-Json

if ($args -contains '--dump') {
    $timestamp = Get-Date -Format "yyyyMMddHHmmss"
    $scriptDir = Split-Path -Parent $PSCommandPath
    $dumpFile = Join-Path $scriptDir "statusline.$timestamp.json"
    $data | ConvertTo-Json -Depth 100 | Out-File -FilePath $dumpFile -Encoding utf8
}

# ANSI colors matching oh-my-posh theme
$e       = [char]0x1b
$orange  = "$e[38;2;255;176;85m"
$green   = "$e[38;2;0;160;0m"
$cyan    = "$e[38;2;46;149;153m"
$red     = "$e[38;2;255;85;85m"
$yellow  = "$e[38;2;230;200;0m"
$white   = "$e[38;2;220;220;220m"
$dim     = "$e[2m"
$reset   = "$e[0m"

function Format-Tokens([long]$num) {
    if ($num -ge 1000000) { return "{0:F1}m" -f ($num / 1000000) }
    if ($num -ge 1000)    { return "{0:F0}k" -f ($num / 1000) }
    return "$num"
}

function Build-Bar([int]$pct, [int]$width) {
    if ($pct -lt 0)   { $pct = 0 }
    if ($pct -gt 100)  { $pct = 100 }

    $filled = [math]::Floor($pct * $width / 100)
    $empty  = $width - $filled

    $fc = ([char]0x25CF).ToString()   # ●

    $barColor = if ($pct -ge 90) { $red }
                elseif ($pct -ge 70) { $yellow }
                elseif ($pct -ge 50) { $orange }
                else { $green }
    $bar = ""
    for ($i = 0; $i -lt $filled; $i++) { $bar += "${barColor}${fc}" }
    for ($i = 0; $i -lt $empty;  $i++) { $bar += "${dim}${fc}" }
    return "${bar}${reset}"
}

function Format-Remaining([long]$resetEpoch) {
    if ($resetEpoch -le 0) { return $null }

    $nowEpoch = [long]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    $diff = $resetEpoch - $nowEpoch

    if ($diff -le 0) { return "0m" }

    $days  = [int][math]::Floor($diff / 86400)
    $hours = [int][math]::Floor(($diff % 86400) / 3600)
    $mins  = [int][math]::Floor(($diff % 3600) / 60)

    if ($days -gt 0)  { return "{0}d{1}h" -f $days, $hours }
    if ($hours -gt 0) { return "{0}h{1}m" -f $hours, $mins }
    return "{0}m" -f $mins
}

# ===== Extract data from JSON =====

$size = if ($data.context_window.context_window_size) { [long]$data.context_window.context_window_size } else { 200000 }
if ($size -eq 0) { $size = 200000 }

$inputTokens = if ($data.context_window.current_usage.input_tokens) { [long]$data.context_window.current_usage.input_tokens } else { 0 }
$cacheCreate = if ($data.context_window.current_usage.cache_creation_input_tokens) { [long]$data.context_window.current_usage.cache_creation_input_tokens } else { 0 }
$cacheRead   = if ($data.context_window.current_usage.cache_read_input_tokens) { [long]$data.context_window.current_usage.cache_read_input_tokens } else { 0 }
$current = $inputTokens + $cacheCreate + $cacheRead

# Claude Code may compute used_percentage against a smaller effective limit
# than context_window_size (e.g. ~400k while the size says 1M). Derive the
# limit from the percentage so tokens and % agree. Keep context_window_size
# when it is consistent with the (rounded) percentage; otherwise round the
# derived limit to the nearest 50k.
$effSize = $size
$rawPct = if ($data.context_window.used_percentage) { [double]$data.context_window.used_percentage } else { 0 }
if ($rawPct -gt 0 -and $current -gt 0) {
    $lo = $current * 100 / ($rawPct + 0.5)
    $hi = if ($rawPct -gt 0.5) { $current * 100 / ($rawPct - 0.5) } else { [double]::PositiveInfinity }
    if (-not ($size -ge $lo -and $size -le $hi)) {
        $est = [math]::Round(($current * 100 / $rawPct) / 50000, [MidpointRounding]::AwayFromZero) * 50000
        $effSize = [long][math]::Min([math]::Max($est, 50000), $size)
    }
}

$usedTokens  = Format-Tokens $current
$totalTokens = Format-Tokens $effSize

$pctUsed   = if ($data.context_window.used_percentage) { [math]::Round([double]$data.context_window.used_percentage) } else { 0 }
$pctRemain = if ($data.context_window.remaining_percentage) { [math]::Round([double]$data.context_window.remaining_percentage) } else { 100 }

# ===== Build segments =====
$segments = New-Object System.Collections.Generic.List[string]
$BreakMark = "BREAK"
$sep = " ${dim}|${reset} "

# Current working directory
$cwd = $data.cwd
if ($cwd) {
    $displayDir = Split-Path -Leaf $cwd
    $gitBranch = & git -C $cwd rev-parse --abbrev-ref HEAD 2>$null
    $seg = "${cyan}${displayDir}${reset}"
    if ($gitBranch) {
        $seg += "${dim}@${reset}${green}${gitBranch}${reset}"
    }
    $segments.Add($seg)
}

$segments.Add("${orange}${usedTokens}/${totalTokens}${reset}")
$segments.Add("${green}${pctUsed}%${reset} ${dim}used${reset}")
$segments.Add("${cyan}${pctRemain}%${reset} ${dim}remain${reset}")

# Prompt cache (context) timeout in minutes
$cacheExpires = $data.prompt_cache.expires_at
if ($null -ne $cacheExpires) {
    $cacheDiff = [long][math]::Floor([double]$cacheExpires) - [long]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    if ($cacheDiff -gt 0) {
        $cacheMins = [long][math]::Ceiling($cacheDiff / 60)
        $cacheColor = if ($cacheMins -le 1) { $yellow } else { $green }
        $segments.Add("${dim}cache${reset} ${cacheColor}${cacheMins}m${reset}")
    } else {
        $segments.Add("${dim}cache${reset} ${red}cold${reset}")
    }
}

# Preferred line break when everything does not fit on one line
$segments.Add($BreakMark)

# ===== Rate limits from status line JSON =====
$barWidth = 6

# 5-hour limit
$fiveHourPct = $data.rate_limits.five_hour.used_percentage
if ($null -ne $fiveHourPct) {
    $fiveHourPct = [math]::Round([double]$fiveHourPct)
    $fiveHourReset = if ($data.rate_limits.five_hour.resets_at) { [long]$data.rate_limits.five_hour.resets_at } else { 0 }
    $fiveHourRemaining = Format-Remaining $fiveHourReset
    $fiveHourBar = Build-Bar $fiveHourPct $barWidth

    $seg = " ${fiveHourBar} ${cyan}${fiveHourPct}%${reset}"
    if ($fiveHourRemaining) { $seg += " ${dim}in ${fiveHourRemaining}${reset}" }
    $segments.Add($seg)
}

# 7-day limit
$sevenDayPct = $data.rate_limits.seven_day.used_percentage
if ($null -ne $sevenDayPct) {
    $sevenDayPct = [math]::Round([double]$sevenDayPct)
    $sevenDayReset = if ($data.rate_limits.seven_day.resets_at) { [long]$data.rate_limits.seven_day.resets_at } else { 0 }
    $sevenDayRemaining = Format-Remaining $sevenDayReset
    $sevenDayBar = Build-Bar $sevenDayPct $barWidth

    $seg = " ${sevenDayBar} ${cyan}${sevenDayPct}%${reset}"
    if ($sevenDayRemaining) { $seg += " ${dim}in ${sevenDayRemaining}${reset}" }
    $segments.Add($seg)
}

# Version
$version = $data.version
if ($version) {
    $segments.Add("${dim}v${version}${reset}")
}

# ===== Join segments, wrapping to more lines when the terminal is narrow =====
# Claude Code passes the terminal width in COLUMNS; keep 4 columns for its padding.
$maxWidth = 0
$cols = 0
if ([int]::TryParse("$env:COLUMNS", [ref]$cols) -and $cols -gt 0) { $maxWidth = $cols - 4 }

$sepLen = 3

# Visible width of a segment: drop color codes.
function Get-VisibleLength([string]$s) {
    return ($s -replace "$([char]0x1b)\[[0-9;]*m", '').Length
}

# Does everything fit on one line?
$wrap = $false
if ($maxWidth -gt 0) {
    $total = 0
    foreach ($seg in $segments) {
        if ($seg -eq $BreakMark) { continue }
        if ($total -gt 0) { $total += $sepLen }
        $total += Get-VisibleLength $seg
    }
    $wrap = $total -gt $maxWidth
}

$out = ""
$lineLen = 0
$forceBreak = $false
foreach ($seg in $segments) {
    if ($seg -eq $BreakMark) {
        if ($wrap) { $forceBreak = $true }
        continue
    }
    $segLen = Get-VisibleLength $seg
    if (-not $out) {
        $out = $seg.TrimStart(' ')
        $lineLen = Get-VisibleLength $out
    } elseif ($forceBreak -or ($wrap -and ($lineLen + $sepLen + $segLen) -gt $maxWidth)) {
        $seg = $seg.TrimStart(' ')
        $out += "`n$seg"
        $lineLen = Get-VisibleLength $seg
    } else {
        $out += "$sep$seg"
        $lineLen += $sepLen + $segLen
    }
    $forceBreak = $false
}

$out

exit 0
