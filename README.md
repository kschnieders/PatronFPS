<p align="center"><img src="assets/banner.svg" alt="PatronFPS - Deadlock FPS Boost" width="100%"></p>

# PatronFPS

FPS presets for **Deadlock** on Windows, installed with one command.

*Deutsche Anleitung: [README.de.md](README.de.md)*

PatronFPS finds your Deadlock installation, makes a backup, and applies one of two presets. You can switch presets or undo everything at any time with the same command.

## Install

1. Close Deadlock.
2. Press `Win + X` and choose **Terminal** (or **Windows PowerShell**).
3. Paste this line and press Enter:

```powershell
irm https://raw.githubusercontent.com/kschnieders/PatronFPS/main/install.ps1 | iex
```

4. Pick a preset with the arrow keys and Enter, choose a [field of view](#field-of-view), then start Deadlock.

The first start after installing can take longer than usual. If the game closes once on that first start, start it again.

## The two presets

| Preset | For whom | What you give up |
| --- | --- | --- |
| **Normal** | Most PCs. A large FPS gain while the game still looks like Deadlock. | Shadows, fog, bloom, ambient occlusion, grass and clutter, cloth and hair simulation, most glow effects. Textures are noticeably softer. |
| **Extreme** | Weak PCs that need every frame. | Everything from Normal, plus: no post-processing (the image gets darker and flatter), no decals, low-poly models at short range, shorter view distance, much blurrier textures, no HDR frame buffer. |

Both presets include the [light fix](#the-light-fix).

How much you gain depends on what limits your PC. The presets mostly take work off the graphics card, so a PC with a weak or busy graphics card gains the most. A PC with a strong graphics card at a low resolution is limited by its processor and gains little. PatronFPS has not been benchmarked yet.

To compare against the original game, use **Uninstall** first. Steam's *Verify integrity of game files* only resets `gameinfo.gi`; `video.txt` keeps the preset values.

### What PatronFPS does not touch

These stay exactly as you set them in the game:

- resolution, window mode, monitor, refresh rate
- V-Sync, FPS limit, NVIDIA Reflex
- anti-aliasing, render scale, FSR / DLSS
- brightness
- field of view and aspect ratio, unless you pick one in the installer
- camera, HUD, input, netcode and audio

## Field of view

After the preset the installer asks for a field of view: **Standard** (the game's own), **90**, **100** or a custom value. You can also pass it directly, for example `-Fov 100`.

PatronFPS changes the field of view through `r_aspectratio`: the picture is rendered for a wider screen and squeezed onto yours. You see more to the left and right, and everything looks narrower, about 17 % at 90 and about 29 % at 100 on a 16:9 screen. The degree values are approximate (80 = 1.75, 90 = 2.15, 100 = 2.49). Choose **Standard** to remove it again.

## Save and load a setup

When the game runs the way you like it, choose **Save setup** in the menu and give it a name. PatronFPS packs the current `gameinfo.gi`, every `video.txt` and the files in `game\citadel\addons` into one zip file in `%LOCALAPPDATA%\PatronFPS\saves` and shows you the full path. Saving changes nothing in the game.

**Load setup** lists your saved setups and puts the chosen one back. Before that it backs up the current `gameinfo.gi` and `video.txt`. Addon files that are not part of the saved setup stay where they are. Uninstall still works afterwards, because the undo information is saved with the setup.

A setup saved before a Deadlock update contains the old `gameinfo.gi`. The installer warns you when the game version has changed; installing the preset again and saving a new setup is the safer way then.

### Sharing a setup

The zip file works on other PCs and with other Steam accounts, so you can send it to someone. It contains no file paths, user names or account numbers.

The other person runs the installer, chooses **Load setup**, then **From a file**, and drags the zip into the window (or uses `-Load "C:\path\setup.zip"`). On their PC the installer:

- takes over `gameinfo.gi` and the quality settings from `video.txt`,
- keeps their own resolution, window mode, monitor, V-Sync, FPS limit, brightness, anti-aliasing, upscaling and graphics card ids,
- rebuilds the light fix from their own game files,
- copies the addon files from the zip, and keeps a copy of any file of theirs that it replaces.

**Uninstall** brings them back to their own files: their `gameinfo.gi` and `video.txt` values, without the addon files the setup brought along.

A setup replaces game files, and addon files are mods. Only load setups from people you trust.

## Uninstall

Run the install command again and choose **Uninstall**. PatronFPS removes its lines from `gameinfo.gi`, puts every `video.txt` value it changed back to what it was before, and deletes the light fix if it built one.

## After a Deadlock update

Steam sometimes replaces `gameinfo.gi` during an update, which removes the tweaks. Run the install command again and pick your preset. Your earlier backup and undo information are kept.

## Without the menu

Download or clone the repository, then run the script with parameters:

```powershell
.\install.ps1 -Preset normal      # or: extreme
.\install.ps1 -Uninstall
.\install.ps1 -Status             # show what was found, change nothing
.\install.ps1 -Preset extreme -GamePath "D:\SteamLibrary\steamapps\common\Deadlock"
```

If Windows refuses to run the script, start it like this:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

The same parameters work without downloading anything:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/kschnieders/PatronFPS/main/install.ps1))) -Preset extreme
```

| Parameter | Meaning |
| --- | --- |
| `-Preset normal\|extreme` | Install that preset, or switch to it. |
| `-Uninstall` | Remove PatronFPS. |
| `-Uninstall -FromBackup` | Copy the backed-up original files back instead. Only for emergencies: after a game update the backed-up `gameinfo.gi` may be outdated. |
| `-Status` | Show the game folder, the files found and the installed preset. |
| `-GamePath <folder>` | Deadlock folder, if it is not found automatically. |
| `-SteamPath <folder>` | Steam folder, if it is not found in the registry. |
| `-NoLightFix` | Do not build the light fix. Texture blur is then left off. |
| `-Force` | Skip the check that Deadlock is closed. |
| `-Fov <value>` | Field of view: `default`, `80` to `100` (degrees, approximate) or a raw `r_aspectratio` from `1.0` to `4.0`. Without it the last choice is kept. |
| `-Save <name>` | Save the current setup as a zip file. Changes nothing in the game. |
| `-Load <name or zip>` | Load a saved setup, by name or by the path of the zip file. |

## How it works

Deadlock reads two files that control graphics:

- `game\citadel\gameinfo.gi` holds engine settings and console variables.
- `video.txt` holds the video settings from the options menu. It lives in `Steam\userdata\<account>\1422450\local\cfg\`, or in `game\citadel\cfg\` on older setups. PatronFPS patches every copy it finds.

Most FPS configs ask you to replace `gameinfo.gi` with their own copy. That copy goes stale as soon as Valve changes the file, and it overwrites whatever a mod manager wrote into it. PatronFPS instead **sets individual keys in the file you already have**:

- A key that already exists is commented out and the new value is written below it:

  ```
  // [PatronFPS:orig] CSMCascadeResolution 2048
  "CSMCascadeResolution"		"0"	// [PatronFPS]
  ```

- A key that does not exist yet is added at the end of its section, marked with `// [PatronFPS]`.

