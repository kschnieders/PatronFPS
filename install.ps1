<#
.SYNOPSIS
    PatronFPS - FPS presets for Deadlock (Windows installer).

.DESCRIPTION
    Finds your Deadlock installation, backs up gameinfo.gi and video.txt, and
    applies one of two presets:

        normal   big FPS gain, the game still looks like Deadlock
        extreme  maximum FPS for weak hardware, visuals stripped down

    Nothing is replaced wholesale. The script sets individual keys inside the
    files that are already on disk and marks every line it touches, so it can
    be re-applied after a game update and removed again without leftovers.

    Run without parameters for an interactive menu.

.PARAMETER Preset
    'normal' or 'extreme'. Installs (or switches to) that preset without a menu.

.PARAMETER Uninstall
    Removes PatronFPS: strips its lines from gameinfo.gi and puts the video.txt
    values it changed back to what they were before.

.PARAMETER FromBackup
    Only with -Uninstall. Copies the backed-up original files back instead of
    undoing individual lines. Use this only if the normal uninstall is not enough;
    after a game update the backed-up gameinfo.gi may be outdated.

.PARAMETER Status
    Shows what was found and what is installed. Changes nothing.

.PARAMETER GamePath
    Deadlock folder (...\steamapps\common\Deadlock) if auto-detection fails.

.PARAMETER SteamPath
    Steam folder, if it cannot be read from the registry.

.PARAMETER Source
    Folder or URL that contains the 'presets' directory. Defaults to the folder
    next to this script, or to the GitHub repository when run through irm | iex.

.PARAMETER Ref
    Branch or tag to download presets from (default: main).

.PARAMETER NoLightFix
    Do not build the light fix (see below). Texture blur is then left off.

    A preset that blurs textures (r_texture_stream_mip_bias above 0) can break
    the lights on Sinner's Sacrifice. For such a preset the installer builds a small VPK in
    game\citadel\addons from your own game files: the light texture with the
    "no LOD" flag set and only its largest mip level, so the blur setting no
    longer applies to it. Nothing is downloaded for this.

.PARAMETER Force
    Skips the "is Deadlock running" check.

.PARAMETER Fov
    Field of view, set together with the preset:

        default   the game's own field of view (removes an earlier choice)
        80..100   approximate field of view in degrees
        1.0..4.0  a raw r_aspectratio value

    This works by rendering with a wider aspect ratio (r_aspectratio), so a
    wider view also makes everything look narrower. Without -Fov the choice
    made last time is kept.

.EXAMPLE
    irm https://raw.githubusercontent.com/kschnieders/PatronFPS/main/install.ps1 | iex

.EXAMPLE
    .\install.ps1 -Preset extreme

.PARAMETER Save
    Saves the current setup under this name: gameinfo.gi, every video.txt and
    the files in game\citadel\addons go into one zip file in
    %LOCALAPPDATA%\PatronFPS\saves. Changes nothing in the game.

.PARAMETER Load
    Brings back a saved setup, given by its name or by the path of the zip file.
    A backup of the current files is made first. Addon files that are not part
    of the saved setup are left alone.

.EXAMPLE
    .\install.ps1 -Preset normal -Fov 100

.EXAMPLE
    .\install.ps1 -Save "my favourite"

.EXAMPLE
    .\install.ps1 -Uninstall

.LINK
    https://github.com/kschnieders/PatronFPS
#>
[CmdletBinding()]
param(
    [string]$Preset,
    [switch]$Uninstall,
    [switch]$FromBackup,
    [switch]$Status,
    [string]$GamePath,
    [string]$SteamPath,
    [string]$Source,
    [string]$Ref = 'main',
    [switch]$NoLightFix,
    [switch]$Force,
    [string]$Fov,
    [string]$Save,
    [string]$Load
)

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
$script:PfpsVersion    = '1.2.0'
$script:PfpsRepo       = 'kschnieders/PatronFPS'
$script:PfpsAppId      = '1422450'
$script:PfpsPresets    = @('normal', 'extreme')
$script:PfpsMarker     = '// [PatronFPS]'
$script:PfpsOrigPrefix = '// [PatronFPS:orig] '
# Latin-1 maps every byte to one char and back, so files round-trip byte for byte.
$script:PfpsEnc        = [System.Text.Encoding]::GetEncoding(28591)
$script:PfpsTokenRx    = New-Object System.Text.RegularExpressions.Regex('//.*|"([^"]*)"|([{}])|((?:(?!//)[^\s{}"])+)')
$script:PfpsOrigRx     = New-Object System.Text.RegularExpressions.Regex('^([ \t]*)// \[PatronFPS:orig\] ([\s\S]*)$')
$script:PfpsHeaderRx   = New-Object System.Text.RegularExpressions.Regex('// \[PatronFPS\] preset=([a-z]+) version=([0-9A-Za-z.\-]+)(?: fov=([0-9A-Za-z.]+))?')
$script:PfpsVideoRx    = New-Object System.Text.RegularExpressions.Regex('^(\s*)"([^"]+)"(\s+)"([^"]*)"([\s\S]*)$')

# Light fix (see Get-Help: -NoLightFix)
$script:PfpsMipBiasKey     = 'setting.r_texture_stream_mip_bias'
$script:PfpsMipBiasSafe    = 0     # the game's own value; 4 was reported to lose the lights already
$script:PfpsLightDir       = 'models/props_gameplay/sinners_sacrifice_vault/materials'
$script:PfpsLightNameRx    = '^lights_multimode_sequencer_emmisive_mask_[a-z0-9_]+$'
$script:PfpsLightMarker    = 'patronfps_lightfix'
# Bytes per 4x4 block for the block-compressed VTEX formats the patch supports.
$script:PfpsVtexBlockBytes = @{ 1 = 8; 2 = 16; 21 = 16; 22 = 16; 23 = 16; 25 = 8; 26 = 16; 27 = 8; 28 = 16; 29 = 8 }

# ---------------------------------------------------------------------------
# Console output
# ---------------------------------------------------------------------------
function Test-PfpsInteractive {
    # True when keys can be read one at a time and the cursor can be moved:
    # a real console window, nothing piped in or out.
    try {
        if ($Host.Name -ne 'ConsoleHost') { return $false }
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
        $null = [Console]::KeyAvailable
        $null = [Console]::CursorTop
        return ([Console]::WindowWidth -ge 40)
    }
    catch { return $false }
}

function Get-PfpsGlyphs {
    # Line and arrow characters, built from code points so this file stays pure ASCII.
    # Plain ASCII is used when the output does not go to a console window.
    $plain = $true
    try { $plain = ($Host.Name -ne 'ConsoleHost') -or [Console]::IsOutputRedirected } catch { }
    if ($plain) {
        return @{ H = '-'; V = '|'; TL = '+'; TR = '+'; BL = '+'; BR = '+'; Sel = '>'; Ok = '*'; Up = 'Up'; Down = 'Down'; Dot = '-' }
    }
    return @{
        H = [string][char]0x2500; V = [string][char]0x2502
        TL = [string][char]0x250C; TR = [string][char]0x2510; BL = [string][char]0x2514; BR = [string][char]0x2518
        Sel = [string][char]0x25BA; Ok = [string][char]0x221A
        Up = [string][char]0x2191; Down = [string][char]0x2193; Dot = [string][char]0x00B7
    }
}
$script:PfpsGlyph = Get-PfpsGlyphs

function Write-PfpsBanner {
    $g = $script:PfpsGlyph
    $text = "  PatronFPS $($script:PfpsVersion)  $($g.Dot)  FPS presets for Deadlock  "
    $bar = $g.H * $text.Length
    Write-Host ''
    Write-Host "  $($g.TL)$bar$($g.TR)" -ForegroundColor Cyan
    Write-Host "  $($g.V)" -ForegroundColor Cyan -NoNewline
    Write-Host $text -NoNewline
    Write-Host $g.V -ForegroundColor Cyan
    Write-Host "  $($g.BL)$bar$($g.BR)" -ForegroundColor Cyan
    Write-Host ''
}

function Write-PfpsInfo { param([string]$Text) Write-Host "    $Text" }
function Write-PfpsWarn { param([string]$Text) Write-Host "  ! $Text" -ForegroundColor Yellow }

function Write-PfpsRow {
    # "    Label          value"
    param([string]$Label, [string]$Value, [string]$Color)
    Write-Host "    $($Label.PadRight(14)) " -NoNewline
    if ($Color) { Write-Host $Value -ForegroundColor $Color } else { Write-Host $Value }
}

function Write-PfpsDone {
    # "  v Label          detail" - one finished step
    param([string]$Label, [string]$Detail)
    Write-Host "  $($script:PfpsGlyph.Ok) " -ForegroundColor Green -NoNewline
    Write-Host "$($Label.PadRight(14)) $Detail"
}

function Format-PfpsPath {
    # Shortens a path for display.
    param([string]$Path, $Game)
    $p = "$Path"
    $ic = [System.StringComparison]::OrdinalIgnoreCase
    if ($Game -and $Game.Root -and $p.StartsWith([string]$Game.Root, $ic)) { return 'Deadlock' + $p.Substring(([string]$Game.Root).Length) }
    $i = $p.IndexOf('\userdata\', $ic)
    if ($i -ge 0) { return 'Steam' + $p.Substring($i) }
    if ($env:LOCALAPPDATA -and $p.StartsWith($env:LOCALAPPDATA, $ic)) { return '%LOCALAPPDATA%' + $p.Substring($env:LOCALAPPDATA.Length) }
    return $p
}

function Write-PfpsMenuLine {
    # One menu row, padded to the full width so that redrawing overwrites the old row.
    param([string]$Left, [string]$Hint, [bool]$Active, [int]$Width)
    if ($Left.Length -gt $Width) { $Left = $Left.Substring(0, $Width) }
    $room = $Width - $Left.Length
    $right = ''
    if ($Hint) { $right = "   $Hint" }
    if ($right.Length -gt $room) { $right = $right.Substring(0, $room) }
    $right = $right.PadRight($room)
    if ($Active) { Write-Host $Left -ForegroundColor Cyan -NoNewline } else { Write-Host $Left -NoNewline }
    Write-Host $right -ForegroundColor DarkGray
}

function Read-PfpsChoice {
    # Lets the user pick one of $Items (hashtables with Key, Label, Hint).
    # In a console window: arrow keys + Enter (number keys work as shortcuts).
    # Anywhere else: a numbered list and a typed answer.
    # Returns the Key, or $null when cancelled.
    param([string]$Title, [object[]]$Items, [int]$Selected = 0, [switch]$EmptyKeepsSelected)
    $g = $script:PfpsGlyph
    $count = $Items.Count
    if ($Selected -lt 0 -or $Selected -ge $count) { $Selected = 0 }
    $pad = 0
    foreach ($item in $Items) { if ($item.Label.Length -gt $pad) { $pad = $item.Label.Length } }
    Write-Host ''

    if (-not (Test-PfpsInteractive)) {
        Write-Host "  $Title" -ForegroundColor Cyan
        for ($i = 0; $i -lt $count; $i++) {
            $line = "   [$($i + 1)] $($Items[$i].Label.PadRight($pad))"
            if ($Items[$i].Hint) { $line = "$line   $($Items[$i].Hint)" }
            Write-Host $line
        }
        $prompt = "  Your choice (1-$count)"
        if ($EmptyKeepsSelected) { $prompt = "$prompt, Enter = $($Items[$Selected].Label)" }
        while ($true) {
            $answer = "$(Read-Host $prompt)".Trim().ToLowerInvariant()
            if (-not $answer) {
                if ($EmptyKeepsSelected) { return $Items[$Selected].Key }
                return $null
            }
            if (@('q', 'quit', 'exit') -contains $answer) { return $null }
            for ($i = 0; $i -lt $count; $i++) {
                if ($answer -eq [string]($i + 1) -or $answer -eq ([string]$Items[$i].Key).ToLowerInvariant() -or $answer -eq $Items[$i].Label.ToLowerInvariant()) {
                    return $Items[$i].Key
                }
            }
            Write-PfpsWarn "Please enter a number from 1 to $count."
        }
    }

    $height = $count + 3          # title, items, empty line, key help
    $index = $Selected
    $result = $null
    $done = $false
    $top = -1
    $width = 40
    $cursorWas = $true
    try { $cursorWas = [Console]::CursorVisible; [Console]::CursorVisible = $false } catch { }
    try {
        while (-not $done) {
            $width = [Math]::Max(20, [Math]::Min([Console]::WindowWidth, [Console]::BufferWidth) - 1)
            if ($top -ge 0) { try { [Console]::SetCursorPosition(0, $top) } catch { $top = -1 } }
            Write-PfpsMenuLine "  $Title" '' $true $width
            for ($i = 0; $i -lt $count; $i++) {
                $mark = ' '
                if ($i -eq $index) { $mark = $g.Sel }
                Write-PfpsMenuLine "  $mark $($Items[$i].Label.PadRight($pad))" ([string]$Items[$i].Hint) ($i -eq $index) $width
            }
            Write-PfpsMenuLine '' '' $false $width
            Write-PfpsMenuLine '' "$($g.Up)/$($g.Down) move   Enter select   Esc cancel" $false $width
            # Worked out after the first draw, because drawing may have scrolled the window.
            if ($top -lt 0) { $top = [Math]::Max(0, [Console]::CursorTop - $height) }

            $key = [Console]::ReadKey($true)
            $char = ([string]$key.KeyChar).ToLowerInvariant()
            if ($key.Key -eq [ConsoleKey]::UpArrow -or $char -eq 'k' -or $char -eq 'w') { $index = ($index + $count - 1) % $count }
            elseif ($key.Key -eq [ConsoleKey]::DownArrow -or $char -eq 'j' -or $char -eq 's') { $index = ($index + 1) % $count }
            elseif ($key.Key -eq [ConsoleKey]::Home) { $index = 0 }
            elseif ($key.Key -eq [ConsoleKey]::End) { $index = $count - 1 }
            elseif ($key.Key -eq [ConsoleKey]::Enter) { $result = $Items[$index].Key; $done = $true }
            elseif ($key.Key -eq [ConsoleKey]::Escape -or $char -eq 'q') { $done = $true }
            elseif ($char -match '^[1-9]$' -and [int]$char -le $count) { $index = [int]$char - 1; $result = $Items[$index].Key; $done = $true }
        }

        # Collapse the menu to one line that shows the answer.
        try {
            $answer = 'cancelled'
            if ($null -ne $result) { $answer = $Items[$index].Label }
            [Console]::SetCursorPosition(0, $top)
            Write-Host "  $Title  " -NoNewline
            Write-Host $answer.PadRight([Math]::Max(0, $width - $Title.Length - 4)) -ForegroundColor Cyan
            for ($i = 1; $i -lt $height; $i++) { Write-Host (''.PadRight($width)) }
            [Console]::SetCursorPosition(0, $top + 1)
        }
        catch { }
    }
    finally {
        try { [Console]::CursorVisible = $cursorWas } catch { }
    }
    return $result
}

# ---------------------------------------------------------------------------
# File helpers
# ---------------------------------------------------------------------------
function Get-PfpsFileText {
    param([string]$Path)
    return $script:PfpsEnc.GetString([System.IO.File]::ReadAllBytes($Path))
}

function Set-PfpsFileText {
    param([string]$Path, [string]$Text)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($item -and $item.IsReadOnly) {
            $item.IsReadOnly = $false
            Write-PfpsWarn "$Path was read-only. The flag was removed so the file can be updated."
        }
        $tmp = "$Path.patronfps.tmp"
        [System.IO.File]::WriteAllBytes($tmp, $script:PfpsEnc.GetBytes($Text))
        Move-Item -LiteralPath $tmp -Destination $Path -Force
    }
    catch [System.UnauthorizedAccessException] {
        throw "No write access to $Path. Close Deadlock, then run PowerShell as administrator and try again."
    }
}

