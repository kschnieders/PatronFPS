<#
.SYNOPSIS
    End-to-end tests for install.ps1 against a throw-away fake Steam folder.

.DESCRIPTION
    Never touches a real Deadlock installation: everything happens in a temp
    folder and PATRONFPS_HOME is redirected there too.

    Run after editing install.ps1 or a preset:

        powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1

    Optional: -GameInfo <path> runs the same checks against a real gameinfo.gi
    (it is copied, the original is not modified).
#>
param([string]$GameInfo)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repo 'install.ps1'
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("patronfps-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$script:failed = 0
$script:passed = 0

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { $script:passed++; Write-Host "  pass  $Name" -ForegroundColor Green }
    else { $script:failed++; Write-Host "  FAIL  $Name" -ForegroundColor Red }
}

function Get-Bytes { param([string]$Path) return [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path)) }

function Invoke-Installer {
    # Runs the installer quietly and returns $true when it succeeded.
    $global:LASTEXITCODE = 0
    & $installer @args -SteamPath $script:steam -Force *> $null
    return ($LASTEXITCODE -eq 0)
}

function Get-InstalledHeader {
    # The marker line the installer writes into gameinfo.gi, or ''.
    foreach ($line in [System.IO.File]::ReadAllLines($script:gi)) { if ($line -match '\[PatronFPS\] preset=') { return $line } }
    return ''
}

function Get-PresetPairs {
    # Independent, deliberately simple reader for the preset files.
    param([string]$Preset, [string]$File)
    $map = [ordered]@{}
    foreach ($layer in @('common', $Preset)) {
        foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $repo "presets\$layer\$File"))) {
            if ($line -match '^\s*"?([A-Za-z0-9_.]+)"?\s+"([^"]*)"') { $map[$Matches[1].ToLowerInvariant()] = $Matches[2] }
        }
    }
    return $map
}

function Get-ActiveValues {
    # All non-commented  key "value"  lines of a file: key -> list of values.
    param([string]$Path)
    $values = @{}
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        $t = $line.Trim()
        if ($t.StartsWith('//')) { continue }
        if ($t -match '^"?([A-Za-z0-9_.]+)"?\s+"?([^"]*?)"?\s*(//.*)?$') {
            $k = $Matches[1].ToLowerInvariant()
            if (-not $values.ContainsKey($k)) { $values[$k] = New-Object System.Collections.ArrayList }
            [void]$values[$k].Add($Matches[2])
        }
    }
    return $values
}

function Test-Balanced {
    param([string]$Path)
    $depth = 0
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        $code = ($line -replace '"[^"]*"', '') -replace '//.*$', ''
        $depth += ($code.ToCharArray() | Where-Object { $_ -eq '{' }).Count
        $depth -= ($code.ToCharArray() | Where-Object { $_ -eq '}' }).Count
        if ($depth -lt 0) { return $false }
    }
    return ($depth -eq 0)
}

$fixtureGameInfo = @'
"GameInfo"
{
	game 		"citadel"
	title 		"Citadel"
	FileSystem
	{
		SearchPaths
		{
			// a comment with { braces } that must be ignored
			Game				citadel
			Game				core
		}
		"UserSettingsPathID"		"USRLOCAL"
	}
	RenderSystem
	{
		IndexBufferPoolSizeMB 32
		"MinStreamingPoolSizeMB"	"1024"
		"SomeUrl"	"http://example.invalid//path"
	}
	WorldRenderer
	{
		GrassCastsShadows				1
	}
	SceneSystem
	{
		CSMCascadeResolution 2048
		VolumetricFog 1 // trailing comment
		CubemapFog 1
	}
	ConVars
	{
		"rate"
		{
			"min"		"133120"
			"default"	"786432"
		}
		"fps_max"		"400"
		"LB_Cubemap_Normalization_Max" 		"1"
		"lb_cubemap_normalization_max" 		"0.5"
		"cl_max_particle_pvs_aabb_edge_length" "100"
		"r_grass_quality" "0"
	}
	Memory
	{
		"EstimatedMaxCPUMemUsageMB"	"1"
	}
}
'@

$fixtureVideo = @'
"video.cfg"
{
	"Version"		"16"
	"VendorID"		"4318"
	"DeviceID"		"9988"
	"setting.cpu_level"		"3"
	"setting.defaultres"		"2560"
	"setting.defaultresheight"		"1440"
	"setting.fullscreen"		"1"
	"setting.fps_max"		"237"
	"setting.mat_viewportscale"		"0.770000"
	"setting.r_citadel_upscaling"		"2"
	"setting.r_shadows"		"1"
	"setting.r_effects_bloom"		"true"
	"setting.r_texture_stream_mip_bias"		"0"
}
'@

$script:lightDir = 'models/props_gameplay/sinners_sacrifice_vault/materials'
$script:lightPath = "$($script:lightDir)/lights_multimode_sequencer_emmisive_mask_psd_deadbeef.vtex_c"