Because every line is marked, uninstalling restores the file exactly, and other changes to the file (game updates, Deadlock Mod Manager search paths) are left alone.

Before each change, both files are copied to `%LOCALAPPDATA%\PatronFPS\backups\<date-time>\`.

### The light fix

Both presets blur textures (`r_texture_stream_mip_bias` 4 for Normal, 6 for Extreme). That can make the lights on Sinner's Sacrifice disappear, because the small texture that controls them is blurred as well. It was reported at 4 already, so the fix is built for every preset that blurs textures.

The installer builds a fix **on your PC, from your own game files**. Nothing is downloaded and the repository contains no game assets:

1. It reads the light texture from the game's `pak01` archive and checks it against the archive's checksum.
2. It changes two things in that file: the "no LOD" flag is set, and only the largest mip level is kept. The engine then always uses the full-size image for this one texture.
3. It writes the result as a small VPK (about 0.5 MB) to the first free `game\citadel\addons\pakNN_dir.vpk`, together with a text note that says what it is.
4. It adds the `citadel/addons` search path to `gameinfo.gi`, unless a mod manager already did.

Because the fix is rebuilt from the current game files on every install, it matches your game version. If the texture cannot be found or read, no fix is built and the installer leaves texture blur off (0) instead, which needs none. Uninstalling deletes the VPK again; other mods in `addons` are never touched.

## Changing the presets

The presets are plain text files:

```
presets/
  common/   gameinfo.cfg, video.cfg   values shared by both presets
  normal/   gameinfo.cfg, video.cfg   values specific to Normal
  extreme/  gameinfo.cfg, video.cfg   values specific to Extreme
```

A preset is `common` plus its own folder; the preset's own values win. Edit a value, then run `.\install.ps1 -Preset <name>` from your copy of the repository to apply it.

To check that the installer still works after a change:

```powershell
powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

The tests use a fake Steam folder in your temp directory and never touch the real game.

## Troubleshooting

**"Deadlock was not found"**: In Steam, right-click Deadlock, choose *Manage > Browse local files*, copy the folder path and paste it when the installer asks for it.

**"No video.txt found"**: Start Deadlock once, close it, and run the installer again.

**The game looks wrong or crashes repeatedly**: Run the installer and choose Uninstall. If that does not help, let Steam repair the file: *Deadlock > Properties > Installed Files > Verify integrity of game files*.

**The tweaks are gone**: A game update replaced `gameinfo.gi`, or you changed the graphics preset in the game options. Run the installer again.

**The installer says "Installed: partly"**: Steam reset `gameinfo.gi` (game update or file check) while `video.txt` still has the preset values. Pick a preset to apply it again, or Uninstall to put `video.txt` back too.

**Extreme is too dark**: Extreme turns off post-processing, which darkens the image. Raise the brightness in the Deadlock video options, or use Normal.

**I replaced `gameinfo.gi` with another FPS config before**: Restore the original `gameinfo.gi` first with *Verify integrity of game files*, then run the installer.

## Credits

The installer, the patching method and the preset layout are PatronFPS. The initial tweak values are taken from [OptiLock](https://github.com/dacooderr/OptiLock) 6.1b by dacooderr and contributors (GPL-3.0) and were reduced and reorganised in December 2026.

## License and disclaimer

GPL-3.0. See [LICENSE](LICENSE).

PatronFPS is not affiliated with Valve. Editing `gameinfo.gi` is how Deadlock mods are commonly installed, but Valve does not officially support it. Use at your own risk.
