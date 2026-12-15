# Run from Setup.bat on Windows 10/11. No game data is downloaded.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'remake'
Set-Location -LiteralPath $root

function Install-Package([string]$Id) {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        throw 'Windows Package Manager (winget) is required for automatic dependency installation. Install App Installer from Microsoft Store, then retry.'
    }
    & winget.exe install --id $Id --exact --source winget --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -ne 0) { Write-Warning "winget returned $LASTEXITCODE for $Id; checking installed files." }
    $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
        [Environment]::GetEnvironmentVariable('Path','User') + ';' + $env:Path
}

function Find-Python {
    $candidates = @()
    $command = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($command -and $command.Source -notlike '*WindowsApps*') { $candidates += $command.Source }
    $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe')
    $candidates += (Join-Path $env:ProgramFiles 'Python312\python.exe')
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            & $candidate -c "import sys; sys.exit(0 if sys.version_info >= (3,10) else 1)"
            if ($LASTEXITCODE -eq 0) { return $candidate }
        }
    }
    return $null
}

function Find-Godot {
    $candidates = @()
    foreach ($name in @('godot.exe','godot4.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { $candidates += $cmd.Source }
    }
    $packages = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $packages) {
        foreach ($package in @(Get-ChildItem -LiteralPath $packages -Directory -Filter 'GodotEngine.Godot_*')) {
            $candidates += @(Get-ChildItem -LiteralPath $package.FullName -Recurse -File -Filter 'Godot*.exe' |
                Where-Object { $_.Name -notlike '*console*' } | Select-Object -ExpandProperty FullName)
        }
    }
    foreach ($candidate in $candidates) {
        if (Test-Godot $candidate) { return $candidate }
    }
    return $null
}