function Get-TestCrc32 {
    # Plain bitwise CRC-32, independent of the installer's implementation.
    param([byte[]]$Bytes)
    $crc = [uint32]::MaxValue
    foreach ($b in $Bytes) {
        $crc = $crc -bxor $b
        for ($i = 0; $i -lt 8; $i++) {
            if ($crc -band 1) { $crc = ($crc -shr 1) -bxor [uint32]3988292384 } else { $crc = $crc -shr 1 }
        }
    }
    return [uint32]($crc -bxor [uint32]::MaxValue)
}

function New-FakeTexture {
    # Minimal compiled texture: 16x16, R11_EAC (8 bytes per 4x4 block), 3 mip levels
    # stored smallest first and filled with 0xA2 / 0xA1 / 0xA0.
    $ms = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter($ms)
    $w.Write([uint32]68); $w.Write([uint16]12); $w.Write([uint16]1); $w.Write([uint32]8); $w.Write([uint32]1)
    $w.Write([byte[]][System.Text.Encoding]::ASCII.GetBytes('DATA')); $w.Write([uint32]8); $w.Write([uint32]40)
    $w.Write([uint16]1); $w.Write([uint16]0); $w.Write([byte[]]::new(16))
    $w.Write([uint16]16); $w.Write([uint16]16); $w.Write([uint16]1); $w.Write([byte]27); $w.Write([byte]3)
    $w.Write([uint32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    foreach ($mip in @(@(8, 0xA2), @(32, 0xA1), @(128, 0xA0))) { for ($i = 0; $i -lt $mip[0]; $i++) { $w.Write([byte]$mip[1]) } }
    $w.Flush()
    return , $ms.ToArray()
}

function New-FakePak {
    # Writes pak01_dir.vpk (directory only) + pak01_000.vpk (data), like the real game.
    param([string]$Citadel)
    $files = [ordered]@{
        $script:lightPath                              = (New-FakeTexture)
        "$($script:lightDir)/reel_color_psd_0001.vtex_c" = [byte[]](1..40)
        'models/other/thing.vmdl_c'                    = [byte[]](1..25)
        'readme.txt'                                   = [System.Text.Encoding]::ASCII.GetBytes('not the marker')
    }
    $utf8 = [System.Text.Encoding]::UTF8
    $tree = New-Object System.IO.MemoryStream; $t = New-Object System.IO.BinaryWriter($tree)
    $data = New-Object System.IO.MemoryStream
    $data.Write([byte[]]::new(13), 0, 13)   # so offsets are not zero
    foreach ($ext in @('vtex_c', 'vmdl_c', 'txt')) {
        $t.Write([byte[]]$utf8.GetBytes($ext)); $t.Write([byte]0)
        $dirs = [ordered]@{}
        foreach ($path in $files.Keys) {
            if (-not $path.EndsWith(".$ext")) { continue }
            $slash = $path.LastIndexOf('/')
            $dir = ' '; if ($slash -ge 0) { $dir = $path.Substring(0, $slash) }
            if (-not $dirs.Contains($dir)) { $dirs[$dir] = @() }
            $dirs[$dir] += $path
        }
        foreach ($dir in $dirs.Keys) {
            $t.Write([byte[]]$utf8.GetBytes($dir)); $t.Write([byte]0)
            foreach ($path in $dirs[$dir]) {
                $name = $path.Substring($path.LastIndexOf('/') + 1); $name = $name.Substring(0, $name.Length - $ext.Length - 1)
                $bytes = [byte[]]$files[$path]
                $t.Write([byte[]]$utf8.GetBytes($name)); $t.Write([byte]0)
                $t.Write([uint32](Get-TestCrc32 $bytes)); $t.Write([uint16]0); $t.Write([uint16]0)
                $t.Write([uint32]$data.Length); $t.Write([uint32]$bytes.Length); $t.Write([uint16]65535)
                $data.Write($bytes, 0, $bytes.Length)
            }
            $t.Write([byte]0)
        }
        $t.Write([byte]0)
    }
    $t.Write([byte]0); $t.Flush()
    $out = New-Object System.IO.MemoryStream; $o = New-Object System.IO.BinaryWriter($out)
    $o.Write([uint32]0x55aa1234); $o.Write([uint32]2); $o.Write([uint32]$tree.Length)
    $o.Write([uint32]0); $o.Write([uint32]0); $o.Write([uint32]0); $o.Write([uint32]0)
    $o.Write([byte[]]$tree.ToArray()); $o.Flush()
    [System.IO.File]::WriteAllBytes((Join-Path $Citadel 'pak01_dir.vpk'), $out.ToArray())
    [System.IO.File]::WriteAllBytes((Join-Path $Citadel 'pak01_000.vpk'), $data.ToArray())
}

function Read-TestVpk {
    # Independent reader for a single-file VPK v2: path -> bytes.
    param([string]$Path)
    $b = [System.IO.File]::ReadAllBytes($Path)
    $result = @{}
    if ([System.BitConverter]::ToUInt32($b, 0) -ne 0x55aa1234 -or [System.BitConverter]::ToUInt32($b, 4) -ne 2) { return $result }
    $treeSize = [System.BitConverter]::ToUInt32($b, 8)
    $dataStart = 28 + $treeSize
    $script:vp = 28
    function Next-String { $s = $script:vp; while ($b[$script:vp] -ne 0) { $script:vp++ }; $v = [System.Text.Encoding]::UTF8.GetString($b, $s, $script:vp - $s); $script:vp++; return $v }
    while ($true) {
        $ext = Next-String; if ($ext -eq '') { break }
        while ($true) {
            $dir = Next-String; if ($dir -eq '') { break }
            while ($true) {
                $name = Next-String; if ($name -eq '') { break }
                $crc = [System.BitConverter]::ToUInt32($b, $script:vp); $offset = [System.BitConverter]::ToUInt32($b, $script:vp + 8); $length = [System.BitConverter]::ToUInt32($b, $script:vp + 12)
                $script:vp += 18
                $bytes = [byte[]]::new($length); [Array]::Copy($b, $dataStart + $offset, $bytes, 0, $length)
                $full = "$name.$ext"; if ($dir -ne ' ') { $full = "$dir/$name.$ext" }
                $result[$full] = @{ Bytes = $bytes; CrcOk = ((Get-TestCrc32 $bytes) -eq $crc) }
            }
        }
    }
    return $result
}

function Get-AddonVpks { return @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $script:gi) 'addons') -Filter 'pak*_dir.vpk' -File -ErrorAction SilentlyContinue) }