function Get-PfpsEol {
    param([string]$Text)
    if ($Text.Contains("`r`n")) { return "`r" }
    return ''
}

# ---------------------------------------------------------------------------
# Locating Steam, Deadlock and video.txt
# ---------------------------------------------------------------------------
function Get-PfpsSteamPath {
    param([string]$Override)
    if ($Override) {
        if (Test-Path -LiteralPath $Override) { return (Resolve-Path -LiteralPath $Override).Path }
        throw "Steam folder not found: $Override"
    }
    $candidates = @(
        @{ Key = 'HKCU:\Software\Valve\Steam'; Name = 'SteamPath' },
        @{ Key = 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam'; Name = 'InstallPath' },
        @{ Key = 'HKLM:\SOFTWARE\Valve\Steam'; Name = 'InstallPath' }
    )
    foreach ($c in $candidates) {
        try {
            $value = (Get-ItemProperty -Path $c.Key -Name $c.Name -ErrorAction Stop).($c.Name)
            if ($value) {
                $value = $value -replace '/', '\'
                if (Test-Path -LiteralPath $value) { return (Resolve-Path -LiteralPath $value).Path }
            }
        }
        catch { }
    }
    foreach ($p in @("${env:ProgramFiles(x86)}\Steam", "$env:ProgramFiles\Steam")) {
        if ($p -and (Test-Path -LiteralPath (Join-Path $p 'steamapps'))) { return $p }
    }
    return $null
}

function Get-PfpsLibraries {
    param([string]$Steam)
    $libs = New-Object 'System.Collections.Generic.List[string]'
    if (-not $Steam) { return @() }
    $libs.Add($Steam)
    $vdf = Join-Path $Steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        $text = [System.IO.File]::ReadAllText($vdf)
        foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
            $p = $m.Groups[1].Value -replace '\\\\', '\'
            if ($p -and (Test-Path -LiteralPath $p)) {
                $full = (Resolve-Path -LiteralPath $p).Path
                $known = $false
                foreach ($l in $libs) { if ($l.TrimEnd('\') -ieq $full.TrimEnd('\')) { $known = $true } }
                if (-not $known) { $libs.Add($full) }
            }
        }
    }
    return $libs.ToArray()
}

function Resolve-PfpsGameInfo {
    # Accepts the Deadlock folder, its game or citadel subfolder, or gameinfo.gi itself.
    param([string]$Path)
    if (-not $Path) { return $null }
    $Path = $Path.Trim().Trim('"')
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $full = (Resolve-Path -LiteralPath $Path).Path
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        if ((Split-Path -Leaf $full) -ieq 'gameinfo.gi') { return $full }
        return $null
    }
    foreach ($rel in @('game\citadel\gameinfo.gi', 'citadel\gameinfo.gi', 'gameinfo.gi')) {
        $candidate = Join-Path $full $rel
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Find-PfpsGameInfo {
    param([string]$Steam)
    foreach ($lib in (Get-PfpsLibraries $Steam)) {
        $apps = Join-Path $lib 'steamapps'
        $dirs = New-Object 'System.Collections.Generic.List[string]'
        $manifest = Join-Path $apps "appmanifest_$($script:PfpsAppId).acf"
        if (Test-Path -LiteralPath $manifest) {
            $m = [regex]::Match([System.IO.File]::ReadAllText($manifest), '"installdir"\s+"([^"]+)"')
            if ($m.Success) { $dirs.Add($m.Groups[1].Value) }
        }
        if (-not $dirs.Contains('Deadlock')) { $dirs.Add('Deadlock') }
        foreach ($d in $dirs) {
            $found = Resolve-PfpsGameInfo (Join-Path (Join-Path $apps 'common') $d)
            if ($found) { return $found }
        }
    }
    return $null
}

function Get-PfpsVideoFiles {
    # Current builds keep video.txt per Steam account under userdata; older builds
    # (and gameinfo.gi files without UserSettingsPathID) use citadel\cfg.
    param([string]$Steam, [string]$Citadel)
    $files = New-Object 'System.Collections.Generic.List[string]'
    if ($Steam) {
        $userdata = Join-Path $Steam 'userdata'
        if (Test-Path -LiteralPath $userdata) {
            foreach ($account in (Get-ChildItem -LiteralPath $userdata -Directory -ErrorAction SilentlyContinue)) {
                $f = Join-Path $account.FullName "$($script:PfpsAppId)\local\cfg\video.txt"
                if (Test-Path -LiteralPath $f -PathType Leaf) { $files.Add($f) }
            }
        }
    }
    $legacy = Join-Path $Citadel 'cfg\video.txt'
    if (Test-Path -LiteralPath $legacy -PathType Leaf) { $files.Add($legacy) }
    return $files.ToArray()
}

# ---------------------------------------------------------------------------
# KeyValues scanning
# ---------------------------------------------------------------------------
function Get-PfpsTokens {
    # Returns the tokens of one line: @{ Brace = $true/$false; Text = '...' }
    param([string]$Line)
    $out = New-Object 'System.Collections.Generic.List[object]'
    foreach ($m in $script:PfpsTokenRx.Matches($Line)) {
        if ($m.Value.StartsWith('//')) { break }
        if ($m.Groups[2].Success) { $out.Add(@{ Brace = $true; Text = $m.Value }) }
        elseif ($m.Groups[1].Success) { $out.Add(@{ Brace = $false; Text = $m.Groups[1].Value }) }
        else { $out.Add(@{ Brace = $false; Text = $m.Groups[3].Value }) }
    }
    return , $out
}

function Get-PfpsIndex {
    # Maps every section and every key/value line of a KeyValues file to line numbers.
    param([string[]]$Lines)
    $pairs = @{}
    $sections = @{}
    $names = New-Object 'System.Collections.Generic.List[string]'
    $open = New-Object 'System.Collections.Generic.List[object]'
    $root = $null
    $pendingText = $null
    $pendingLine = -1
    for ($i = 0; $i -lt $Lines.Length; $i++) {
        $line = $Lines[$i]
        if ($line.Trim().Length -eq 0) { continue }
        $tokens = Get-PfpsTokens $line
        $count = $tokens.Count
        foreach ($t in $tokens) {
            if ($t.Brace) {
                if ($t.Text -eq '{') {
                    if ($null -ne $pendingText) { $names.Add($pendingText) } else { $names.Add('') }
                    $path = ($names -join '/').ToLowerInvariant()
                    $section = [pscustomobject]@{ Path = $path; Open = $i; Close = -1 }
                    $open.Add($section)
                    if (-not $sections.ContainsKey($path)) { $sections[$path] = $section }
                    if ($null -eq $root) { $root = $path }
                }
                elseif ($open.Count -gt 0) {
                    $open[$open.Count - 1].Close = $i
                    $open.RemoveAt($open.Count - 1)
                    $names.RemoveAt($names.Count - 1)
                }
                $pendingText = $null
            }
            elseif ($null -eq $pendingText) {
                $pendingText = $t.Text
                $pendingLine = $i
            }
            else {
                $id = (($names -join '/') + '|' + $pendingText).ToLowerInvariant()
                if (-not $pairs.ContainsKey($id)) { $pairs[$id] = New-Object 'System.Collections.Generic.List[object]' }
                $pairs[$id].Add([pscustomobject]@{
                        Line   = $i
                        Value  = $t.Text
                        Simple = ($pendingLine -eq $i -and $count -eq 2)
                    })
                $pendingText = $null
            }
        }
    }
    return [pscustomobject]@{ Root = $root; Sections = $sections; Pairs = $pairs }
}

# ---------------------------------------------------------------------------
# Presets
# ---------------------------------------------------------------------------
function Get-PfpsSourceText {
    param([string]$Base, [string]$RelativePath)
    if ($Base -match '^https?://') {
        $url = $Base.TrimEnd('/') + '/' + $RelativePath
        try {
            $response = Invoke-WebRequest -Uri $url -UseBasicParsing
        }
        catch {
            throw "Download failed: $url ($($_.Exception.Message))"
        }
        $content = $response.Content
        if ($content -is [byte[]]) { $content = [System.Text.Encoding]::UTF8.GetString($content) }
        return [string]$content
    }
    $file = Join-Path $Base ($RelativePath -replace '/', '\')
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Preset file not found: $file" }
    return [System.IO.File]::ReadAllText($file)
}

function ConvertFrom-PfpsOverlay {
    # Parses a presets/*/gameinfo.cfg file into Path/Key/Value entries.
    param([string]$Text, [string]$Name)
    $items = New-Object 'System.Collections.Generic.List[object]'
    $names = New-Object 'System.Collections.Generic.List[string]'
    $pending = $null
    $lineNo = 0
    foreach ($raw in ($Text -split "`r?`n")) {
        $lineNo++
        foreach ($t in (Get-PfpsTokens $raw)) {
            if ($t.Brace) {
                if ($t.Text -eq '{') {
                    if ($null -eq $pending) { throw "${Name}:$lineNo - '{' without a section name" }
                    $names.Add($pending)
                }
                else {
                    if ($names.Count -eq 0 -or $null -ne $pending) { throw "${Name}:$lineNo - unexpected '}'" }
                    $names.RemoveAt($names.Count - 1)
                }
                $pending = $null
            }
            elseif ($null -eq $pending) {
                $pending = $t.Text
            }
            else {
                if ($names.Count -eq 0) { throw "${Name}:$lineNo - key '$pending' is outside of a section" }
                if ($pending -notmatch '^[A-Za-z0-9_.]+$') { throw "${Name}:$lineNo - invalid key '$pending'" }
                if ($t.Text -notmatch '^[\x20\x21\x23-\x7E]*$') { throw "${Name}:$lineNo - invalid value for '$pending'" }
                $items.Add([pscustomobject]@{ Path = ($names -join '/'); Key = $pending; Value = $t.Text })
                $pending = $null
            }
        }
    }
    if ($names.Count -ne 0 -or $null -ne $pending) { throw "$Name - unbalanced braces or a key without a value" }
    return , $items.ToArray()
}

function ConvertFrom-PfpsVideo {
    # Parses a presets/*/video.cfg file into Key/Value entries.
    param([string]$Text, [string]$Name)
    $items = New-Object 'System.Collections.Generic.List[object]'
    $lineNo = 0
    foreach ($raw in ($Text -split "`r?`n")) {
        $lineNo++
        $tokens = Get-PfpsTokens $raw
        if ($tokens.Count -eq 0) { continue }
        if ($tokens.Count -ne 2 -or $tokens[0].Brace -or $tokens[1].Brace) { throw "${Name}:$lineNo - expected: `"setting.name`" `"value`"" }
        $key = $tokens[0].Text
        $value = $tokens[1].Text
        if ($key -notmatch '^setting\.[A-Za-z0-9_.]+$') { throw "${Name}:$lineNo - invalid key '$key'" }
        if ($value -notmatch '^[\x20\x21\x23-\x7E]*$') { throw "${Name}:$lineNo - invalid value for '$key'" }
        $items.Add([pscustomobject]@{ Key = $key; Value = $value })
    }
    return , $items.ToArray()
}

function Merge-PfpsEntries {
    # Later lists win; an overridden entry keeps its original position.
    param([object[]]$Lists, [scriptblock]$Id)
    $merged = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($list in $Lists) {
        foreach ($entry in $list) {
            $key = (& $Id $entry).ToLowerInvariant()
            $merged[$key] = $entry
        }
    }
    return , @($merged.Values)
}

function Get-PfpsPreset {
    param([string]$Name, [string]$Base)
    $gi = @()
    $video = @()
    foreach ($layer in @('common', $Name)) {
        $rel = "presets/$layer/gameinfo.cfg"
        $gi += , (ConvertFrom-PfpsOverlay (Get-PfpsSourceText $Base $rel) $rel)
        $rel = "presets/$layer/video.cfg"
        $video += , (ConvertFrom-PfpsVideo (Get-PfpsSourceText $Base $rel) $rel)
    }
    $overrides = Merge-PfpsEntries $gi { param($e) "$($e.Path)|$($e.Key)" }
    $settings = Merge-PfpsEntries $video { param($e) $e.Key }
    if ($overrides.Count -eq 0 -or $settings.Count -eq 0) { throw "Preset '$Name' is empty." }
    return [pscustomobject]@{ Name = $Name; Overrides = $overrides; Settings = $settings }
}

# ---------------------------------------------------------------------------
# gameinfo.gi patching
# ---------------------------------------------------------------------------
function Remove-PfpsMarkers {
    # Undoes everything Add-PfpsOverrides did. Exact inverse, byte for byte.
    param([string[]]$Lines)
    $out = New-Object 'System.Collections.Generic.List[string]'
    $touched = 0
    foreach ($line in $Lines) {
        $m = $script:PfpsOrigRx.Match($line)
        if ($m.Success) {
            $out.Add($m.Groups[1].Value + $m.Groups[2].Value)
            $touched++
        }
        elseif ($line.Contains($script:PfpsMarker)) {
            $touched++
        }
        else {
            $out.Add($line)
        }
    }
    return [pscustomobject]@{ Lines = $out.ToArray(); Touched = $touched }
}

function Add-PfpsOverrides {
    # Sets every override in the given gameinfo.gi lines.
    #  - key already present in its section: the original line is commented out
    #    (kept, so it can be restored) and the new value is written below it
    #  - key not present: appended at the end of the section
    param([string[]]$Lines, [object[]]$Overrides, [string]$Header, [string]$Eol)
    $index = Get-PfpsIndex $Lines
    $disable = @{}
    $after = @{}
    $before = @{}
    $stats = [pscustomobject]@{ Changed = 0; Added = 0; Same = 0; Skipped = (New-Object 'System.Collections.Generic.List[string]') }

    foreach ($o in $Overrides) {
        $sectionPath = ("$($index.Root)/$($o.Path)").ToLowerInvariant()
        if (-not $index.Sections.ContainsKey($sectionPath)) {
            $stats.Skipped.Add("$($o.Path)/$($o.Key): this gameinfo.gi has no '$($o.Path)' section")
            continue
        }
        $section = $index.Sections[$sectionPath]
        $newLine = "`"$($o.Key)`"`t`t`"$($o.Value)`"`t$($script:PfpsMarker)$Eol"
        $id = ("$sectionPath|$($o.Key)").ToLowerInvariant()
        if ($index.Pairs.ContainsKey($id)) {
            $hits = $index.Pairs[$id]
            $complex = $false
            foreach ($h in $hits) { if (-not $h.Simple) { $complex = $true } }
            if ($complex) {
                $stats.Skipped.Add("$($o.Path)/$($o.Key): existing entry is not a plain one-line value")
                continue
            }
            if ($hits.Count -eq 1 -and $hits[0].Value -ceq $o.Value) {
                $stats.Same++
                continue
            }
            foreach ($h in $hits) { $disable[$h.Line] = $true }
            $first = $hits[0].Line
            $indent = [regex]::Match($Lines[$first], '^[ \t]*').Value
            if (-not $after.ContainsKey($first)) { $after[$first] = New-Object 'System.Collections.Generic.List[string]' }
            $after[$first].Add($indent + $newLine)
            $stats.Changed++
        }
        else {
            if ($section.Close -le $section.Open) {
                $stats.Skipped.Add("$($o.Path)/$($o.Key): section '$($o.Path)' is not laid out over several lines")
                continue
            }
            $close = $section.Close
            $indent = [regex]::Match($Lines[$close], '^[ \t]*').Value + "`t"
            if (-not $before.ContainsKey($close)) {
                $before[$close] = New-Object 'System.Collections.Generic.List[string]'
                $before[$close].Add("$indent$($script:PfpsMarker) $Header$Eol")
            }
            $before[$close].Add($indent + $newLine)
            $stats.Added++
        }
    }

    $out = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $Lines.Length; $i++) {
        if ($before.ContainsKey($i)) { $out.AddRange($before[$i]) }
        if ($disable.ContainsKey($i)) {
            $indent = [regex]::Match($Lines[$i], '^[ \t]*').Value
            $out.Add($indent + $script:PfpsOrigPrefix + $Lines[$i].Substring($indent.Length))
        }
        else {
            $out.Add($Lines[$i])
        }
        if ($after.ContainsKey($i)) { $out.AddRange($after[$i]) }
    }
    return [pscustomobject]@{ Lines = $out.ToArray(); Stats = $stats }
}

function Get-PfpsInstalled {
    # Reads preset and version from the marker header inside gameinfo.gi.
    param([string]$Text)
    $m = $script:PfpsHeaderRx.Match($Text)
    if ($m.Success) {
        $fov = 'default'
        if ($m.Groups[3].Success) { $fov = $m.Groups[3].Value }
        return [pscustomobject]@{ Preset = $m.Groups[1].Value; Version = $m.Groups[2].Value; Fov = $fov }
    }
    if ($Text.Contains($script:PfpsMarker) -or $Text.Contains($script:PfpsOrigPrefix)) {
        return [pscustomobject]@{ Preset = 'unknown'; Version = 'unknown'; Fov = 'default' }
    }
    return $null
}

# ---------------------------------------------------------------------------
# video.txt patching
# ---------------------------------------------------------------------------
function Update-PfpsVideoText {
    # Sets the given settings; returns the new text and what each key was before.
    param([string]$Text, [object[]]$Settings)
    $eol = Get-PfpsEol $Text
    $lines = $Text.Split("`n")
    $wanted = @{}
    foreach ($s in $Settings) { $wanted[$s.Key.ToLowerInvariant()] = $s }
    $seen = @{}
    $undo = New-Object 'System.Collections.Generic.List[object]'
    $changed = 0
    $closeLine = -1
    for ($i = 0; $i -lt $lines.Length; $i++) {
        if ($lines[$i].Trim() -eq '}') { $closeLine = $i }
        $m = $script:PfpsVideoRx.Match($lines[$i])
        if (-not $m.Success) { continue }
        $key = $m.Groups[2].Value.ToLowerInvariant()
        if (-not $wanted.ContainsKey($key)) { continue }
        $new = $wanted[$key].Value
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $undo.Add([pscustomobject]@{ key = $wanted[$key].Key; old = $m.Groups[4].Value })
        }
        if ($m.Groups[4].Value -cne $new) {
            $lines[$i] = $m.Groups[1].Value + '"' + $m.Groups[2].Value + '"' + $m.Groups[3].Value + '"' + $new + '"' + $m.Groups[5].Value
            $changed++
        }
    }
    if ($closeLine -lt 0) { throw 'video.txt has no closing brace - it does not look like a Deadlock video.txt.' }

    $out = New-Object 'System.Collections.Generic.List[string]'
    $added = 0
    for ($i = 0; $i -lt $lines.Length; $i++) {
        if ($i -eq $closeLine) {
            foreach ($s in $Settings) {
                if ($seen.ContainsKey($s.Key.ToLowerInvariant())) { continue }
                $out.Add("`t`"$($s.Key)`"`t`t`"$($s.Value)`"$eol")
                $undo.Add([pscustomobject]@{ key = $s.Key; old = $null })
                $added++
            }
        }
        $out.Add($lines[$i])
    }
    return [pscustomobject]@{ Text = ($out -join "`n"); Undo = $undo.ToArray(); Changed = $changed; Added = $added }
}

function Restore-PfpsVideoText {
    # Puts every key PatronFPS touched back to its recorded value (or removes it).
    param([string]$Text, [object[]]$Undo)
    $map = @{}
    foreach ($u in $Undo) { $map[([string]$u.key).ToLowerInvariant()] = $u }
    $out = New-Object 'System.Collections.Generic.List[string]'
    $reverted = 0
    foreach ($line in $Text.Split("`n")) {
        $m = $script:PfpsVideoRx.Match($line)
        if ($m.Success -and $map.ContainsKey($m.Groups[2].Value.ToLowerInvariant())) {
            $u = $map[$m.Groups[2].Value.ToLowerInvariant()]
            $reverted++
            if ($null -eq $u.old) { continue }
            $out.Add($m.Groups[1].Value + '"' + $m.Groups[2].Value + '"' + $m.Groups[3].Value + '"' + [string]$u.old + '"' + $m.Groups[5].Value)
        }
        else {
            $out.Add($line)
        }
    }
    return [pscustomobject]@{ Text = ($out -join "`n"); Reverted = $reverted }
}

# ---------------------------------------------------------------------------
# Light fix: VPK archives and the texture patch
# ---------------------------------------------------------------------------
function Read-PfpsVpkDirectory {
    # Lists the entries of one folder + extension inside a VPK (v1 or v2).
    # Only the directory tree is read, so this is cheap even for the game's pak01.
    param([string]$Path, [string]$Extension, [string]$Directory)
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $reader = New-Object System.IO.BinaryReader($fs)
        if ($reader.ReadUInt32() -ne 0x55aa1234) { throw "$Path is not a VPK archive." }
        $version = $reader.ReadUInt32()
        $treeSize = [int]$reader.ReadUInt32()
        $headerSize = 12
        if ($version -eq 2) { [void]$reader.ReadBytes(16); $headerSize = 28 }
        elseif ($version -ne 1) { throw "$Path has an unsupported VPK version ($version)." }
        $tree = $reader.ReadBytes($treeSize)
        if ($tree.Length -ne $treeSize) { throw "$Path is truncated." }
    }
    finally { $fs.Dispose() }

    $utf8 = [System.Text.Encoding]::UTF8
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $pos = 0
    while ($pos -lt $treeSize) {
        $end = [Array]::IndexOf($tree, [byte]0, $pos)
        if ($end -lt 0) { throw "$Path has a damaged directory." }
        if ($end -eq $pos) { break }
        $ext = $utf8.GetString($tree, $pos, $end - $pos)
        $pos = $end + 1
        while ($true) {
            $end = [Array]::IndexOf($tree, [byte]0, $pos)
            if ($end -lt 0) { throw "$Path has a damaged directory." }
            if ($end -eq $pos) { $pos++; break }
            $dir = $utf8.GetString($tree, $pos, $end - $pos)
            $pos = $end + 1
            $wanted = ($ext -eq $Extension -and $dir -eq $Directory)
            while ($true) {
                $end = [Array]::IndexOf($tree, [byte]0, $pos)
                if ($end -lt 0) { throw "$Path has a damaged directory." }
                if ($end -eq $pos) { $pos++; break }
                if ($end + 19 -gt $treeSize) { throw "$Path has a damaged directory." }
                $preload = [System.BitConverter]::ToUInt16($tree, $end + 5)
                if ($wanted) {
                    $name = $utf8.GetString($tree, $pos, $end - $pos)
                    $preloadBytes = [byte[]]::new($preload)
                    [Array]::Copy($tree, $end + 19, $preloadBytes, 0, $preload)
                    $full = "$name.$ext"
                    if ($dir -ne ' ') { $full = "$dir/$name.$ext" }
                    $entries.Add([pscustomobject]@{
                            Path      = $full
                            Name      = $name
                            Crc       = [System.BitConverter]::ToUInt32($tree, $end + 1)
                            Archive   = [System.BitConverter]::ToUInt16($tree, $end + 7)
                            Offset    = [System.BitConverter]::ToUInt32($tree, $end + 9)
                            Length    = [int][System.BitConverter]::ToUInt32($tree, $end + 13)
                            Preload   = $preloadBytes
                            DataStart = $headerSize + $treeSize
                            VpkPath   = $Path
                        })
                }
                $pos = $end + 19 + $preload
            }
        }
    }
    return $entries.ToArray()
}

function Get-PfpsCrc32 {
    # .NET Framework has no public CRC-32, but its zip writer computes one: store the
    # bytes uncompressed in an in-memory zip and read the CRC from the central directory.
    param([byte[]]$Bytes)
    Add-Type -AssemblyName System.IO.Compression
    $stream = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive($stream, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    $entry = $zip.CreateEntry('x', [System.IO.Compression.CompressionLevel]::NoCompression).Open()
    $entry.Write($Bytes, 0, $Bytes.Length)
    $entry.Dispose()
    $zip.Dispose()
    $z = $stream.ToArray()
    for ($i = $z.Length - 46; $i -ge 0; $i--) {
        if ($z[$i] -eq 0x50 -and $z[$i + 1] -eq 0x4b -and $z[$i + 2] -eq 1 -and $z[$i + 3] -eq 2) {
            return [System.BitConverter]::ToUInt32($z, $i + 16)
        }
    }
    throw 'CRC-32 could not be computed.'
}

function Read-PfpsVpkEntry {
    # Returns the bytes of one entry and checks them against the CRC in the directory.
    param($Entry)
    $buffer = [byte[]]::new($Entry.Preload.Length + $Entry.Length)
    [Array]::Copy($Entry.Preload, 0, $buffer, 0, $Entry.Preload.Length)
    if ($Entry.Length -gt 0) {
        $file = $Entry.VpkPath
        $position = [long]$Entry.DataStart + [long]$Entry.Offset
        if ($Entry.Archive -ne 0x7fff) {
            $file = $Entry.VpkPath -replace '_dir\.vpk$', ('_{0:d3}.vpk' -f [int]$Entry.Archive)
            $position = [long]$Entry.Offset
        }
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "$(Split-Path -Leaf $file) is missing." }
        $fs = [System.IO.File]::Open($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $fs.Position = $position
            $done = 0
            while ($done -lt $Entry.Length) {
                $read = $fs.Read($buffer, $Entry.Preload.Length + $done, $Entry.Length - $done)
                if ($read -le 0) { throw "$(Split-Path -Leaf $file) is truncated." }
                $done += $read
            }
        }
        finally { $fs.Dispose() }
    }
    if ((Get-PfpsCrc32 $buffer) -ne $Entry.Crc) { throw "$($Entry.Path) failed its checksum (is Steam updating the game?)." }
    return , $buffer
}

function Convert-PfpsTextureNoLod {
    # Takes a compiled texture (.vtex_c) and returns it with the NO_LOD flag set and
    # only its largest mip level. The engine then always uses the full-size image,
    # whatever r_texture_stream_mip_bias says. Everything else stays as Valve built it.
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 64) { throw 'texture file is too small' }
    $headerSize = [int][System.BitConverter]::ToUInt32($Bytes, 0)
    $blockOffset = [int][System.BitConverter]::ToUInt32($Bytes, 8)
    $blockCount = [int][System.BitConverter]::ToUInt32($Bytes, 12)
    $data = -1
    $p = 8 + $blockOffset
    for ($i = 0; $i -lt $blockCount -and $p + 12 -le $Bytes.Length; $i++) {
        if ([System.Text.Encoding]::ASCII.GetString($Bytes, $p, 4) -eq 'DATA') { $data = $p + 4 + [int][System.BitConverter]::ToUInt32($Bytes, $p + 4) }
        $p += 12
    }
    if ($data -lt 0 -or $data + 40 -gt $headerSize -or $headerSize -gt $Bytes.Length) { throw 'unexpected texture layout' }
    if ([System.BitConverter]::ToUInt16($Bytes, $data) -ne 1) { throw 'unexpected texture version' }
    $flags = [System.BitConverter]::ToUInt16($Bytes, $data + 2)
    $width = [System.BitConverter]::ToUInt16($Bytes, $data + 20)
    $height = [System.BitConverter]::ToUInt16($Bytes, $data + 22)
    $depth = [System.BitConverter]::ToUInt16($Bytes, $data + 24)
    $format = [int]$Bytes[$data + 26]
    $mips = [int]$Bytes[$data + 27]
    # 0x10 cube, 0x20 volume, 0x40 array
    if ($depth -ne 1 -or ($flags -band 0x70) -ne 0) { throw 'texture is not a plain 2D texture' }
    if (-not $script:PfpsVtexBlockBytes.ContainsKey($format)) { throw "texture format $format is not supported" }
    $blockBytes = $script:PfpsVtexBlockBytes[$format]

    # Mip levels are stored smallest first. Make sure the file is laid out the way
    # this patch assumes before cutting anything off.
    $total = 0
    $largest = 0
    for ($level = 0; $level -lt $mips; $level++) {
        $w = [Math]::Max(1, $width -shr $level)
        $h = [Math]::Max(1, $height -shr $level)
        $size = [int]([Math]::Ceiling($w / 4) * [Math]::Ceiling($h / 4) * $blockBytes)
        if ($level -eq 0) { $largest = $size }
        $total += $size
    }
    if ($mips -lt 1 -or $total -ne ($Bytes.Length - $headerSize)) { throw 'texture data has an unexpected size' }

    $out = [byte[]]::new($headerSize + $largest)
    [Array]::Copy($Bytes, 0, $out, 0, $headerSize)
    [Array]::Copy($Bytes, $Bytes.Length - $largest, $out, $headerSize, $largest)
    $flags = $flags -bor 0x8
    $out[$data + 2] = [byte]($flags -band 0xff)
    $out[$data + 3] = [byte](($flags -shr 8) -band 0xff)
    $out[$data + 27] = 1
    return , $out
}

function New-PfpsVpkBytes {
    # Builds a single-file VPK v2 from an ordered dictionary: path -> byte[].
    param([System.Collections.Specialized.OrderedDictionary]$Files)
    $groups = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($path in $Files.Keys) {
        $dot = $path.LastIndexOf('.')
        $slash = $path.LastIndexOf('/')
        if ($dot -le $slash + 1) { throw "invalid VPK path '$path'" }
        $ext = $path.Substring($dot + 1)
        $dir = ' '
        if ($slash -ge 0) { $dir = $path.Substring(0, $slash) }
        $name = $path.Substring($slash + 1, $dot - $slash - 1)
        if (-not $groups.Contains($ext)) { $groups[$ext] = New-Object System.Collections.Specialized.OrderedDictionary }
        if (-not $groups[$ext].Contains($dir)) { $groups[$ext][$dir] = New-Object 'System.Collections.Generic.List[object]' }
        $groups[$ext][$dir].Add(@{ Name = $name; Bytes = [byte[]]$Files[$path] })
    }

    $utf8 = [System.Text.Encoding]::UTF8
    $treeStream = New-Object System.IO.MemoryStream
    $tree = New-Object System.IO.BinaryWriter($treeStream)
    $dataStream = New-Object System.IO.MemoryStream
    foreach ($ext in $groups.Keys) {
        $tree.Write([byte[]]$utf8.GetBytes($ext)); $tree.Write([byte]0)
        foreach ($dir in $groups[$ext].Keys) {
            $tree.Write([byte[]]$utf8.GetBytes($dir)); $tree.Write([byte]0)
            foreach ($file in $groups[$ext][$dir]) {
                $tree.Write([byte[]]$utf8.GetBytes($file.Name)); $tree.Write([byte]0)
                $tree.Write([uint32](Get-PfpsCrc32 $file.Bytes))
                $tree.Write([uint16]0)                       # preload bytes
                $tree.Write([uint16]0x7fff)                  # data lives in this file
                $tree.Write([uint32]$dataStream.Length)      # offset
                $tree.Write([uint32]$file.Bytes.Length)
                $tree.Write([uint16]0xffff)
                $dataStream.Write($file.Bytes, 0, $file.Bytes.Length)
            }
            $tree.Write([byte]0)
        }
        $tree.Write([byte]0)
    }
    $tree.Write([byte]0)
    $tree.Flush()
    $treeBytes = $treeStream.ToArray()
    $dataBytes = $dataStream.ToArray()

    $outStream = New-Object System.IO.MemoryStream
    $out = New-Object System.IO.BinaryWriter($outStream)
    $out.Write([uint32]0x55aa1234)
    $out.Write([uint32]2)
    $out.Write([uint32]$treeBytes.Length)
    $out.Write([uint32]$dataBytes.Length)
    $out.Write([uint32]0)      # archive MD5 section
    $out.Write([uint32]48)     # checksum section
    $out.Write([uint32]0)      # signature section
    $out.Write([byte[]]$treeBytes)
    $out.Write([byte[]]$dataBytes)
    $out.Flush()
    # Checksums: MD5 of the tree, of the (empty) archive MD5 section, and of everything so far.
    $sums = [byte[]]::new(48)
    try {
        $md5 = [System.Security.Cryptography.MD5]::Create()
        [Array]::Copy($md5.ComputeHash($treeBytes), 0, $sums, 0, 16)
        [Array]::Copy($md5.ComputeHash([byte[]]::new(0)), 0, $sums, 16, 16)
        $out.Write($sums, 0, 32)
        $out.Flush()
        $whole = $md5.ComputeHash($outStream.ToArray())
        $out.Write([byte[]]$whole)
    }
    catch {
        # MD5 is unavailable on FIPS-restricted systems; the game does not need the checksums.
        $outStream.SetLength(28 + $treeBytes.Length + $dataBytes.Length)
        $outStream.Position = $outStream.Length
        $out.Write([byte[]]::new(48))
    }
    $out.Flush()
    return , $outStream.ToArray()
}

function New-PfpsLightFix {
    # Builds the light-fix VPK in memory from the game's own pak01 archive.
    param([string]$Citadel)
    $pak = Join-Path $Citadel 'pak01_dir.vpk'
    if (-not (Test-Path -LiteralPath $pak -PathType Leaf)) { throw 'pak01_dir.vpk was not found in the game folder' }
    $textures = @(Read-PfpsVpkDirectory -Path $pak -Extension 'vtex_c' -Directory $script:PfpsLightDir | Where-Object { $_.Name -match $script:PfpsLightNameRx })
    if ($textures.Count -eq 0) { throw "the Sinner's Sacrifice light texture was not found in the game files" }
    $files = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($t in $textures) { $files[$t.Path] = [byte[]](Convert-PfpsTextureNoLod (Read-PfpsVpkEntry $t)) }
    $note = @(
        "PatronFPS light fix (PatronFPS $($script:PfpsVersion)) - https://github.com/$($script:PfpsRepo)",
        '',
        'Built on this PC by the PatronFPS installer from your own Deadlock files.',
        'It keeps the lights on Sinner''s Sacrifice working when textures are blurred',
        'with r_texture_stream_mip_bias.',
        '',
        'Contents: the texture(s) below, copied from pak01 with two changes - the',
        '"no LOD" flag is set and only the largest mip level is kept.',
        ''
    ) + @($files.Keys | ForEach-Object { "  $_" }) + @('', 'To remove it, run the PatronFPS installer and choose Uninstall.', '')
    $files["$($script:PfpsLightMarker).txt"] = [System.Text.Encoding]::ASCII.GetBytes(($note -join "`r`n"))
    return [pscustomobject]@{ Bytes = [byte[]](New-PfpsVpkBytes $files); Textures = @($textures | ForEach-Object { $_.Path }) }
}

function Get-PfpsLightFixFiles {
    # VPKs in citadel\addons that were built by PatronFPS (recognised by the note inside).
    param([string]$Citadel)
    $found = New-Object 'System.Collections.Generic.List[string]'
    $addons = Join-Path $Citadel 'addons'
    if (Test-Path -LiteralPath $addons) {
        foreach ($f in (Get-ChildItem -LiteralPath $addons -Filter 'pak*_dir.vpk' -File -ErrorAction SilentlyContinue)) {
            try {
                $own = @(Read-PfpsVpkDirectory -Path $f.FullName -Extension 'txt' -Directory ' ' | Where-Object { $_.Name -eq $script:PfpsLightMarker })
                if ($own.Count -gt 0) { $found.Add($f.FullName) }
            }
            catch { }
        }
    }
    return $found.ToArray()
}

function Get-PfpsFreeAddonSlot {
    param([string]$Citadel)
    $addons = Join-Path $Citadel 'addons'
    for ($n = 1; $n -le 99; $n++) {
        $candidate = Join-Path $addons ('pak{0:d2}_dir.vpk' -f $n)
        if (-not (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw 'citadel\addons has no free pakNN_dir.vpk slot'
}

function Add-PfpsAddonSearchPath {
    # Mods in citadel\addons are only loaded when gameinfo.gi lists that folder
    # ahead of "citadel". Adds the usual modding search paths unless they exist.
    param([string[]]$Lines, [string]$Eol)
    $index = Get-PfpsIndex $Lines
    $section = "$($index.Root)/filesystem/searchpaths"
    if (-not $index.Sections.ContainsKey($section)) { throw 'gameinfo.gi has no FileSystem/SearchPaths section' }
    $games = @()
    if ($index.Pairs.ContainsKey("$section|game")) { $games = $index.Pairs["$section|game"].ToArray() }
    foreach ($g in $games) {
        if ($g.Value -ieq 'citadel/addons') { return [pscustomobject]@{ Lines = $Lines; Added = 0 } }
    }
    $citadel = $games | Where-Object { $_.Simple -and $_.Value -ieq 'citadel' } | Select-Object -First 1
    $core = $games | Where-Object { $_.Simple -and $_.Value -ieq 'core' } | Select-Object -First 1
    if (-not $citadel) { throw "gameinfo.gi has no 'Game citadel' search path" }
    $hasMod = $index.Pairs.ContainsKey("$section|mod")
    $hasWrite = $index.Pairs.ContainsKey("$section|write")

    $insert = @{}
    $indent = [regex]::Match($Lines[$citadel.Line], '^[ \t]*').Value
    $block = New-Object 'System.Collections.Generic.List[string]'
    $block.Add("${indent}Game`t`t`t`tcitadel/addons`t$($script:PfpsMarker)$Eol")
    if (-not $hasMod) { $block.Add("${indent}Mod`t`t`t`t`tcitadel`t$($script:PfpsMarker)$Eol") }
    if (-not $hasWrite) { $block.Add("${indent}Write`t`t`t`tcitadel`t$($script:PfpsMarker)$Eol") }
    $insert[$citadel.Line] = $block
    if ($core -and $core.Line -ne $citadel.Line) {
        $block = New-Object 'System.Collections.Generic.List[string]'
        if (-not $hasMod) { $block.Add("${indent}Mod`t`t`t`t`tcore`t$($script:PfpsMarker)$Eol") }
        if (-not $hasWrite) { $block.Add("${indent}Write`t`t`t`tcore`t$($script:PfpsMarker)$Eol") }
        $insert[$core.Line] = $block
    }
    $out = New-Object 'System.Collections.Generic.List[string]'
    $added = 0
    for ($i = 0; $i -lt $Lines.Length; $i++) {
        if ($insert.ContainsKey($i)) { $out.AddRange($insert[$i]); $added += $insert[$i].Count }
        $out.Add($Lines[$i])
    }
    return [pscustomobject]@{ Lines = $out.ToArray(); Added = $added }
}

# ---------------------------------------------------------------------------
# State and backups (%LOCALAPPDATA%\PatronFPS)
# ---------------------------------------------------------------------------
function Get-PfpsDataDir {
    if ($env:PATRONFPS_HOME) { return $env:PATRONFPS_HOME }
    return (Join-Path $env:LOCALAPPDATA 'PatronFPS')
}

function Get-PfpsState {
    param([string]$DataDir)
    $file = Join-Path $DataDir 'state.json'
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try { return ([System.IO.File]::ReadAllText($file) | ConvertFrom-Json) } catch { return $null }
    }
    return $null
}

function Set-PfpsState {
    param([string]$DataDir, $State)
    if (-not (Test-Path -LiteralPath $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }
    $json = $State | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText((Join-Path $DataDir 'state.json'), $json, (New-Object System.Text.UTF8Encoding($false)))
}

function New-PfpsBackup {
    param([string]$DataDir, [string]$GameInfo, [string[]]$VideoFiles)
    $root = Join-Path $DataDir 'backups'
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $root $stamp
    $n = 1
    while (Test-Path -LiteralPath $dir) { $dir = Join-Path $root "$stamp-$n"; $n++ }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $files = New-Object 'System.Collections.Generic.List[object]'
    Copy-Item -LiteralPath $GameInfo -Destination (Join-Path $dir 'gameinfo.gi')
    $files.Add([pscustomobject]@{ original = $GameInfo; backup = 'gameinfo.gi' })
    $i = 1
    foreach ($v in $VideoFiles) {
        $name = "video-$i.txt"
        Copy-Item -LiteralPath $v -Destination (Join-Path $dir $name)
        $files.Add([pscustomobject]@{ original = $v; backup = $name })
        $i++
    }
    $manifest = [pscustomobject]@{
        created = (Get-Date).ToString('s')
        version = $script:PfpsVersion
        files   = $files.ToArray()
    }
    [System.IO.File]::WriteAllText((Join-Path $dir 'manifest.json'), ($manifest | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    return $dir
}

function Test-PfpsGameRunning {
    return [bool](Get-Process -Name 'deadlock', 'project8' -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------------------
# Field of view
# ---------------------------------------------------------------------------
function Resolve-PfpsFov {
    # Turns what the user asked for into an r_aspectratio value.
    #   default          -> nothing is set, the game keeps its own field of view
    #   80 .. 100        -> field of view in degrees. The engine has no usable FOV
    #                       setting for online play; the view is widened by rendering
    #                       with a wider aspect ratio, which squeezes the picture.
    #                       Known reference points: 80 = 1.75, 90 = 2.15, 100 = 2.49.
    #   1.0 .. 4.0       -> r_aspectratio directly
    param([string]$Token)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $t = "$Token".Trim().ToLowerInvariant().Replace(',', '.')
    if ($t -eq '' -or $t -eq 'default' -or $t -eq 'standard' -or $t -eq 'off') {
        return [pscustomobject]@{ Token = 'default'; Aspect = $null; Label = 'Standard' }
    }
    $n = 0.0
    if ([double]::TryParse($t, [System.Globalization.NumberStyles]::Float, $inv, [ref]$n)) {
        if ($n -ge 80 -and $n -le 100) {
            $aspect = 2.15 + ($n - 90) * 0.034
            if ($n -le 90) { $aspect = 1.75 + ($n - 80) * 0.04 }
            $shown = $n.ToString('0.##', $inv)
            return [pscustomobject]@{ Token = $shown; Aspect = $aspect.ToString('0.00', $inv); Label = "FOV $shown" }
        }
        if ($n -ge 1 -and $n -le 4) {
            $shown = $n.ToString('0.###', $inv)
            return [pscustomobject]@{ Token = $shown; Aspect = $shown; Label = "r_aspectratio $shown" }
        }
    }
    throw "Unknown FOV '$Token'. Use 'default', a field of view from 80 to 100, or an r_aspectratio from 1.0 to 4.0."
}

function Get-PfpsScreenAspect {
    # Width / height of the resolution set in video.txt, or 0 when unknown.
    param([string[]]$VideoFiles)
    foreach ($file in $VideoFiles) {
        try {
            $text = Get-PfpsFileText $file
            $w = [regex]::Match($text, '"setting\.defaultres"\s+"(\d+)"')
            $h = [regex]::Match($text, '"setting\.defaultresheight"\s+"(\d+)"')
            if ($w.Success -and $h.Success -and [int]$w.Groups[1].Value -gt 0 -and [int]$h.Groups[1].Value -gt 0) {
                return ([double]$w.Groups[1].Value / [double]$h.Groups[1].Value)
            }
        }
        catch { }
    }
    return 0.0
}

function Get-PfpsSqueezeText {
    # What a given r_aspectratio does to the picture on this screen.
    param([string]$Aspect, [double]$ScreenAspect)
    if (-not $Aspect -or $ScreenAspect -le 0) { return '' }
    $a = [double]::Parse($Aspect, [System.Globalization.CultureInfo]::InvariantCulture)
    $ratio = $ScreenAspect / $a
    if ($ratio -lt 0.995) { return "everything looks about $([int][Math]::Round((1 - $ratio) * 100)) % narrower" }
    if ($ratio -gt 1.005) { return 'narrower view than your screen shows by itself' }
    return 'same as your screen'
}

function Read-PfpsFovChoice {
    # Menu for the field of view. Returns a resolved FOV object.
    param($Current, [double]$ScreenAspect)
    $items = New-Object 'System.Collections.Generic.List[object]'
    $selected = 0
    if ($Current.Aspect -and @('90', '100') -notcontains $Current.Token) {
        $items.Add(@{ Key = $Current.Token; Label = "Keep $($Current.Label)"; Hint = (Get-PfpsSqueezeText $Current.Aspect $ScreenAspect) })
    }
    $items.Add(@{ Key = 'default'; Label = 'Standard'; Hint = "the game's own field of view, nothing is stretched" })
    foreach ($degrees in @('90', '100')) {
        $fov = Resolve-PfpsFov $degrees
        $hint = 'wider view'
        if ($degrees -eq '100') { $hint = 'widest view' }
        $squeeze = Get-PfpsSqueezeText $fov.Aspect $ScreenAspect
        if ($squeeze) { $hint = "$hint, $squeeze" }
        $items.Add(@{ Key = $degrees; Label = $degrees; Hint = $hint })
    }
    $items.Add(@{ Key = 'custom'; Label = 'Custom'; Hint = 'type your own value' })
    for ($i = 0; $i -lt $items.Count; $i++) { if ($items[$i].Key -eq $Current.Token) { $selected = $i } }

    $choice = Read-PfpsChoice -Title 'Field of view' -Items $items.ToArray() -Selected $selected -EmptyKeepsSelected
    if ($null -eq $choice) { return $null }      # cancelled
    if ($choice -ne 'custom') { return (Resolve-PfpsFov $choice) }
    while ($true) {
        $answer = Read-Host '  Field of view 80-100, or r_aspectratio 1.0-4.0 (empty = no change)'
        if (-not "$answer".Trim()) { return $Current }
        try { return (Resolve-PfpsFov $answer) }
        catch { Write-PfpsWarn $_.Exception.Message }
    }
}

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------
function Install-PfpsPreset {
    param([string]$Name, $Game, [string]$Base, [string]$DataDir, [bool]$NoLightFix, $Fov)
    $title = $Name.Substring(0, 1).ToUpperInvariant() + $Name.Substring(1)

    $preset = Get-PfpsPreset $Name $Base
    Write-PfpsDone 'Preset' "$title - $($preset.Overrides.Count) gameinfo.gi values, $($preset.Settings.Count) video.txt values"

    if ($Game.VideoFiles.Count -eq 0) {
        throw "No video.txt found. Start Deadlock once, close it again, then re-run this script. Nothing was changed."
    }

    # The field of view is one more console variable on top of the preset.
    $overrides = $preset.Overrides
    if ($Fov.Aspect) {
        $overrides = @($overrides | Where-Object { -not ($_.Path -ieq 'ConVars' -and $_.Key -ieq 'r_aspectratio') })
        $overrides += [pscustomobject]@{ Path = 'ConVars'; Key = 'r_aspectratio'; Value = $Fov.Aspect }
        $squeeze = Get-PfpsSqueezeText $Fov.Aspect (Get-PfpsScreenAspect $Game.VideoFiles)
        $detail = "$($Fov.Label) - r_aspectratio $($Fov.Aspect)"
        if ($Fov.Label -like 'r_aspectratio*') { $detail = $Fov.Label }
        if ($squeeze) { $detail = "$detail, $squeeze" }
        Write-PfpsDone 'Field of view' $detail
    }
    else {
        Write-PfpsDone 'Field of view' 'Standard - not changed'
    }

    # Work everything out in memory first, so a problem cannot leave a half-patched game.
    $giText = Get-PfpsFileText $Game.GameInfo
    $eol = Get-PfpsEol $giText
    $clean = Remove-PfpsMarkers $giText.Split("`n")
    $header = "preset=$Name version=$($script:PfpsVersion) fov=$($Fov.Token) | https://github.com/$($script:PfpsRepo) | remove: re-run the installer and choose Uninstall"
    $patched = Add-PfpsOverrides $clean.Lines $overrides $header $eol
    $applied = $patched.Stats.Changed + $patched.Stats.Added + $patched.Stats.Same
    if ($applied -eq 0) { throw 'None of the preset values could be placed in gameinfo.gi. Nothing was changed.' }
    $giLines = $patched.Lines

    # Light fix: needed as soon as the preset blurs textures at all.
    # If it cannot be built, the blur is left off instead of leaving the lights broken.
    $settings = $preset.Settings
    $lightFix = $null
    $bias = 0.0
    $biasEntry = $settings | Where-Object { $_.Key -ieq $script:PfpsMipBiasKey } | Select-Object -First 1
    if ($biasEntry) {
        [void][double]::TryParse($biasEntry.Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$bias)
    }
    if ($bias -gt $script:PfpsMipBiasSafe) {
        $reason = '-NoLightFix was given'
        if (-not $NoLightFix) {
            try {
                $built = New-PfpsLightFix $Game.Citadel
                $giLines = (Add-PfpsAddonSearchPath $giLines $eol).Lines
                $lightFix = $built
            }
            catch { $reason = $_.Exception.Message }
        }
        if (-not $lightFix) {
            $safe = [string]$script:PfpsMipBiasSafe
            $settings = @($settings | ForEach-Object {
                    if ($_.Key -ieq $script:PfpsMipBiasKey) { [pscustomobject]@{ Key = $_.Key; Value = $safe } } else { $_ }
                })
            Write-PfpsWarn "No light fix ($reason)."
            Write-PfpsWarn "Texture blur is set to $safe instead of $($biasEntry.Value) so the Sinner's Sacrifice lights keep working."
        }
    }

    $state = Get-PfpsState $DataDir
    $previousUndo = @{}
    if ($state -and $state.installed -and $state.video) {
        foreach ($v in @($state.video)) { $previousUndo[([string]$v.path).ToLowerInvariant()] = @($v.undo) }
    }
    $videoResults = New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in $Game.VideoFiles) {
        $result = Update-PfpsVideoText (Get-PfpsFileText $file) $settings
        # When switching presets, the value to return to is the one from before the FIRST install.
        $undo = New-Object 'System.Collections.Generic.List[object]'
        $known = @{}
        if ($previousUndo.ContainsKey($file.ToLowerInvariant())) {
            foreach ($u in $previousUndo[$file.ToLowerInvariant()]) {
                $undo.Add([pscustomobject]@{ key = [string]$u.key; old = $u.old })
                $known[([string]$u.key).ToLowerInvariant()] = $true
            }
        }
        foreach ($u in $result.Undo) {
            if (-not $known.ContainsKey($u.key.ToLowerInvariant())) { $undo.Add($u) }
        }
        $videoResults.Add([pscustomobject]@{ Path = $file; Result = $result; Undo = $undo.ToArray() })
    }

    $backup = New-PfpsBackup $DataDir $Game.GameInfo $Game.VideoFiles
    Write-PfpsDone 'Backup' (Format-PfpsPath $backup $Game)
    $baseline = $backup
    if ($state -and $state.installed -and $state.baseline -and (Test-Path -LiteralPath ([string]$state.baseline))) {
        $baseline = [string]$state.baseline
    }

    # The VPK goes first: if it cannot be written, nothing else has been touched yet.
    $ownVpks = @(Get-PfpsLightFixFiles $Game.Citadel)
    if ($lightFix) {
        $target = $null
        if ($ownVpks.Count -gt 0) { $target = $ownVpks[0] } else { $target = Get-PfpsFreeAddonSlot $Game.Citadel }
        $addons = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $addons)) { New-Item -ItemType Directory -Path $addons -Force | Out-Null }
        try { [System.IO.File]::WriteAllBytes($target, $lightFix.Bytes) }
        catch [System.UnauthorizedAccessException] { throw "No write access to $addons. Run PowerShell as administrator and try again. Nothing was changed." }
        for ($i = 1; $i -lt $ownVpks.Count; $i++) { Remove-Item -LiteralPath $ownVpks[$i] -Force }
        Write-PfpsDone 'Light fix' "built from your game files - $(Format-PfpsPath $target $Game)"
    }
    else {
        foreach ($f in $ownVpks) {
            Remove-Item -LiteralPath $f -Force
            Write-PfpsDone 'Light fix' "removed, this preset does not need it - $(Format-PfpsPath $f $Game)"
        }
    }

    Set-PfpsFileText $Game.GameInfo ($giLines -join "`n")
    Write-PfpsDone 'gameinfo.gi' "$($patched.Stats.Added) values added, $($patched.Stats.Changed) overridden, $($patched.Stats.Same) already matched"
    foreach ($s in $patched.Stats.Skipped) { Write-PfpsWarn "skipped $s" }

    $videoState = New-Object 'System.Collections.Generic.List[object]'
    foreach ($v in $videoResults) {
        Set-PfpsFileText $v.Path $v.Result.Text
        Write-PfpsDone 'video.txt' "$($v.Result.Changed) changed, $($v.Result.Added) added - $(Format-PfpsPath $v.Path $Game)"
        $videoState.Add([pscustomobject]@{ path = $v.Path; undo = $v.Undo })
    }

    Set-PfpsState $DataDir ([pscustomobject]@{
            installed   = $true
            preset      = $Name
            fov         = $Fov.Token
            version     = $script:PfpsVersion
            installedAt = (Get-Date).ToString('s')
            gameInfo    = $Game.GameInfo
            baseline    = $baseline
            loadedGameInfo = $(if ($state -and $state.installed) { [string]$state.loadedGameInfo } else { '' })
            addons      = $(if ($state -and $state.installed -and $state.addons) { , @($state.addons) } else { , @() })
            video       = $videoState.ToArray()
        })

    Write-Host ''
    Write-Host "  $title is installed. Start Deadlock." -ForegroundColor Green
    Write-Host ''
    Write-PfpsInfo 'Resolution, window mode, V-Sync, FPS limit and upscaling were left as they were.'
    Write-PfpsInfo 'The first start can take longer than usual. If the game closes once, start it again.'
    Write-PfpsInfo 'After a Deadlock update removed the tweaks, simply run this installer again.'
}

function Uninstall-Pfps {
    param($Game, [string]$DataDir, [bool]$FromBackup)
    $state = Get-PfpsState $DataDir

    if ($FromBackup) {
        if (-not $state -or -not $state.baseline -or -not (Test-Path -LiteralPath (Join-Path ([string]$state.baseline) 'manifest.json'))) {
            throw "No backup is recorded in $DataDir. Use Steam > Deadlock > Properties > Installed Files > 'Verify integrity of game files' to restore gameinfo.gi."
        }
        $baseline = [string]$state.baseline
        $manifest = [System.IO.File]::ReadAllText((Join-Path $baseline 'manifest.json')) | ConvertFrom-Json
        foreach ($f in @($manifest.files)) {
            $target = [string]$f.original
            if (-not (Test-Path -LiteralPath (Split-Path -Parent $target))) {
                Write-PfpsWarn "skipped $target (folder no longer exists)"
                continue
            }
            Set-PfpsFileText $target (Get-PfpsFileText (Join-Path $baseline ([string]$f.backup)))
            Write-PfpsDone 'Restored' "$(Format-PfpsPath $target $Game) - from backup $(Split-Path -Leaf $baseline)"
        }
    }
    else {
        $giText = Get-PfpsFileText $Game.GameInfo
        $clean = Remove-PfpsMarkers $giText.Split("`n")
        # A loaded setup may have brought a gameinfo.gi that PatronFPS did not make.
        # As long as that file is still in place, the own file from the backup goes back.
        $ownFile = ''
        if ($state -and $state.loadedGameInfo -and $state.baseline -and (Get-PfpsTextId ($clean.Lines -join "`n")) -eq [string]$state.loadedGameInfo) {
            $ownFile = Join-Path ([string]$state.baseline) 'gameinfo.gi'
            if (-not (Test-Path -LiteralPath $ownFile -PathType Leaf)) { $ownFile = '' }
        }
        if ($ownFile) {
            Set-PfpsFileText $Game.GameInfo (Get-PfpsFileText $ownFile)
            Write-PfpsDone 'gameinfo.gi' 'your own file from before the setup was loaded is back'
        }
        elseif ($clean.Touched -gt 0) {
            Set-PfpsFileText $Game.GameInfo ($clean.Lines -join "`n")
            Write-PfpsDone 'gameinfo.gi' "$($clean.Touched) PatronFPS lines removed or restored"
        }
        else {
            Write-PfpsDone 'gameinfo.gi' 'contains no PatronFPS lines'
        }

        if ($state -and $state.video) {
            foreach ($v in @($state.video)) {
                $path = [string]$v.path
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                    Write-PfpsWarn "skipped $path (file no longer exists)"
                    continue
                }
                $result = Restore-PfpsVideoText (Get-PfpsFileText $path) @($v.undo)
                Set-PfpsFileText $path $result.Text
                Write-PfpsDone 'video.txt' "$($result.Reverted) values restored - $(Format-PfpsPath $path $Game)"
            }
        }
        else {
            Write-PfpsWarn 'No record of video.txt changes was found, so video.txt was left alone.'
            Write-PfpsInfo 'To reset it: change the graphics preset in the Deadlock settings, or delete video.txt and let the game recreate it.'
        }
    }

    foreach ($f in @(Get-PfpsLightFixFiles $Game.Citadel)) {
        Remove-Item -LiteralPath $f -Force
        Write-PfpsDone 'Light fix' "removed - $(Format-PfpsPath $f $Game)"
    }

    if ($state) {
        Remove-PfpsLoadedAddons $state $Game $DataDir
        $state.installed = $false
        $state | Add-Member -NotePropertyName loadedGameInfo -NotePropertyValue '' -Force
        $state | Add-Member -NotePropertyName addons -NotePropertyValue @() -Force
        Set-PfpsState $DataDir $state
    }
    Write-Host ''
    Write-Host '  PatronFPS was removed.' -ForegroundColor Green
    Write-Host ''
    Write-PfpsInfo "Backups are kept in $(Join-Path $DataDir 'backups')"
}

function Show-PfpsStatus {
    param($Game, [string]$DataDir, $Installed, [bool]$Detailed, [bool]$Stale, [bool]$Custom)
    Write-PfpsRow 'Game' $Game.Root
    if ($Custom -and -not $Installed) {
        Write-PfpsRow 'Installed' 'a loaded setup without a PatronFPS preset - Uninstall puts your own files back' 'Green'
    }
    elseif ($Stale) {
        # Steam's file check and game updates put the original gameinfo.gi back,
        # but they never touch video.txt.
        Write-PfpsRow 'Installed' 'partly - gameinfo.gi was reset by Steam, video.txt still has the PatronFPS values' 'Yellow'
        Write-PfpsRow '' 'Choose a preset to apply it again, or Uninstall to restore video.txt as well.' 'Yellow'
    }
    elseif ($Installed) {
        $parts = New-Object 'System.Collections.Generic.List[string]'
        $parts.Add($Installed.Preset.Substring(0, 1).ToUpperInvariant() + $Installed.Preset.Substring(1))
        try { $fov = Resolve-PfpsFov $Installed.Fov; if ($fov.Aspect) { $parts.Add($fov.Label) } } catch { }
        if (@(Get-PfpsLightFixFiles $Game.Citadel).Count -gt 0) { $parts.Add('light fix') }
        Write-PfpsRow 'Installed' "$($parts -join ', ')  (PatronFPS $($Installed.Version))" 'Green'
    }
    else {
        Write-PfpsRow 'Installed' 'no'
    }
    if ($Detailed) {
        Write-PfpsRow 'gameinfo.gi' $Game.GameInfo
        if ($Game.VideoFiles.Count -eq 0) { Write-PfpsRow 'video.txt' 'not found (start Deadlock once)' 'Yellow' }
        foreach ($v in $Game.VideoFiles) { Write-PfpsRow 'video.txt' $v }
        foreach ($f in @(Get-PfpsLightFixFiles $Game.Citadel)) { Write-PfpsRow 'Light fix' $f }
        Write-PfpsRow 'Backups' (Join-Path $DataDir 'backups')
        Write-PfpsRow 'Saved setups' "$(@(Get-PfpsSaves $DataDir).Count) in $(Get-PfpsSavesDir $DataDir)"
    }
}

# ---------------------------------------------------------------------------
# Saved setups (zip files in %LOCALAPPDATA%\PatronFPS\saves)
# ---------------------------------------------------------------------------
function Get-PfpsSavesDir { param([string]$DataDir) return (Join-Path $DataDir 'saves') }

function Get-PfpsSaves {
    # The saved setups, newest first.
    param([string]$DataDir)
    $dir = Get-PfpsSavesDir $DataDir
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -Filter '*.zip' | Where-Object { -not $_.PSIsContainer } | Sort-Object LastWriteTime -Descending)
}

function ConvertTo-PfpsSaveName {
    # A name that is safe to use as a file name.
    param([string]$Name)
    $n = ("$Name".Trim() -replace '(?i)\.zip$', '') -replace '[^\p{L}\p{Nd} _.\-]', '_'
    $n = $n.Trim(' ', '.')
    if ($n.Length -gt 60) { $n = $n.Substring(0, 60).Trim(' ', '.') }
    return $n
}

function Get-PfpsBuildId {
    # Steam's build number of the installed game, or '' when it cannot be read.
    param($Game)
    try {
        $steamApps = Split-Path -Parent (Split-Path -Parent $Game.Root)
        $acf = Join-Path $steamApps "appmanifest_$($script:PfpsAppId).acf"
        if (Test-Path -LiteralPath $acf -PathType Leaf) {
            $m = [regex]::Match([System.IO.File]::ReadAllText($acf), '"buildid"\s+"(\d+)"')
            if ($m.Success) { return $m.Groups[1].Value }
        }
    }
    catch { }
    return ''
}

function Get-PfpsVideoKind {
    # 'game' for the copy in game\citadel\cfg, 'userdata' for the one in Steam\userdata.
    param([string]$Path, $Game)
    if ($Path.StartsWith([string]$Game.Citadel, [System.StringComparison]::OrdinalIgnoreCase)) { return 'game' }
    return 'userdata'
}

function Read-PfpsZipEntry {
    # The bytes of one zip entry, or $null when the entry does not exist.
    param($Zip, [string]$Name)
    $entry = $Zip.GetEntry($Name)
    if (-not $entry) { return $null }
    if ($entry.Length -gt 16MB) { throw "$Name is too large." }
    $in = $entry.Open()
    try {
        $ms = New-Object System.IO.MemoryStream
        $in.CopyTo($ms)
        return , $ms.ToArray()
    }
    finally { $in.Dispose() }
}

function Add-PfpsZipEntry {
    # Adds a file from disk ($Path) or from memory ($Bytes) to an open zip.
    param($Zip, [string]$Name, [string]$Path, [byte[]]$Bytes, [bool]$Fast)
    $level = [System.IO.Compression.CompressionLevel]::Optimal
    if ($Fast) { $level = [System.IO.Compression.CompressionLevel]::Fastest }
    $out = $Zip.CreateEntry($Name, $level).Open()
    try {
        if ($Path) {
            $in = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try { $in.CopyTo($out) } finally { $in.Dispose() }
        }
        else { $out.Write($Bytes, 0, $Bytes.Length) }
    }
    finally { $out.Dispose() }
}

function Get-PfpsSaveInfo {
    # The manifest of a saved setup. Throws when the file is not one.
    param([string]$ZipPath)
    Add-Type -AssemblyName System.IO.Compression
    $manifest = $null
    try {
        $fs = [System.IO.File]::OpenRead($ZipPath)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Read)
            try {
                $raw = Read-PfpsZipEntry $zip 'manifest.json'
                if ($raw) { $manifest = [System.Text.Encoding]::UTF8.GetString($raw) | ConvertFrom-Json }
            }
            finally { $zip.Dispose() }
        }
        finally { $fs.Dispose() }
    }
    catch { $manifest = $null }
    if (-not $manifest -or [string]$manifest.format -ne 'patronfps-setup') {
        throw "'$(Split-Path -Leaf $ZipPath)' is not a setup saved by PatronFPS. Nothing was changed."
    }
    return $manifest
}

function Get-PfpsSaveSummary {
    # One line that says what a saved setup contains.
    param($Manifest)
    $parts = New-Object 'System.Collections.Generic.List[string]'
    $preset = [string]$Manifest.preset
    if ($preset) {
        $parts.Add($preset.Substring(0, 1).ToUpperInvariant() + $preset.Substring(1))
        try { $fov = Resolve-PfpsFov ([string]$Manifest.fov); if ($fov.Aspect) { $parts.Add($fov.Label) } } catch { }
    }
    else { $parts.Add('no PatronFPS preset') }
    $addons = @($Manifest.addons).Count
    if ($addons -eq 1) { $parts.Add('1 addon file') } elseif ($addons -gt 1) { $parts.Add("$addons addon files") }
    return "$($parts -join ', ') - saved $([string]$Manifest.created)"
}

function Resolve-PfpsSave {
    # Finds a saved setup by name, or takes the path of a zip file.
    param([string]$NameOrPath, [string]$DataDir)
    $NameOrPath = "$NameOrPath".Trim().Trim('"').Trim("'").Trim()
    if ($NameOrPath -match '[\\/]' -or $NameOrPath -match '(?i)\.zip$') {
        if (Test-Path -LiteralPath $NameOrPath -PathType Leaf) { return (Resolve-Path -LiteralPath $NameOrPath).ProviderPath }
    }
    $name = ConvertTo-PfpsSaveName $NameOrPath
    if ($name) {
        $file = Join-Path (Get-PfpsSavesDir $DataDir) "$name.zip"
        if (Test-Path -LiteralPath $file -PathType Leaf) { return $file }
    }
    $known = @(Get-PfpsSaves $DataDir | ForEach-Object { $_.BaseName })
    if ($known.Count -eq 0) { throw "No saved setup '$NameOrPath' was found. Nothing has been saved yet." }
    throw "No saved setup '$NameOrPath' was found. Available: $($known -join ', ')"
}

function Get-PfpsTextId {
    # A short fingerprint of a text.
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) } finally { $sha.Dispose() }
    return ([System.BitConverter]::ToString($hash, 0, 8) -replace '-', '').ToLowerInvariant()
}

