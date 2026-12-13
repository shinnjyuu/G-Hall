# Windows x64. All dependency checkouts, caches and intermediate files live on D:.
[CmdletBinding()]
param([ValidateRange(1,32)][int]$Jobs = 4, [switch]$SkipImport, [switch]$BakeLightmaps, [switch]$BuildPerformer, [switch]$BuildOrchestra, [switch]$ReuseInstrumentCache)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'desktop\godot'
$work = 'D:\dev\ghall-desktop'
$env:RUSTUP_HOME = 'D:\dev\rustup'
$env:CARGO_HOME = 'D:\dev\cargo'
$env:CARGO_TARGET_DIR = 'D:\dev\cargo-target\g-hall'
$env:SCONS_CACHE = 'D:\dev\scons-cache'
$env:GHALL_NATIVE_DIR = Join-Path $work 'native'
$env:TEMP = 'D:\dev\tmp'
$env:TMP = $env:TEMP
$env:PYTHONDONTWRITEBYTECODE = '1'
$env:Path = "$env:CARGO_HOME\bin;D:\dev\mingw64\bin;D:\dev\scons-venv\Scripts;$env:Path"
$env:GIT_TERMINAL_PROMPT = '0'
$env:GCM_INTERACTIVE = 'Never'
if (!$env:GODOT_CPP_DIR) { $env:GODOT_CPP_DIR = 'D:\dev\godot-cpp' }
$revision = '7d69bf214ce5f4bd2a75ce9047f606bdd536e679'
function Assert-NativeExit([string]$step) {
    if ($LASTEXITCODE -ne 0) { throw "$step failed (exit $LASTEXITCODE)" }
}

foreach ($dir in @($work, $env:TEMP, $env:SCONS_CACHE, $env:GHALL_NATIVE_DIR)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
if (!(Test-Path -LiteralPath $env:GODOT_CPP_DIR)) {
    git init --quiet "$env:GODOT_CPP_DIR"
    Assert-NativeExit 'git init'
    git -C "$env:GODOT_CPP_DIR" fetch --depth=1 https://github.com/godotengine/godot-cpp.git $revision
    Assert-NativeExit 'godot-cpp fetch'
    git -C "$env:GODOT_CPP_DIR" checkout --quiet --detach FETCH_HEAD
    Assert-NativeExit 'godot-cpp checkout'
}
if (!(Test-Path (Join-Path $env:GODOT_CPP_DIR 'gdextension\extension_api-4-8.json'))) {
    throw "GODOT_CPP_DIR must contain the Godot 4.8 bindings ($revision)"
}

# Godot's portable editor still resolves runtime user:// via AppData.
# Only redirect this project. Never replace an existing directory or save.
function Initialize-ProjectJunction([string]$link, [string]$target) {
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    if (!(Test-Path -LiteralPath $link)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $link) -Force | Out-Null
        New-Item -ItemType Junction -Path $link -Target $target | Out-Null
    }
    $item = Get-Item -LiteralPath $link -Force
    if ($item.LinkType -ne 'Junction' -or $item.Target -notcontains $target) {
        throw "$link exists and does not point at $target. No data was replaced."
    }
}
Initialize-ProjectJunction "$project\.godot" "$work\.godot"
Initialize-ProjectJunction "$project\content" "$work\content"
Initialize-ProjectJunction "$env:APPDATA\Godot\app_userdata\G-Hall" "$work\userdata"