function New-FakeSteam {
    param([string]$Name, [string]$GameInfoText, [string]$VideoText, [switch]$NoPak)
    $root = Join-Path $work $Name
    $script:steam = Join-Path $root 'Steam'
    $library = Join-Path $root 'Library'
    $citadel = Join-Path $library 'steamapps\common\Deadlock\game\citadel'
    $cfg = Join-Path $script:steam 'userdata\42\1422450\local\cfg'
    New-Item -ItemType Directory -Force -Path $citadel, $cfg, (Join-Path $script:steam 'steamapps') | Out-Null
    $vdf = "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"" + $library.Replace('\', '\\') + "`"`n`t}`n}`n"
    [System.IO.File]::WriteAllText((Join-Path $script:steam 'steamapps\libraryfolders.vdf'), $vdf)
    [System.IO.File]::WriteAllText((Join-Path $library 'steamapps\appmanifest_1422450.acf'), "`"AppState`"`n{`n`t`"installdir`"`t`t`"Deadlock`"`n}`n")
    $script:gi = Join-Path $citadel 'gameinfo.gi'
    $script:video = Join-Path $cfg 'video.txt'
    [System.IO.File]::WriteAllText($script:gi, $GameInfoText)
    if ($VideoText) { [System.IO.File]::WriteAllText($script:video, $VideoText) }
    if (-not $NoPak) { New-FakePak $citadel }
    $env:PATRONFPS_HOME = Join-Path $root 'data'
}