function Test-PfpsSameContent {
    # True when a file on disk and a zip entry hold the same bytes.
    param([string]$Path, $ZipEntry)
    if ((Get-Item -LiteralPath $Path).Length -ne $ZipEntry.Length) { return $false }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $a = [System.IO.File]::OpenRead($Path)
        try { $ha = [System.BitConverter]::ToString($sha.ComputeHash($a)) } finally { $a.Dispose() }
        $b = $ZipEntry.Open()
        try { $hb = [System.BitConverter]::ToString($sha.ComputeHash($b)) } finally { $b.Dispose() }
    }
    finally { $sha.Dispose() }
    return ($ha -eq $hb)
}

function Remove-PfpsLoadedAddons {
    # Takes the addon files of a loaded setup out again: files it added are
    # deleted, files it replaced are put back from the backup.
    param($State, $Game, [string]$DataDir)
    if (-not $State -or -not $State.addons) { return }
    $addonDir = Join-Path $Game.Citadel 'addons'
    $removed = 0
    $restored = 0
    foreach ($a in @($State.addons)) {
        $n = [string]$a.name
        if (-not $n -or $n.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { continue }
        $target = Join-Path $addonDir $n
        if ($a.had) {
            if (-not $a.backup) { continue }
            $copy = Join-Path (Join-Path (Join-Path (Join-Path $DataDir 'backups') (Split-Path -Leaf ([string]$a.backup))) 'addons') $n
            if (Test-Path -LiteralPath $copy -PathType Leaf) { Copy-Item -LiteralPath $copy -Destination $target -Force; $restored++ }
        }
        elseif (Test-Path -LiteralPath $target -PathType Leaf) { Remove-Item -LiteralPath $target -Force; $removed++ }
    }
    if ($removed + $restored -gt 0) { Write-PfpsDone 'Addons' "$removed file(s) of the loaded setup removed, $restored of your own put back" }
}

function Get-PfpsPathId {
    # A fingerprint of this PC plus a path. A saved setup uses it to recognise the
    # files it came from without storing the path itself, which would give away
    # the user name and the Steam account number when the zip is passed on.
    param([string]$Path)
    return (Get-PfpsTextId ("$env:COMPUTERNAME|$Path").ToLowerInvariant())
}

# video.txt settings that describe one PC's screen and graphics card. They are
# kept as they are when a setup from another PC or Steam account is loaded.
$script:PfpsPersonalVideo = @(
    'defaultres', 'defaultresheight', 'recommendedheight', 'refreshrate_numerator', 'refreshrate_denominator',
    'fullscreen', 'coop_fullscreen', 'nowindowborder', 'fullscreen_min_on_focus_loss', 'monitor_index', 'high_dpi',
    'aspectratiomode', 'mat_vsync', 'r_low_latency', 'fps_max', 'r_fullscreen_gamma', 'mat_viewportscale',
    'r_citadel_antialiasing', 'r_citadel_upscaling', 'r_citadel_dlss_settings_mode', 'r_dlss_preset',
    'r_citadel_fsr_rcas_sharpness', 'r_citadel_fsr2_sharpness'
)

function Get-PfpsSharedVideoSettings {
    # The quality settings of a video.txt: every "setting." line except the personal ones.
    param([string]$Text)
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($line in $Text.Split("`n")) {
        $m = $script:PfpsVideoRx.Match($line.TrimEnd("`r"))
        if (-not $m.Success) { continue }
        $name = [regex]::Match($m.Groups[2].Value, '^setting\.([A-Za-z0-9_.]+)$')
        if (-not $name.Success) { continue }
        if ($script:PfpsPersonalVideo -contains $name.Groups[1].Value.ToLowerInvariant()) { continue }
        $list.Add([pscustomobject]@{ Key = $m.Groups[2].Value; Value = $m.Groups[4].Value })
    }
    return $list.ToArray()
}

function Save-PfpsSetup {
    # Packs gameinfo.gi, every video.txt and the addons folder into one zip file,
    # together with what the uninstaller needs to know about them. The zip holds
    # no paths, so it can be passed on to someone else.
    param([string]$Name, $Game, [string]$DataDir)
    Add-Type -AssemblyName System.IO.Compression
    $installed = Get-PfpsInstalled (Get-PfpsFileText $Game.GameInfo)
    $preset = ''
    $fov = 'default'
    if ($installed -and ($script:PfpsPresets -contains $installed.Preset)) { $preset = $installed.Preset; $fov = $installed.Fov }

    $name = ConvertTo-PfpsSaveName $Name
    if (-not $name) {
        $label = 'setup'
        if ($preset) { $label = $preset }
        if ($fov -ne 'default') { $label = "$label-fov$fov" }
        $name = "$label-$(Get-Date -Format 'yyyyMMdd-HHmm')"
    }
    $dir = Get-PfpsSavesDir $DataDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $final = $name
    $n = 2
    while (Test-Path -LiteralPath (Join-Path $dir "$final.zip")) { $final = "$name-$n"; $n++ }
    $target = Join-Path $dir "$final.zip"

    $videoFiles = New-Object 'System.Collections.Generic.List[object]'     # stays on this PC
    $videos = New-Object 'System.Collections.Generic.List[object]'         # goes into the zip
    $i = 1
    foreach ($v in $Game.VideoFiles) {
        $videoFiles.Add([pscustomobject]@{ Entry = "video-$i.txt"; Path = $v })
        $videos.Add([pscustomobject]@{ entry = "video-$i.txt"; kind = (Get-PfpsVideoKind $v $Game); id = (Get-PfpsPathId $v) })
        $i++
    }
    $addonDir = Join-Path $Game.Citadel 'addons'
    $addonFiles = @()
    if (Test-Path -LiteralPath $addonDir) {
        $addonFiles = @(Get-ChildItem -LiteralPath $addonDir | Where-Object { -not $_.PSIsContainer -and $_.Name -notlike '*.patronfps.tmp' })
    }
    $fixNames = @(Get-PfpsLightFixFiles $Game.Citadel | ForEach-Object { Split-Path -Leaf $_ })
    $addons = New-Object 'System.Collections.Generic.List[object]'
    $addonBytes = [long]0
    foreach ($f in $addonFiles) {
        $addons.Add([pscustomobject]@{ name = $f.Name; size = $f.Length; lightFix = [bool]($fixNames -contains $f.Name) })
        $addonBytes += $f.Length
    }

    # The uninstall information, with file paths replaced by the zip entry names.
    $state = Get-PfpsState $DataDir
    $savedState = $null
    if ($state) {
        $undo = New-Object 'System.Collections.Generic.List[object]'
        foreach ($entry in @($state.video)) {
            foreach ($v in $videoFiles) {
                if ($v.Path -ieq [string]$entry.path) { $undo.Add([pscustomobject]@{ entry = $v.Entry; undo = @($entry.undo) }) }
            }
        }
        $baselineName = ''
        if ($state.baseline) { $baselineName = Split-Path -Leaf ([string]$state.baseline) }
        $savedAddons = @()
        if ($state.addons) { $savedAddons = @($state.addons) }
        $savedState = [pscustomobject]@{
            addons         = $savedAddons
            installed      = [bool]$state.installed
            preset         = [string]$state.preset
            fov            = [string]$state.fov
            version        = [string]$state.version
            installedAt    = [string]$state.installedAt
            baseline       = $baselineName
            loadedGameInfo = [string]$state.loadedGameInfo
            video          = $undo.ToArray()
        }
    }

    $manifest = [pscustomobject]@{
        format        = 'patronfps-setup'
        formatVersion = 2
        name          = $final
        created       = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        version       = $script:PfpsVersion
        buildId       = (Get-PfpsBuildId $Game)
        preset        = $preset
        fov           = $fov
        gameInfoId    = (Get-PfpsPathId $Game.GameInfo)
        video         = $videos.ToArray()
        addons        = $addons.ToArray()
        state         = $savedState
    }

    $tmp = "$target.tmp"
    try {
        $fs = [System.IO.File]::Create($tmp)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
            try {
                Add-PfpsZipEntry $zip 'manifest.json' '' ([System.Text.Encoding]::UTF8.GetBytes(($manifest | ConvertTo-Json -Depth 8))) $false
                Add-PfpsZipEntry $zip 'gameinfo.gi' $Game.GameInfo $null $false
                foreach ($v in $videoFiles) { Add-PfpsZipEntry $zip $v.Entry $v.Path $null $false }
                foreach ($f in $addonFiles) { Add-PfpsZipEntry $zip "addons/$($f.Name)" $f.FullName $null $true }
            }
            finally { $zip.Dispose() }
        }
        finally { $fs.Dispose() }
        Move-Item -LiteralPath $tmp -Destination $target -Force
    }
    catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw "The setup could not be saved: $($_.Exception.Message)"
    }

    $what = "gameinfo.gi, $($videos.Count) video.txt"
    if ($addons.Count -gt 0) { $what = "$what, $($addons.Count) addon file(s) with $([Math]::Round($addonBytes / 1MB, 1)) MB" }
    Write-PfpsDone 'Saved' "$final - $what"
    Write-PfpsRow 'File' $target
    Write-Host ''
    Write-PfpsInfo 'To bring it back: run the installer and choose "Load setup".'
    Write-PfpsInfo 'To share it: send this file. The other person chooses "Load setup", then "From a file".'
}