Push-Location $root
try {
    cargo build -p ghall-ffi --profile live
    Assert-NativeExit 'Rust ABI'
    & 'D:\dev\scons-venv\Scripts\scons.exe' -C native/ghall-gd platform=windows arch=x86_64 target=template_debug use_mingw=yes lto=none "-j$Jobs"
    Assert-NativeExit 'GDExtension'
    $bin = Join-Path $project 'bin'
    Copy-Item -LiteralPath "$env:CARGO_TARGET_DIR\live\ghall_ffi.dll" -Destination $bin -Force
    Copy-Item -LiteralPath "$env:GHALL_NATIVE_DIR\ghall_gd.dll" -Destination $bin -Force
    $env:OPTIX_CACHE_PATH = "$env:TEMP\ghall-cycles\optix"
    $env:CUDA_CACHE_PATH = "$env:TEMP\ghall-cycles\cuda"
    # Allow additive pack releases to reuse already-approved instrument meshes.
    # Missing outputs are always generated, even with -ReuseInstrumentCache.
    $harp = 'web/public/assets/concert_harp_v1.glb'
    $harpSources = Get-Item 'assets/blender/build_assets.py','assets/blender/harp_geometry.py','assets/blender/surfaces.py'
    if (!(Test-Path -LiteralPath $harp) -or (!$ReuseInstrumentCache -and ($harpSources | Where-Object { $_.LastWriteTimeUtc -gt (Get-Item $harp).LastWriteTimeUtc }))) {
        & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python assets/blender/build_assets.py -- harp
        Assert-NativeExit 'Blender harp'
    }
    $builder = Get-Item 'assets/blender/build_orchestra.py'
    $latest = (Get-Item $builder.FullName,'assets/blender/build_assets.py','assets/blender/surfaces.py' |
        Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
    $assets = @('abyssal_chimes.jpg')
    foreach ($pack in @('tubular_bells_v1','concert_cello_v1','concert_flute_v1')) {
        $assets += @("$pack.glb","$pack.jpg")
    }
    $outdated = $assets | Where-Object {
        $file = Join-Path "$work\orchestra" $_
        !(Test-Path -LiteralPath $file) -or (!$ReuseInstrumentCache -and (Get-Item -LiteralPath $file).LastWriteTimeUtc -lt $latest)
    }
    if ($BuildOrchestra -or $outdated) {
        & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python $builder.FullName
        Assert-NativeExit 'Blender orchestra'
    }
    $ritual = Get-Item 'assets/blender/build_ritual.py'
    $latest = (Get-Item $ritual.FullName,$builder.FullName,'assets/blender/build_assets.py','assets/blender/surfaces.py' |
        Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
    $assets = @()
    foreach ($pack in @('gamelan_saron_v1','bamboo_jegog_v1')) {
        $assets += @("$pack.glb","$pack.jpg","$pack.json")
    }
    $outdated = $assets | Where-Object {
        $file = Join-Path "$work\orchestra" $_
        !(Test-Path -LiteralPath $file) -or (!$ReuseInstrumentCache -and (Get-Item -LiteralPath $file).LastWriteTimeUtc -lt $latest)
    }
    if ($BuildOrchestra -or $outdated) {
        & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python $ritual.FullName
        Assert-NativeExit 'Blender ritual'
    }
    # Keep the new percussion builds separate so a cover edit never rebakes
    # either room or invalidates the existing keyboard player's portrait.
    $drums = Get-Item 'assets/blender/build_percussion.py'
    $latest = (Get-Item $drums.FullName,$builder.FullName,'assets/blender/build_assets.py','assets/blender/surfaces.py',"$work\orchestra\concert_cello_v1.glb" |
        Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
    $assets = @('air_on_g_transformed.jpg','neo_gamelan_ritual.jpg')
    foreach ($pack in @('taiko_drum_v1','ceremonial_gong_v1')) {
        $assets += @("$pack.glb","$pack.jpg","$pack.json")
    }
    $outdated = $assets | Where-Object {
        $file = Join-Path "$work\orchestra" $_
        !(Test-Path -LiteralPath $file) -or (Get-Item -LiteralPath $file).LastWriteTimeUtc -lt $latest
    }
    if ($BuildOrchestra -or $outdated) {
        & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python $drums.FullName
        Assert-NativeExit 'Blender percussion'
    }
    # Catalogue previews import the finished instrument. Rebuild only the
    # affected roles when one source or one instrument changes.
    $builder = Get-Item 'assets/blender/build_performer.py'
    $roles = [ordered]@{
        conductor = $builder.FullName
        malletist = "$work\orchestra\gamelan_saron_v1.glb"
        harpist = $harp
        stringist = "$work\orchestra\concert_cello_v1.glb"
        flutist = "$work\orchestra\concert_flute_v1.glb"
        percussionist = "$work\orchestra\tubular_bells_v1.glb"
    }
    $rebuild = @()
    foreach ($role in $roles.Keys) {
        $artist = Join-Path $work "performers\concert_$($role)_v1"
        $latest = (Get-Item $builder.FullName,'assets/blender/performer_tailoring.py',$roles[$role] | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).LastWriteTimeUtc
        $outputs = @('.glb','.jpg','.json')
        if ($role -ne 'conductor') { $outputs += '_alt.glb' }
        $outdated = $outputs | Where-Object {
            !(Test-Path -LiteralPath "$artist$_") -or (Get-Item -LiteralPath "$artist$_").LastWriteTimeUtc -lt $latest
        }
        if ($BuildPerformer -or $outdated) { $rebuild += $role }
    }
    if ($rebuild.Count) {
        & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python $builder.FullName -- @rebuild
        Assert-NativeExit 'Blender performers'
    }
    foreach ($room in @('hall','studio')) {
        $asset = if ($room -eq 'hall') { 'golden_hall_v1' } else { 'pro_studio_v1' }
        if ($BakeLightmaps -or !(Test-Path -LiteralPath "$work\cycles\${asset}_light.json")) {
            New-Item -ItemType Directory -Path $env:OPTIX_CACHE_PATH,$env:CUDA_CACHE_PATH -Force | Out-Null
            & 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python assets/blender/bake_cycles.py -- --room $room
            Assert-NativeExit "Cycles $room"
        }
    }
    & 'D:\dev\scons-venv\Scripts\python.exe' scripts/stage-desktop.py "$work\content"
    Assert-NativeExit 'Stage GLB and score'
    if (!$SkipImport) {
        # Godot can print a script error but exit successfully during import.
        # Capture stderr as text even in Windows PowerShell 5.1.
        $ErrorActionPreference = 'Continue'
        $lines = & 'D:\dev\godot\godot_console.exe' --headless --path $project --import 2>&1 | ForEach-Object { "$_" }
        $ErrorActionPreference = 'Stop'
        $lines | Write-Output
        Assert-NativeExit 'Godot import'
        if ($lines -match '(SCRIPT ERROR|ERROR):') { throw 'Godot reported errors during import' }
    }
    Get-ChildItem -Path "$bin\*.dll" | Select-Object Name, Length
} finally {
    Pop-Location
}