function Test-Scenario {
    param([string]$Label, [string]$GameInfoText, [string]$VideoText)
    Write-Host ''
    Write-Host "== $Label ==" -ForegroundColor Cyan
    New-FakeSteam ($Label -replace '\W', '_') $GameInfoText $VideoText
    $gi0 = Get-Bytes $script:gi
    $video0 = Get-Bytes $script:video

    foreach ($preset in @('normal', 'extreme')) {
        Assert-True (Invoke-Installer -Preset $preset) "install $preset succeeds"
        Assert-True (Test-Balanced $script:gi) "$preset - braces still balanced"

        $active = Get-ActiveValues $script:gi
        $wrong = @()
        $wanted = Get-PresetPairs $preset 'gameinfo.cfg'
        foreach ($key in $wanted.Keys) {
            if (-not $active.ContainsKey($key) -or $active[$key].Count -ne 1 -or $active[$key][0] -cne $wanted[$key]) { $wrong += $key }
        }
        Assert-True ($wrong.Count -eq 0) "$preset - all $($wanted.Count) gameinfo values active exactly once $(if ($wrong) { '(wrong: ' + (($wrong | Select-Object -First 5) -join ', ') + ')' })"

        $activeVideo = Get-ActiveValues $script:video
        $wrong = @()
        $wanted = Get-PresetPairs $preset 'video.cfg'
        foreach ($key in $wanted.Keys) {
            if (-not $activeVideo.ContainsKey($key) -or $activeVideo[$key].Count -ne 1 -or $activeVideo[$key][0] -cne $wanted[$key]) { $wrong += $key }
        }
        Assert-True ($wrong.Count -eq 0) "$preset - all $($wanted.Count) video.txt values set exactly once $(if ($wrong) { '(wrong: ' + (($wrong | Select-Object -First 5) -join ', ') + ')' })"
        Assert-True (Test-Balanced $script:video) "$preset - video.txt braces balanced"

        $before = Get-Bytes $script:gi
        [void](Invoke-Installer -Preset $preset)
        Assert-True ((Get-Bytes $script:gi) -eq $before) "$preset - installing twice gives the same file"

        # The light fix belongs to every preset that blurs textures at all.
        $needsFix = ([double](Get-PresetPairs $preset 'video.cfg')['setting.r_texture_stream_mip_bias'] -gt 0)
        $vpks = Get-AddonVpks
        $mounted = [bool]((Get-ActiveValues $script:gi)['game'] -contains 'citadel/addons')
        if ($needsFix) {
            Assert-True ($vpks.Count -eq 1 -and $vpks[0].Name -eq 'pak01_dir.vpk') "$preset - light fix VPK written once, to the first free slot"
            Assert-True $mounted "$preset - gameinfo.gi mounts citadel/addons"
        }
        else {
            Assert-True ($vpks.Count -eq 0 -and -not $mounted) "$preset - no light fix and no addons search path"
        }
    }

    $vpk = Read-TestVpk (Get-AddonVpks)[0].FullName
    $texture = $vpk[$script:lightPath]
    Assert-True ($vpk.Count -eq 2 -and $vpk.ContainsKey('patronfps_lightfix.txt') -and $null -ne $texture) 'light fix contains only the light texture and the note'
    Assert-True ($texture.CrcOk -and $vpk['patronfps_lightfix.txt'].CrcOk) 'light fix: stored checksums are correct'
    $tb = [byte[]]$texture.Bytes
    $pixels = @($tb[68..($tb.Length - 1)] | Sort-Object -Unique)
    Assert-True ($tb.Length -eq 68 + 128 -and $pixels.Count -eq 1 -and $pixels[0] -eq 0xA0) 'light fix: only the largest mip level is kept'
    Assert-True ([System.BitConverter]::ToUInt16($tb, 30) -eq 8 -and $tb[55] -eq 1 -and $tb[54] -eq 27 -and [System.BitConverter]::ToUInt16($tb, 48) -eq 16) 'light fix: NO_LOD flag set, one mip, rest of the header unchanged'

    [void](Invoke-Installer -Preset normal)
    Assert-True ((Get-AddonVpks).Count -eq 1 -and ((Get-ActiveValues $script:gi)['game'] -contains 'citadel/addons')) 'switching back to normal keeps exactly one light fix'
    [void](Invoke-Installer -Preset extreme)

    Assert-True (Invoke-Installer -Uninstall) 'uninstall succeeds'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0) 'uninstall: gameinfo.gi byte-identical to original'
    Assert-True ((Get-Bytes $script:video) -eq $video0) 'uninstall: video.txt byte-identical to original'
    Assert-True ((Get-AddonVpks).Count -eq 0) 'uninstall: light fix VPK removed'
}