function Restore-PfpsSetup {
    # Puts a saved setup back: gameinfo.gi, video.txt, the saved addon files and
    # the uninstall information.
    #
    # A setup from this PC is restored exactly. A setup from another PC or Steam
    # account keeps this PC's screen and graphics card settings and only takes
    # over the quality settings; the uninstall information is then worked out
    # for this PC. Files are only ever written to this PC's own game folders,
    # never to a path taken from the zip.
    param([string]$ZipPath, $Game, [string]$DataDir)
    Add-Type -AssemblyName System.IO.Compression
    $damaged = "The saved setup '$(Split-Path -Leaf $ZipPath)' is damaged. Nothing was changed."
    $manifest = Get-PfpsSaveInfo $ZipPath
    if ([string]$manifest.formatVersion -ne '2') {
        throw "'$(Split-Path -Leaf $ZipPath)' was saved with a different version of PatronFPS and cannot be loaded. Nothing was changed."
    }
    $fs = [System.IO.File]::OpenRead($ZipPath)
    try {
        $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Read)
        try {
            # --- read and check everything before anything is written ---
            $giBytes = Read-PfpsZipEntry $zip 'gameinfo.gi'
            if (-not $giBytes) { throw $damaged }
            $giText = $script:PfpsEnc.GetString($giBytes)
            if ($giText -notmatch 'GameInfo' -or $giText -notmatch 'SearchPaths') { throw $damaged }

            $savedVideos = @($manifest.video)
            $texts = @{}
            foreach ($v in $savedVideos) {
                if ([string]$v.entry -notmatch '^video-\d+\.txt$') { throw $damaged }
                $bytes = Read-PfpsZipEntry $zip ([string]$v.entry)
                if (-not $bytes) { throw $damaged }
                $texts[[string]$v.entry] = $script:PfpsEnc.GetString($bytes)
            }

            # Match every saved video.txt to one of this PC's files: the file it
            # was saved from first, then one of the same kind.
            $own = ([string]$manifest.gameInfoId -eq (Get-PfpsPathId $Game.GameInfo))
            $free = New-Object 'System.Collections.Generic.List[string]'
            foreach ($f in $Game.VideoFiles) { $free.Add($f) }
            $targets = @{}
            $exact = @{}
            if ($own) {
                foreach ($v in $savedVideos) {
                    foreach ($f in $free.ToArray()) {
                        if ((Get-PfpsPathId $f) -eq [string]$v.id) { $targets[[string]$v.entry] = $f; $exact[[string]$v.entry] = $true; [void]$free.Remove($f); break }
                    }
                }
            }
            foreach ($v in $savedVideos) {
                if ($targets.ContainsKey([string]$v.entry)) { continue }
                foreach ($f in $free.ToArray()) {
                    if ((Get-PfpsVideoKind $f $Game) -eq [string]$v.kind) { $targets[[string]$v.entry] = $f; [void]$free.Remove($f); break }
                }
            }
            foreach ($v in $savedVideos) { if (-not $exact.ContainsKey([string]$v.entry)) { $own = $false } }

            $addonNames = New-Object 'System.Collections.Generic.List[string]'
            $fixNames = New-Object 'System.Collections.Generic.List[string]'
            foreach ($a in @($manifest.addons)) {
                $n = [string]$a.name
                if (-not $n -or $n.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $n.Trim('.', ' ') -ne $n) { throw $damaged }
                if (-not $zip.GetEntry("addons/$n")) { throw $damaged }
                $addonNames.Add($n)
                if ($a.lightFix) { $fixNames.Add($n) }
            }

            # --- write ---
            $previous = Get-PfpsState $DataDir
            $backup = New-PfpsBackup $DataDir $Game.GameInfo $Game.VideoFiles
            Write-PfpsDone 'Backup' (Format-PfpsPath $backup $Game)
            if (-not $own) {
                Write-PfpsDone 'Other PC' 'your resolution, window mode, V-Sync, FPS limit, brightness and upscaling stay as they are'
            }

            $addonDir = Join-Path $Game.Citadel 'addons'
            foreach ($f in @(Get-PfpsLightFixFiles $Game.Citadel)) {
                if ($addonNames -notcontains (Split-Path -Leaf $f)) { Remove-Item -LiteralPath $f -Force }
            }
            if ($addonNames.Count -gt 0 -and -not (Test-Path -LiteralPath $addonDir)) { New-Item -ItemType Directory -Path $addonDir -Force | Out-Null }
            $addonLog = New-Object 'System.Collections.Generic.List[object]'
            $ownFixes = @(Get-PfpsLightFixFiles $Game.Citadel | ForEach-Object { Split-Path -Leaf $_ })
            foreach ($n in $addonNames) {
                $target = Join-Path $addonDir $n
                # A file of the same name that is already there: leave it if it is the
                # same file, otherwise keep a copy in the backup before it is replaced.
                $had = (Test-Path -LiteralPath $target -PathType Leaf) -and ($ownFixes -notcontains $n)
                $kept = ''
                if ($had) {
                    if (Test-PfpsSameContent $target ($zip.GetEntry("addons/$n"))) {
                        $addonLog.Add([pscustomobject]@{ name = $n; had = $true; backup = '' })
                        continue
                    }
                    $keep = Join-Path $backup 'addons'
                    if (-not (Test-Path -LiteralPath $keep)) { New-Item -ItemType Directory -Path $keep -Force | Out-Null }
                    Copy-Item -LiteralPath $target -Destination (Join-Path $keep $n) -Force
                    $kept = Split-Path -Leaf $backup
                }
                $addonLog.Add([pscustomobject]@{ name = $n; had = [bool]$had; backup = $kept })
                if (-not $own -and $fixNames -contains $n) {
                    # The light fix is better built from this PC's own game files.
                    try {
                        [System.IO.File]::WriteAllBytes($target, (New-PfpsLightFix $Game.Citadel).Bytes)
                        continue
                    }
                    catch { }
                }
                $tmp = "$target.patronfps.tmp"
                $in = $zip.GetEntry("addons/$n").Open()
                try {
                    $out = [System.IO.File]::Create($tmp)
                    try { $in.CopyTo($out) } finally { $out.Dispose() }
                }
                finally { $in.Dispose() }
                Move-Item -LiteralPath $tmp -Destination $target -Force
            }
            $others = 0
            if (Test-Path -LiteralPath $addonDir) {
                $others = @(Get-ChildItem -LiteralPath $addonDir | Where-Object { -not $_.PSIsContainer -and $addonNames -notcontains $_.Name }).Count
            }
            $detail = "$($addonNames.Count) file(s) restored"
            if ($others -gt 0) { $detail = "$detail, $others other file(s) in the folder left alone" }
            if ($addonNames.Count -gt 0 -or $others -gt 0) { Write-PfpsDone 'Addons' $detail }

            Set-PfpsFileText $Game.GameInfo $giText
            Write-PfpsDone 'gameinfo.gi' 'restored'

            # Undo lists this PC already has, in case a preset is installed right now.
            $previousUndo = @{}
            if ($previous -and $previous.installed -and $previous.video) {
                foreach ($pv in @($previous.video)) { $previousUndo[([string]$pv.path).ToLowerInvariant()] = @($pv.undo) }
            }
            $savedUndo = @{}
            if ($manifest.state) { foreach ($sv in @($manifest.state.video)) { $savedUndo[[string]$sv.entry] = @($sv.undo) } }

            $videoState = New-Object 'System.Collections.Generic.List[object]'
            foreach ($v in $savedVideos) {
                $entry = [string]$v.entry
                if (-not $targets.ContainsKey($entry)) {
                    Write-PfpsWarn 'One saved video.txt has no matching file on this PC and was skipped.'
                    continue
                }
                $target = $targets[$entry]
                if ($own) {
                    Set-PfpsFileText $target $texts[$entry]
                    if ($savedUndo.ContainsKey($entry)) { $videoState.Add([pscustomobject]@{ path = $target; undo = $savedUndo[$entry] }) }
                    Write-PfpsDone 'video.txt' "restored - $(Format-PfpsPath $target $Game)"
                    continue
                }
                $result = Update-PfpsVideoText (Get-PfpsFileText $target) @(Get-PfpsSharedVideoSettings $texts[$entry])
                $undo = New-Object 'System.Collections.Generic.List[object]'
                $known = @{}
                if ($previousUndo.ContainsKey($target.ToLowerInvariant())) {
                    foreach ($u in $previousUndo[$target.ToLowerInvariant()]) {
                        $undo.Add([pscustomobject]@{ key = [string]$u.key; old = $u.old })
                        $known[([string]$u.key).ToLowerInvariant()] = $true
                    }
                }
                foreach ($u in $result.Undo) {
                    if (-not $known.ContainsKey($u.key.ToLowerInvariant())) { $undo.Add($u) }
                }
                Set-PfpsFileText $target $result.Text
                $videoState.Add([pscustomobject]@{ path = $target; undo = $undo.ToArray() })
                Write-PfpsDone 'video.txt' "$($result.Changed) changed, $($result.Added) added - $(Format-PfpsPath $target $Game)"
            }

            # --- what the uninstaller needs to know ---
            if ($own) {
                $saved = $manifest.state
                if ($saved) {
                    $baseline = ''
                    if ($saved.baseline) {
                        $baseline = Join-Path (Join-Path $DataDir 'backups') (Split-Path -Leaf ([string]$saved.baseline))
                        if (-not (Test-Path -LiteralPath $baseline)) { $baseline = '' }
                    }
                    $savedAddons = @()
                    if ($saved.addons) { $savedAddons = @($saved.addons) }
                    Set-PfpsState $DataDir ([pscustomobject]@{
                            addons         = $savedAddons
                            installed      = [bool]$saved.installed
                            preset         = [string]$saved.preset
                            fov            = [string]$saved.fov
                            version        = [string]$saved.version
                            installedAt    = [string]$saved.installedAt
                            gameInfo       = $Game.GameInfo
                            baseline       = $baseline
                            loadedGameInfo = [string]$saved.loadedGameInfo
                            video          = $videoState.ToArray()
                        })
                }
                elseif ($previous) {
                    $previous.installed = $false
                    Set-PfpsState $DataDir $previous
                }
            }
            else {
                # The files to return to are this PC's own: the first backup if a
                # preset is installed right now, otherwise the one just made.
                $baseline = $backup
                $loaded = ''
                if ($previous -and $previous.installed) {
                    if ($previous.baseline -and (Test-Path -LiteralPath ([string]$previous.baseline))) { $baseline = [string]$previous.baseline }
                    $loaded = [string]$previous.loadedGameInfo
                }
                # A gameinfo.gi without PatronFPS lines cannot be undone line by line.
                # Remember what it looks like, so that Uninstall can put the own file back.
                if (-not $giText.Contains($script:PfpsMarker)) { $loaded = Get-PfpsTextId $giText }
                # Addon files this setup brought along, so that Uninstall can take them out again.
                $tracked = New-Object 'System.Collections.Generic.List[object]'
                $seen = @{}
                if ($previous -and $previous.installed -and $previous.addons) {
                    foreach ($a in @($previous.addons)) { $tracked.Add($a); $seen[([string]$a.name).ToLowerInvariant()] = $true }
                }
                foreach ($a in $addonLog) { if (-not $seen.ContainsKey($a.name.ToLowerInvariant())) { $tracked.Add($a) } }
                Set-PfpsState $DataDir ([pscustomobject]@{
                        addons         = $tracked.ToArray()
                        installed      = $true
                        preset         = [string]$manifest.preset
                        fov            = [string]$manifest.fov
                        version        = $script:PfpsVersion
                        installedAt    = (Get-Date).ToString('s')
                        gameInfo       = $Game.GameInfo
                        baseline       = $baseline
                        loadedGameInfo = $loaded
                        video          = $videoState.ToArray()
                    })
            }
        }
        finally { $zip.Dispose() }
    }
    finally { $fs.Dispose() }

    Write-Host ''
    Write-Host "  '$([string]$manifest.name)' is loaded. Start Deadlock." -ForegroundColor Green
    Write-Host ''
    Write-PfpsInfo (Get-PfpsSaveSummary $manifest)
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
function Invoke-PatronFPS {
    param(
        [string]$Preset, [bool]$Uninstall, [bool]$FromBackup, [bool]$Status,
        [string]$GamePath, [string]$SteamPath, [string]$Source, [string]$Ref,
        [bool]$Force, [string]$ScriptRoot, [bool]$NoLightFix, [string]$Fov,
        [string]$Save, [string]$Load
    )
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12 } catch { }

    Write-PfpsBanner

    $Preset = "$Preset".Trim().ToLowerInvariant()
    if ($Preset -and ($script:PfpsPresets -notcontains $Preset)) { throw "Unknown preset '$Preset'. Use one of: $($script:PfpsPresets -join ', ')." }
    if ($Preset -and $Uninstall) { throw 'Use either -Preset or -Uninstall, not both.' }
    if ($FromBackup -and -not $Uninstall) { throw '-FromBackup only works together with -Uninstall.' }
    $fovAsked = $null
    if ("$Fov".Trim()) {
        if ($Uninstall -or $Status) { throw '-Fov only works when installing a preset.' }
        $fovAsked = Resolve-PfpsFov $Fov
    }
    $Save = "$Save".Trim()
    $Load = "$Load".Trim()
    $asked = @(@($Preset, $Save, $Load) | Where-Object { $_ }).Count + [int]$Uninstall + [int]$Status
    if ($asked -gt 1) { throw 'Use only one of -Preset, -Uninstall, -Status, -Save and -Load at a time.' }
    if ($fovAsked -and ($Save -or $Load)) { throw '-Fov only works when installing a preset.' }
    $menu = ($asked -eq 0)

    # --- where do the presets come from ---
    if (-not $Ref) { $Ref = 'main' }
    $base = $Source
    if (-not $base) {
        if ($ScriptRoot -and (Test-Path -LiteralPath (Join-Path $ScriptRoot 'presets'))) { $base = $ScriptRoot }
        else { $base = "https://raw.githubusercontent.com/$($script:PfpsRepo)/$Ref" }
    }

    # --- find the game ---
    $steam = Get-PfpsSteamPath $SteamPath
    $gameInfo = $null
    if ($GamePath) {
        $gameInfo = Resolve-PfpsGameInfo $GamePath
        if (-not $gameInfo) { throw "No gameinfo.gi found under '$GamePath'. Pass the Deadlock folder, e.g. ...\steamapps\common\Deadlock" }
    }
    else {
        $gameInfo = Find-PfpsGameInfo $steam
    }
    while (-not $gameInfo) {
        if (-not $menu) { throw 'Deadlock was not found. Pass its folder with -GamePath "...\steamapps\common\Deadlock".' }
        Write-PfpsWarn 'Deadlock was not found automatically.'
        Write-PfpsInfo 'In Steam: right-click Deadlock > Manage > Browse local files, then copy the folder path.'
        $answer = Read-Host '  Deadlock folder (empty = quit)'
        if (-not $answer) { return }
        $gameInfo = Resolve-PfpsGameInfo $answer
    }
    $citadel = Split-Path -Parent $gameInfo
    $game = [pscustomobject]@{
        GameInfo   = $gameInfo
        Citadel    = $citadel
        Root       = (Split-Path -Parent (Split-Path -Parent $citadel))
        VideoFiles = @(Get-PfpsVideoFiles $steam $citadel)
    }
    $dataDir = Get-PfpsDataDir
    $state = Get-PfpsState $dataDir
    $giText = Get-PfpsFileText $gameInfo
    $installed = Get-PfpsInstalled $giText
    $custom = [bool]($state -and $state.installed -and $state.loadedGameInfo -and
        (Get-PfpsTextId ((Remove-PfpsMarkers $giText.Split("`n")).Lines -join "`n")) -eq [string]$state.loadedGameInfo)
    $stale = [bool](-not $installed -and $state -and $state.installed -and -not $custom)
    Show-PfpsStatus $game $dataDir $installed $Status $stale $custom

    if (-not $installed -and $giText -match 'OptiLock') {
        Write-Host ''
        Write-PfpsWarn 'This gameinfo.gi was replaced by an OptiLock config. PatronFPS will work on top of it,'
        Write-PfpsWarn 'but for a clean result restore the original first: Steam > Deadlock > Properties >'
        Write-PfpsWarn "Installed Files > 'Verify integrity of game files', then run this installer again."
    }
    if ($Status) { Write-Host ''; return }

    # The field of view chosen last time: from gameinfo.gi, or from the saved state
    # when a game update has replaced gameinfo.gi in the meantime.
    $fovCurrent = Resolve-PfpsFov 'default'
    try {
        if ($installed -and $installed.Fov) { $fovCurrent = Resolve-PfpsFov $installed.Fov }
        elseif (-not $installed -and $state -and $state.installed -and $state.fov) { $fovCurrent = Resolve-PfpsFov ([string]$state.fov) }
    }
    catch { }

    # --- what to do ---
    $action = ''
    $saveName = ''
    $loadPath = ''
    $fovChoice = $fovCurrent
    if ($fovAsked) { $fovChoice = $fovAsked }
    if ($Uninstall) { $action = 'uninstall' }
    elseif ($Preset) { $action = $Preset }
    elseif ($Save) { $action = 'save'; $saveName = $Save }
    elseif ($Load) { $action = 'load'; $loadPath = Resolve-PfpsSave $Load $dataDir }
    else {
        $items = @(
            @{ Key = 'normal'; Label = 'Normal'; Hint = 'big FPS boost, the game still looks like Deadlock' },
            @{ Key = 'extreme'; Label = 'Extreme'; Hint = 'maximum FPS for weak PCs: darker image, low-poly models, no decals' },
            @{ Key = 'save'; Label = 'Save setup'; Hint = 'keep the current gameinfo.gi, video.txt and addons as a zip file' },
            @{ Key = 'load'; Label = 'Load setup'; Hint = 'bring back a setup you saved earlier' },
            @{ Key = 'uninstall'; Label = 'Uninstall'; Hint = 'remove PatronFPS and restore your previous values' },
            @{ Key = 'quit'; Label = 'Quit'; Hint = '' }
        )
        $selected = 0
        if ($installed -and $installed.Preset -eq 'extreme') { $selected = 1 }
        if ($stale -and [string]$state.preset -eq 'extreme') { $selected = 1 }
        $action = Read-PfpsChoice -Title 'What do you want to do?' -Items $items -Selected $selected
        if ($action -eq 'normal' -or $action -eq 'extreme') {
            if (-not $fovAsked) {
                $fovChoice = Read-PfpsFovChoice $fovCurrent (Get-PfpsScreenAspect $game.VideoFiles)
                if (-not $fovChoice) { $action = '' }
            }
        }
        elseif ($action -eq 'save') {
            Write-Host ''
            $saveName = "$(Read-Host '  Name for this setup (empty = automatic)')"
        }
        elseif ($action -eq 'load') {
            $saves = @(Get-PfpsSaves $dataDir)
            $choices = New-Object 'System.Collections.Generic.List[object]'
            foreach ($s in @($saves | Select-Object -First 7)) {
                $hint = 'not readable'
                try { $hint = Get-PfpsSaveSummary (Get-PfpsSaveInfo $s.FullName) } catch { }
                $choices.Add(@{ Key = $s.FullName; Label = $s.BaseName; Hint = $hint })
            }
            $choices.Add(@{ Key = 'file'; Label = 'From a file'; Hint = 'a setup zip that someone sent you' })
            $choices.Add(@{ Key = 'cancel'; Label = 'Cancel'; Hint = '' })
            $pick = Read-PfpsChoice -Title 'Which setup?' -Items $choices.ToArray()
            if ($pick -eq 'file') {
                Write-Host ''
                Write-PfpsInfo 'Drag the zip file into this window, or paste its path, then press Enter.'
                $answer = "$(Read-Host '  Zip file (empty = cancel)')".Trim().Trim('"').Trim("'").Trim()
                $pick = ''
                if ($answer) {
                    if (Test-Path -LiteralPath $answer -PathType Leaf) { $pick = (Resolve-Path -LiteralPath $answer).ProviderPath }
                    else { Write-PfpsWarn "No file was found at '$answer'." }
                }
            }
            if (-not $pick -or $pick -eq 'cancel') { $action = '' } else { $loadPath = $pick }
        }
        if (-not $action -or $action -eq 'quit') {
            Write-Host ''
            Write-PfpsInfo 'Nothing was changed.'
            Write-Host ''
            return
        }
    }

    if ($action -eq 'save') {
        Write-Host ''
        Save-PfpsSetup $saveName $game $dataDir
        Write-Host ''
        return
    }

    if ($action -eq 'load') {
        $info = Get-PfpsSaveInfo $loadPath
        $build = Get-PfpsBuildId $game
        if ($info.buildId -and $build -and [string]$info.buildId -ne $build) {
            Write-Host ''
            Write-PfpsWarn 'This setup was saved with another version of Deadlock. Its gameinfo.gi may be'
            Write-PfpsWarn 'outdated and can cause problems. Safer: install the preset again, then save a new setup.'
            if ($menu) {
                $go = Read-PfpsChoice -Title 'Load it anyway?' -Items @(
                    @{ Key = 'no'; Label = 'No'; Hint = 'nothing is changed' },
                    @{ Key = 'yes'; Label = 'Yes'; Hint = 'a backup of the current files is made first' }
                )
                if ($go -ne 'yes') {
                    Write-Host ''
                    Write-PfpsInfo 'Nothing was changed.'
                    Write-Host ''
                    return
                }
            }
        }
    }

    if (-not $Force -and (Test-PfpsGameRunning)) {
        throw 'Deadlock is running. Close the game first, then run this again. Nothing was changed.'
    }

    Write-Host ''
    if ($action -eq 'uninstall') { Uninstall-Pfps $game $dataDir $FromBackup }
    elseif ($action -eq 'load') { Restore-PfpsSetup $loadPath $game $dataDir }
    else { Install-PfpsPreset $action $game $base $dataDir $NoLightFix $fovChoice }
    Write-Host ''
}

$pfpsFailed = $false
try {
    Invoke-PatronFPS -Preset $Preset -Uninstall ([bool]$Uninstall) -FromBackup ([bool]$FromBackup) -Status ([bool]$Status) `
        -GamePath $GamePath -SteamPath $SteamPath -Source $Source -Ref $Ref -Force ([bool]$Force) -ScriptRoot $PSScriptRoot `
        -NoLightFix ([bool]$NoLightFix) -Fov $Fov -Save $Save -Load $Load
}
catch {
    $pfpsFailed = $true
    Write-Host ''
    Write-Host "  x  $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
}
# Set an exit code when run as a script file; never call 'exit' under irm | iex,
# because that would close the user's PowerShell window.
if ($pfpsFailed -and $PSCommandPath) { exit 1 }