function Test-Godot([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $console = Join-Path (Split-Path -Parent $Path) (([IO.Path]::GetFileNameWithoutExtension($Path)) + '_console.exe')
    $versionCommand = $Path
    if (Test-Path -LiteralPath $console) { $versionCommand = $console }
    $version = (& $versionCommand --version | Out-String).Trim()
    return ($LASTEXITCODE -eq 0 -and $version -match '^4\.7(?:\.|-|$)')
}

try {
    Write-Host '=== Tekken 3 NEAT setup ==='
    if (-not (Test-Path -LiteralPath (Join-Path $project 'project.godot'))) {
        throw 'Extract or clone the complete main branch before running Setup.bat.'
    }
    $python = Find-Python
    if (-not $python) { Install-Package 'Python.Python.3.12'; $python = Find-Python }
    if (-not $python) { throw 'Python 3.10+ was not found. Install Python 3.12 and rerun setup.' }
    $venv = Join-Path $root '.venv'
    $venvPython = Join-Path $venv 'Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $venvPython)) {
        & $python -m venv $venv
        if ($LASTEXITCODE -ne 0) { throw 'Could not create Python virtual environment.' }
    }
    & $venvPython -m pip install numpy pillow xxhash
    if ($LASTEXITCODE -ne 0) { throw 'Python dependency installation failed.' }

    $godot = Find-Godot
    if (-not $godot) {
        try { Install-Package 'GodotEngine.Godot' } catch { Write-Warning $_ }
        $godot = Find-Godot
    }
    if (-not $godot) {
        $godot = (Read-Host 'Enter the full path to the standard Godot 4.7 executable (not .NET)').Trim('"')
        if (-not (Test-Godot $godot)) { throw 'Godot 4.7 is required by this repository.' }
    }

    if (-not (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue)) {
        try { Install-Package 'Gyan.FFmpeg' } catch { Write-Warning 'FFmpeg unavailable; converter can use fallback formats for uncompressed source media.' }
    }

    # Use the Windows known-folder API, including redirected/OneDrive Documents.
    $documents = [Environment]::GetFolderPath('MyDocuments')
    $romFolder = Join-Path $documents 'Tekken3'
    Write-Host "Looking for your Tekken 3 PlayStation image in $romFolder"
    if (-not (Test-Path -LiteralPath $romFolder -PathType Container)) {
        New-Item -ItemType Directory -Path $romFolder -Force | Out-Null
        throw "Put your own Tekken 3 PlayStation image (.cue preferred, with its tracks) in $romFolder and run Setup.bat again."
    }
    $images = @(Get-ChildItem -LiteralPath $romFolder -Recurse -File |
        Where-Object { $_.Extension -in @('.cue','.iso','.bin','.ecm','.chd') })
    # A cue sheet represents a whole disc, unlike the individual .bin audio/data tracks.
    $cues = @($images | Where-Object { $_.Extension -eq '.cue' })
    $standalone = @($images | Where-Object { $_.Extension -in @('.chd','.iso') })
    if ($cues.Count -gt 0) { $images = $cues }
    elseif ($standalone.Count -gt 0) { $images = $standalone }
    if ($images.Count -eq 0) {
        throw "No supported PlayStation disc found in $romFolder. Extract ZIP/7z archives first. MAME arcade-only ROM sets cannot be used by the PlayStation NEAT Arcade mode."
    }
    # Prefer filenames identifying Tekken 3, then the supported Japan Rev.1 / USA releases.
    # The converter validates the real disc contents; filenames alone are not validation.
    $named = @($images | Where-Object { $_.BaseName -match '(?i)tekken[ _.-]*3|SLPS[ _.-]*(91202|01300)|SLUS[ _.-]*00402' })
    if ($named.Count -gt 0) { $images = $named }
    $images = @($images | Sort-Object @{Expression={
        if ($_.BaseName -match '(?i)rev[ ._-]*1|91202') { 0 }
        elseif ($_.BaseName -match '(?i)usa|00402') { 1 }
        else { 2 }
    }}, FullName)
    $image = $images[0].FullName
    if ($images.Count -gt 1) {
        Write-Host "Found $($images.Count) candidate images; using $image"
    } else {
        Write-Host "Detected: $image"
    }
    if ([IO.Path]::GetExtension($image) -eq '.chd' -and -not (Get-Command chdman.exe -ErrorAction SilentlyContinue)) {
        throw 'CHD conversion requires chdman from MAME on PATH. Install it or use a CUE/BIN image.'
    }
    & $venvPython (Join-Path $root 'tools\remake_import\convert.py') --image $image
    if ($LASTEXITCODE -ne 0) { throw 'Game data conversion failed. Check disc format and dependencies.' }

    Write-Host 'Importing assets and scripts in Godot...'
    $process = Start-Process -FilePath $godot -ArgumentList @('--headless','--path',('"' + $project + '"'),'--editor','--import') -WorkingDirectory $root -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Godot import failed ($($process.ExitCode))." }

    Write-Host 'Running the NEAT engine smoke test...'
    $test = Start-Process -FilePath $godot -ArgumentList @('--headless','--path',('"' + $project + '"'),'--script','res://tests/neat_smoke.gd') -WorkingDirectory $root -Wait -PassThru
    if ($test.ExitCode -ne 0) { throw "NEAT smoke test failed ($($test.ExitCode)); shortcuts were not updated." }

    $desktop = [Environment]::GetFolderPath('DesktopDirectory')
    $shell = New-Object -ComObject WScript.Shell
    $links = @(
        @{ Name = 'Tekken 3 Remake'; Args = '' },
        @{ Name = 'Tekken 3 NEAT'; Args = '-- --neat-arcade' },
        @{ Name = 'Tekken 3 NEAT Champion Challenge'; Args = '-- --fight --neat' },
        @{ Name = 'Tekken 3 NEAT Training'; Args = '-- --fight --neat-train' }
    )
    foreach ($link in $links) {
        $shortcut = $shell.CreateShortcut((Join-Path $desktop ($link.Name + '.lnk')))
        $shortcut.TargetPath = $godot
        $shortcut.Arguments = ('--path "' + $project + '" ' + $link.Args).Trim()
        $shortcut.WorkingDirectory = $project
        $shortcut.IconLocation = $godot + ',0'
        $shortcut.Save()
    }
    Write-Host 'Setup complete. Starting autonomous NEAT Arcade...'
    Start-Process -FilePath $godot -ArgumentList @('--path', ('"' + $project + '"'), '--', '--neat-arcade') -WorkingDirectory $project
    exit 0
} catch {
    Write-Host ("SETUP FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