try {
    New-Item -ItemType Directory -Force -Path $work | Out-Null

    $lf = $fixtureGameInfo -replace "`r`n", "`n"
    $crlf = $lf -replace "`n", "`r`n"
    $videoLf = $fixtureVideo -replace "`r`n", "`n"
    $videoCrlf = $videoLf -replace "`n", "`r`n"

    Test-Scenario 'fixture, CRLF line endings' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    Test-Scenario 'fixture, LF line endings, no final newline' $lf $videoLf
    if ($GameInfo) {
        $enc = [System.Text.Encoding]::GetEncoding(28591)
        Test-Scenario "real file $(Split-Path -Leaf (Split-Path -Parent $GameInfo))" ($enc.GetString([System.IO.File]::ReadAllBytes($GameInfo))) ($videoCrlf + "`r`n")
    }

    Write-Host ''
    Write-Host '== user settings are preserved ==' -ForegroundColor Cyan
    New-FakeSteam 'preserve' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    [void](Invoke-Installer -Preset extreme)
    $v = Get-ActiveValues $script:video
    Assert-True ($v['setting.defaultres'][0] -eq '2560' -and $v['setting.fullscreen'][0] -eq '1') 'resolution and window mode untouched'
    Assert-True ($v['setting.fps_max'][0] -eq '237') 'FPS limit untouched'
    Assert-True ($v['setting.mat_viewportscale'][0] -eq '0.770000' -and $v['setting.r_citadel_upscaling'][0] -eq '2') 'render scale and upscaling untouched'
    $g = Get-ActiveValues $script:gi
    Assert-True ($g['fps_max'][0] -eq '400' -and $g['usersettingspathid'][0] -eq 'USRLOCAL') 'unrelated gameinfo.gi keys untouched'

    Write-Host ''
    Write-Host '== light fix next to other mods ==' -ForegroundColor Cyan
    New-FakeSteam 'mods' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    $addons = Join-Path (Split-Path -Parent $script:gi) 'addons'
    New-Item -ItemType Directory -Force -Path $addons | Out-Null
    Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $script:gi) 'pak01_dir.vpk') -Destination (Join-Path $addons 'pak01_dir.vpk')   # someone else's mod
    [System.IO.File]::WriteAllText((Join-Path $addons 'pak02_dir.vpk'), 'not even a vpk')
    $foreign = Get-Bytes (Join-Path $addons 'pak01_dir.vpk')
    [void](Invoke-Installer -Preset extreme)
    Assert-True ((Test-Path (Join-Path $addons 'pak03_dir.vpk')) -and (Read-TestVpk (Join-Path $addons 'pak03_dir.vpk')).ContainsKey('patronfps_lightfix.txt')) 'light fix takes the next free slot'
    [void](Invoke-Installer -Preset extreme)
    Assert-True ((Get-AddonVpks).Count -eq 3) 're-installing reuses the same slot'
    [void](Invoke-Installer -Uninstall)
    Assert-True ((Get-AddonVpks).Count -eq 2 -and (Get-Bytes (Join-Path $addons 'pak01_dir.vpk')) -eq $foreign -and (Test-Path (Join-Path $addons 'pak02_dir.vpk'))) 'uninstall removes only its own VPK'

    Write-Host ''
    Write-Host '== gameinfo.gi that already mounts addons ==' -ForegroundColor Cyan
    $modded = ($crlf + "`r`n").Replace("`t`t`tGame`t`t`t`tcitadel`r`n", "`t`t`tGame`t`t`t`tcitadel/addons`r`n`t`t`tMod`t`t`t`t`tcitadel`r`n`t`t`tWrite`t`t`t`tcitadel`r`n`t`t`tGame`t`t`t`tcitadel`r`n")
    New-FakeSteam 'modded' $modded ($videoCrlf + "`r`n")
    $gi0 = Get-Bytes $script:gi
    [void](Invoke-Installer -Preset extreme)
    $g = Get-ActiveValues $script:gi
    Assert-True (@($g['game'] | Where-Object { $_ -eq 'citadel/addons' }).Count -eq 1 -and $g['mod'].Count -eq 1 -and (Get-AddonVpks).Count -eq 1) 'existing search paths are reused, none added twice'
    [void](Invoke-Installer -Uninstall)
    Assert-True ((Get-Bytes $script:gi) -eq $gi0) 'uninstall keeps the existing search paths'

    Write-Host ''
    Write-Host '== light fix cannot be built ==' -ForegroundColor Cyan
    New-FakeSteam 'nopak' ($crlf + "`r`n") ($videoCrlf + "`r`n") -NoPak
    Assert-True (Invoke-Installer -Preset extreme) 'extreme still installs without pak01'
    Assert-True ((Get-ActiveValues $script:video)['setting.r_texture_stream_mip_bias'][0] -eq '0' -and (Get-AddonVpks).Count -eq 0) 'texture blur falls back to 0, no VPK'
    Assert-True (-not ((Get-ActiveValues $script:gi)['game'] -contains 'citadel/addons')) 'no addons search path without a light fix'
    New-FakeSteam 'optout' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    [void](Invoke-Installer -Preset extreme -NoLightFix)
    Assert-True ((Get-ActiveValues $script:video)['setting.r_texture_stream_mip_bias'][0] -eq '0' -and (Get-AddonVpks).Count -eq 0) '-NoLightFix: blur 0, no VPK'
    New-FakeSteam 'badtex' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    $part = Join-Path (Split-Path -Parent $script:gi) 'pak01_000.vpk'
    $pb = [System.IO.File]::ReadAllBytes($part); $pb[100] = $pb[100] -bxor 0xFF; [System.IO.File]::WriteAllBytes($part, $pb)
    [void](Invoke-Installer -Preset extreme)
    Assert-True ((Get-ActiveValues $script:video)['setting.r_texture_stream_mip_bias'][0] -eq '0' -and (Get-AddonVpks).Count -eq 0) 'damaged game archive: checksum mismatch detected, blur 0, no VPK'

    Write-Host ''
    Write-Host '== game update between install and uninstall ==' -ForegroundColor Cyan
    New-FakeSteam 'update' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    $video0 = Get-Bytes $script:video
    [void](Invoke-Installer -Preset normal)
    # Steam replaces gameinfo.gi with a newer version; video.txt keeps the tweaks.
    $updated = ($crlf + "`r`n").Replace('"fps_max"		"400"', "`"fps_max`"`t`t`"400`"`r`n`t`t`"brand_new_convar`"`t`t`"1`"")
    [System.IO.File]::WriteAllText($script:gi, $updated)
    $updated0 = Get-Bytes $script:gi
    Assert-True (Invoke-Installer -Preset normal) 're-install on the updated file succeeds'
    Assert-True ((Get-ActiveValues $script:gi)['brand_new_convar'][0] -eq '1') 'new Valve content is kept'
    [void](Invoke-Installer -Uninstall)
    Assert-True ((Get-Bytes $script:gi) -eq $updated0) 'uninstall returns the updated gameinfo.gi, not an old copy'
    Assert-True ((Get-Bytes $script:video) -eq $video0) 'video.txt returns to the values from before the first install'

    Write-Host ''
    Write-Host '== restore from backup ==' -ForegroundColor Cyan
    New-FakeSteam 'frombackup' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    $gi0 = Get-Bytes $script:gi
    $video0 = Get-Bytes $script:video
    [void](Invoke-Installer -Preset normal)
    [void](Invoke-Installer -Preset extreme)
    [System.IO.File]::WriteAllText($script:gi, 'garbage')
    Assert-True (Invoke-Installer -Uninstall -FromBackup) 'uninstall -FromBackup succeeds'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'both files equal the first backup'
    Assert-True ((Get-AddonVpks).Count -eq 0) 'light fix VPK removed as well'

    Write-Host ''
    Write-Host '== failure cases change nothing ==' -ForegroundColor Cyan
    New-FakeSteam 'novideo' ($crlf + "`r`n") ''
    $gi0 = Get-Bytes $script:gi
    Assert-True (-not (Invoke-Installer -Preset normal)) 'missing video.txt is reported as an error'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0) 'gameinfo.gi untouched when video.txt is missing'
    Assert-True (-not (Invoke-Installer -Preset potato)) 'unknown preset is rejected'
    Assert-True (-not (Invoke-Installer -Preset normal -GamePath (Join-Path $work 'nope'))) 'wrong -GamePath is rejected'
    Assert-True (Invoke-Installer -Status) '-Status works'

    Write-Host ''
    Write-Host '== field of view ==' -ForegroundColor Cyan
    New-FakeSteam 'fov' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    function Get-Aspect { $v = (Get-ActiveValues $script:gi)['r_aspectratio']; if ($v) { return (@($v) -join ',') }; return '' }
    $gi0 = Get-Bytes $script:gi
    $video0 = Get-Bytes $script:video
    [void](Invoke-Installer -Preset normal)
    $before = Get-Aspect
    Assert-True (Invoke-Installer -Preset normal -Fov 100) '-Fov 100 installs'
    Assert-True ((Get-Aspect) -eq '2.49') '-Fov 100 sets r_aspectratio 2.49, active exactly once'
    [void](Invoke-Installer -Preset extreme)
    Assert-True ((Get-Aspect) -eq '2.49') 'switching presets without -Fov keeps the choice'
    [void](Invoke-Installer -Preset normal -Fov 95)
    Assert-True ((Get-Aspect) -eq '2.32') '-Fov 95 is interpolated to 2.32'
    [void](Invoke-Installer -Preset normal -Fov 2.3)
    Assert-True ((Get-Aspect) -eq '2.3') 'a raw r_aspectratio value is accepted'
    $giFov = Get-Bytes $script:gi
    Assert-True (-not (Invoke-Installer -Preset normal -Fov 200)) 'an invalid -Fov is rejected'
    Assert-True ((Get-Bytes $script:gi) -eq $giFov) 'an invalid -Fov changes nothing'
    # Steam's file check puts the original gameinfo.gi back but leaves video.txt alone.
    [System.IO.File]::WriteAllBytes($script:gi, [System.Convert]::FromBase64String($gi0))
    Assert-True (Invoke-Installer -Status) '-Status works after Steam reset gameinfo.gi'
    [void](Invoke-Installer -Preset normal)
    Assert-True ((Get-Aspect) -eq '2.3') 'the choice survives a gameinfo.gi reset'
    [void](Invoke-Installer -Preset normal -Fov default)
    Assert-True ((Get-Aspect) -eq $before) '-Fov default removes it again'
    [void](Invoke-Installer -Uninstall)
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'uninstall is byte-identical after FOV changes'
    [void](Invoke-Installer -Preset normal)
    [System.IO.File]::WriteAllBytes($script:gi, [System.Convert]::FromBase64String($gi0))
    [void](Invoke-Installer -Uninstall)
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'uninstall restores video.txt when Steam already reset gameinfo.gi'

    Write-Host ''
    Write-Host '== menu without a console window (typed answers) ==' -ForegroundColor Cyan
    New-FakeSteam 'menu' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    $gi0 = Get-Bytes $script:gi
    $video0 = Get-Bytes $script:video
    $null = ('1', '3') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-InstalledHeader) -match 'preset=normal .* fov=100 ' -and (Get-Aspect) -eq '2.49') 'answers "1" and "3": Normal with FOV 100'
    $null = ('2') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-InstalledHeader) -match 'preset=extreme .* fov=100 ' -and (Get-Aspect) -eq '2.49') 'answer "2", then end of input: Extreme, FOV kept'
    $giMenu = Get-Bytes $script:gi
    $null = ('q') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-Bytes $script:gi) -eq $giMenu) 'answer "q" changes nothing'
    $null = ('1', 'q') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-Bytes $script:gi) -eq $giMenu) 'cancelling at the FOV question changes nothing'
    $null = ('uninstall') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'answer "uninstall" restores both files'

    Write-Host ''
    Write-Host '== saved setups ==' -ForegroundColor Cyan
    New-FakeSteam 'saves' ($crlf + "`r`n") ($videoCrlf + "`r`n")
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $gi0 = Get-Bytes $script:gi
    $video0 = Get-Bytes $script:video
    $savesDir = Join-Path $env:PATRONFPS_HOME 'saves'
    $addons = Join-Path (Split-Path -Parent $script:gi) 'addons'
    $fixFile = Join-Path $addons 'pak01_dir.vpk'
    $mod7 = Join-Path $addons 'pak07_dir.vpk'
    $mod9 = Join-Path $addons 'pak09_dir.vpk'

    Assert-True (Invoke-Installer -Save original) '-Save works before anything is installed'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'saving changes nothing'
    [void](Invoke-Installer -Preset extreme -Fov 100)
    [System.IO.File]::WriteAllText($mod7, 'some other mod')
    $giX = Get-Bytes $script:gi
    $videoX = Get-Bytes $script:video
    $fixX = Get-Bytes $fixFile
    Assert-True (Invoke-Installer -Save 'my favourite') '-Save works with a preset installed'
    $zipPath = Join-Path $savesDir 'my favourite.zip'
    $z = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    $names = @($z.Entries | ForEach-Object { $_.FullName })
    $z.Dispose()
    $missing = @('manifest.json', 'gameinfo.gi', 'video-1.txt', 'addons/pak01_dir.vpk', 'addons/pak07_dir.vpk' | Where-Object { $names -notcontains $_ })
    Assert-True ($missing.Count -eq 0) "the zip holds gameinfo.gi, video.txt, the addons and a manifest $(if ($missing) { '(missing: ' + ($missing -join ', ') + ')' })"
    [void](Invoke-Installer -Save 'my favourite')
    Assert-True (Test-Path -LiteralPath (Join-Path $savesDir 'my favourite-2.zip')) 'saving under a used name never overwrites'

    [void](Invoke-Installer -Uninstall)
    [System.IO.File]::WriteAllText($mod7, 'changed')
    [System.IO.File]::WriteAllText($mod9, 'installed later')
    Assert-True (Invoke-Installer -Load 'my favourite') '-Load by name works'
    Assert-True ((Get-Bytes $script:gi) -eq $giX -and (Get-Bytes $script:video) -eq $videoX) 'gameinfo.gi and video.txt are exactly as saved'
    Assert-True ((Test-Path -LiteralPath $fixFile) -and (Get-Bytes $fixFile) -eq $fixX -and [System.IO.File]::ReadAllText($mod7) -eq 'some other mod') 'saved addon files are restored'
    Assert-True ([System.IO.File]::ReadAllText($mod9) -eq 'installed later') 'addon files that are not part of the setup are left alone'
    Assert-True (Invoke-Installer -Uninstall) 'uninstall works after loading'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'uninstall after loading returns to the original files'

    [void](Invoke-Installer -Preset normal)
    Assert-True (Invoke-Installer -Load original) 'loading the setup saved before the install works'
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0 -and -not (Test-Path -LiteralPath $fixFile)) 'original files are back and the light fix is gone'
    $st = [System.IO.File]::ReadAllText((Join-Path $env:PATRONFPS_HOME 'state.json')) | ConvertFrom-Json
    Assert-True (-not $st.installed) 'PatronFPS then counts as not installed'

    $giNow = Get-Bytes $script:gi
    Assert-True (-not (Invoke-Installer -Load 'does not exist')) 'an unknown setup name is rejected'
    Assert-True (-not (Invoke-Installer -Load $installer)) 'a file that is not a saved setup is rejected'
    $evil = Join-Path $work 'evil.zip'
    Copy-Item -LiteralPath $zipPath -Destination $evil
    $z = [System.IO.Compression.ZipFile]::Open($evil, 'Update')
    $e = $z.GetEntry('manifest.json')
    $r = New-Object System.IO.StreamReader($e.Open())
    $json = $r.ReadToEnd()
    $r.Dispose()
    $e.Delete()
    $w = New-Object System.IO.StreamWriter($z.CreateEntry('manifest.json').Open())
    $w.Write($json.Replace('"pak07_dir.vpk"', '"..\\evil.vpk"'))
    $w.Dispose()
    $z.Dispose()
    Assert-True ($json.Contains('"pak07_dir.vpk"') -and -not (Invoke-Installer -Load $evil)) 'a setup whose file name leaves the addons folder is rejected'
    Assert-True ((Get-Bytes $script:gi) -eq $giNow -and -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $addons) 'evil.vpk'))) 'rejected setups change nothing'
    Assert-True (-not (Invoke-Installer -Save x -Load y)) '-Save and -Load together are rejected'

    $null = ('3', 'from menu') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True (Test-Path -LiteralPath (Join-Path $savesDir 'from menu.zip')) 'menu: answer "3" and a name save a setup'
    [void](Invoke-Installer -Preset normal)
    $null = ('4', 'original') | & powershell -NoProfile -ExecutionPolicy Bypass -File $installer -SteamPath $script:steam -Force 2>&1
    Assert-True ((Get-Bytes $script:gi) -eq $gi0 -and (Get-Bytes $script:video) -eq $video0) 'menu: answer "4" and the name load a setup'

    Write-Host ''
    Write-Host '== sharing a setup with another PC ==' -ForegroundColor Cyan
    [void](Invoke-Installer -Preset extreme -Fov 100)
    $giA = Get-Bytes $script:gi
    [void](Invoke-Installer -Save share)
    $shared = Join-Path $work 'share.zip'
    Copy-Item -LiteralPath (Join-Path $savesDir 'share.zip') -Destination $shared
    $z = [System.IO.Compression.ZipFile]::OpenRead($shared)
    $r = New-Object System.IO.StreamReader($z.GetEntry('manifest.json').Open())
    $manifestText = $r.ReadToEnd()
    $r.Dispose()
    $z.Dispose()
    Assert-True ($manifestText -match '"gameInfoId"' -and $manifestText -notmatch 'steamapps' -and $manifestText -notmatch ':\\' -and $manifestText -notmatch '\\\\') 'the zip holds no file paths'

    # Another PC: other folders, other graphics card, other screen, other FPS limit.
    New-FakeSteam 'otherpc' ($crlf + "`r`n") ($videoCrlf.Replace('"9988"', '"1234"').Replace('"2560"', '"1920"').Replace('"237"', '"144"') + "`r`n")
    $giB0 = Get-Bytes $script:gi
    $videoB0 = Get-Bytes $script:video
    $addonsB = Join-Path (Split-Path -Parent $script:gi) 'addons'
    New-Item -ItemType Directory -Force -Path $addonsB | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $addonsB 'pak07_dir.vpk'), 'my own mod')
    Assert-True (Invoke-Installer -Load $shared) 'loading a setup from another PC works'
    Assert-True ((Get-Bytes $script:gi) -eq $giA) 'gameinfo.gi is taken over'
    $videoText = [System.IO.File]::ReadAllText($script:video)
    $v = Get-ActiveValues $script:video
    Assert-True ($videoText -match '"DeviceID"\s+"1234"' -and $v['setting.defaultres'][0] -eq '1920' -and $v['setting.fps_max'][0] -eq '144') 'this PC keeps its graphics card id, resolution and FPS limit'
    $wanted = Get-PresetPairs extreme 'video.cfg'
    $bad = @($wanted.Keys | Where-Object { -not $v.ContainsKey($_) -or $v[$_][0] -ne $wanted[$_] })
    Assert-True ($bad.Count -eq 0) "the quality settings are taken over $(if ($bad) { '(wrong: ' + (($bad | Select-Object -First 5) -join ', ') + ')' })"
    Assert-True ((Test-Path -LiteralPath (Join-Path $addonsB 'pak01_dir.vpk')) -and [System.IO.File]::ReadAllText((Join-Path $addonsB 'pak07_dir.vpk')) -eq 'some other mod' -and (Test-Path -LiteralPath (Join-Path $addonsB 'pak09_dir.vpk'))) 'the light fix and the shared addon files are there on the other PC'
    Assert-True (Invoke-Installer -Uninstall) 'uninstall on the other PC works'
    Assert-True ((Get-Bytes $script:gi) -eq $giB0 -and (Get-Bytes $script:video) -eq $videoB0) 'uninstall returns the other PC to its own gameinfo.gi and video.txt'
    Assert-True ((Get-AddonVpks).Count -eq 1 -and [System.IO.File]::ReadAllText((Join-Path $addonsB 'pak07_dir.vpk')) -eq 'my own mod') 'uninstall removes the shared addon files and puts the own one back'

    # A setup whose gameinfo.gi was not made by PatronFPS.
    New-FakeSteam 'custompc' (($crlf + "`r`n") -replace '("fps_max"\s+)"400"', '$1"999"') ($videoCrlf + "`r`n")
    $giCustom = Get-Bytes $script:gi
    [void](Invoke-Installer -Save custom)
    $customZip = Join-Path $work 'custom.zip'
    Copy-Item -LiteralPath (Join-Path $env:PATRONFPS_HOME 'saves\custom.zip') -Destination $customZip
    New-FakeSteam 'otherpc2' ($crlf + "`r`n") ($videoCrlf.Replace('"2560"', '"1920"') + "`r`n")
    $giB0 = Get-Bytes $script:gi
    $videoB0 = Get-Bytes $script:video
    Assert-True ($giCustom -ne $giB0 -and (Invoke-Installer -Load $customZip)) 'loading a setup with a hand-made gameinfo.gi works'
    Assert-True ((Get-Bytes $script:gi) -eq $giCustom) 'the hand-made gameinfo.gi is taken over'
    Assert-True (Invoke-Installer -Status) '-Status works with such a setup loaded'
    [void](Invoke-Installer -Preset normal)
    Assert-True (Invoke-Installer -Uninstall) 'uninstall works after a preset was installed on top'
    Assert-True ((Get-Bytes $script:gi) -eq $giB0 -and (Get-Bytes $script:video) -eq $videoB0) 'uninstall puts the own gameinfo.gi and video.txt back'
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\PATRONFPS_HOME -ErrorAction SilentlyContinue
}

Write-Host ''
if ($script:failed -gt 0) {
    Write-Host "$($script:failed) failed, $($script:passed) passed" -ForegroundColor Red
    exit 1
}
Write-Host "all $($script:passed) checks passed" -ForegroundColor Green
