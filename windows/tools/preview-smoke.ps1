# Exercise the current-user installer only on a disposable GitHub-hosted VM.
$ErrorActionPreference = "Stop"
if ($env:GITHUB_ACTIONS -ne "true" -or $env:KOTOBA_CI_ENVIRONMENT -ne "github-hosted" -or !$IsWindows) {
    throw "This installation check requires a disposable hosted Windows runner."
}
$config = Get-Content "src-tauri/tauri.conf.json" -Raw | ConvertFrom-Json
if ($config.identifier -ne 'com.fumi.kotoba.windows.preview') { throw 'Unexpected app identity' }
$dir = Join-Path $env:RUNNER_TEMP ("词汇 试用 " + [guid]::NewGuid())
$data = Join-Path $env:APPDATA $config.identifier
$db = Join-Path $data 'kotoba.sqlite3'
$previous = Join-Path $env:APPDATA 'com.fumi.kotoba.windows'
if ((Test-Path $data) -or (Test-Path $previous)) { throw 'Runner profile is not empty' }
$setups = @(Get-ChildItem 'src-tauri/target/release/bundle/nsis' -Filter '*-setup.exe')
if ($setups.Count -ne 1) { throw 'Expected one NSIS preview installer' }
$setup = $setups[0].FullName
$before = Join-Path $env:RUNNER_TEMP ("kotoba-before-upgrade-" + [guid]::NewGuid())
$expected = (Get-Item 'src-tauri/target/release/kotoba-windows.exe').FullName

function Invoke-PreviewInstaller([string]$File, [string]$Options) {
    $installer = Start-Process -FilePath $File -ArgumentList $Options -PassThru
    if (!$installer.WaitForExit(150000)) { throw 'Installer timeout' }
    if ($installer.ExitCode -ne 0) { throw "Installer exit code $($installer.ExitCode)" }
}

function Test-PreviewLaunch([switch]$ExpectBackup) {
    $apps = @(Get-ChildItem -LiteralPath $dir -Filter '*.exe' | Where-Object Name -ne 'uninstall.exe')
    if ($apps.Count -ne 1) { throw 'Expected one installed application' }
    $binary = $apps[0]
    python tools/verify-bundle.py $binary.FullName nsis $expected
    if ($LASTEXITCODE -ne 0) { throw 'Installed binary verification failed' }
    $version = $binary.VersionInfo.FileVersionRaw
    if ($version.ToString(3) -ne $config.version) { throw "Unexpected file version $version" }
    Write-Output "Installed $($binary.Name) version $version in Unicode path with spaces"
    $app = Start-Process -FilePath $binary.FullName -WorkingDirectory $dir -PassThru
    try {
        $deadline = [datetime]::UtcNow.AddSeconds(60)
        do {
            Start-Sleep -Milliseconds 750
            $app.Refresh()
            if ($app.HasExited) { throw "App exited during startup: $($app.ExitCode)" }
            $web = Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe' AND ParentProcessId=$($app.Id)" | Select-Object -First 1
        } until (((Test-Path $db) -and $web) -or [datetime]::UtcNow -gt $deadline)
        if (!(Test-Path $db) -or !$web) { throw 'Missing preview database or WebView2 process' }
        if ($ExpectBackup) {
            $index = Join-Path $data 'automatic-backups/index.json'
            while (!(Test-Path $index) -and [datetime]::UtcNow -lt $deadline -and !$app.HasExited) {
                Start-Sleep -Milliseconds 500
            }
            if (!(Test-Path $index)) { throw 'Pending automatic backup was not recovered' }
        }
        Start-Sleep -Seconds 3
        $app.Refresh()
        if ($app.HasExited) { throw 'App closed during startup' }
        $runtime = (Get-Item -LiteralPath $web.ExecutablePath).VersionInfo.FileVersion
        Write-Output "Running WebView2 $runtime, window '$($app.MainWindowTitle)'"
    } finally {
        if (!$app.HasExited) {
            if (!$app.CloseMainWindow() -or !$app.WaitForExit(15000)) {
                # No interactive window on some hosted desktops. Only this test instance is owned here.
                Write-Output 'No normal window close available, stopping the test process'
                $app.Kill()
                $app.WaitForExit()
            }
        }
    }
    if (Test-Path $previous) { throw 'A non-preview data directory was created' }
}

function Test-PreviewStore([string]$Phase) {
    if (!(Test-Path $db)) { throw 'Preview data was removed' }
    python tools/preview-store.py $db $before $Phase
    if ($LASTEXITCODE -ne 0) { throw "Preview store verification failed at $Phase" }
}

function Uninstall-Preview {
    Invoke-PreviewInstaller (Join-Path $dir 'uninstall.exe') '/S'
    $deadline = [datetime]::UtcNow.AddSeconds(30)
    while ((Test-Path (Join-Path $dir 'uninstall.exe')) -and [datetime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 500
    }
    if (Get-ChildItem -LiteralPath $dir -Filter '*.exe' -ErrorAction SilentlyContinue) { throw 'Uninstall left an executable' }
}

# NSIS requires the unquoted destination to be the last argument, including spaces.
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch
Test-PreviewStore 'fresh'
$entry = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object DisplayName -eq $config.productName | Select-Object -First 1
if (!$entry -or $entry.DisplayName -cne 'Kotoba') { throw 'Wrong name in uninstall list' }
Write-Output "Uninstall entry: $($entry.DisplayName) $($entry.DisplayVersion) icon $($entry.DisplayIcon)"
$links = @(Get-ChildItem ([Environment]::GetFolderPath('Programs')) -Recurse -Filter 'Kotoba.lnk')
if (!$links.Count -or !$entry.DisplayIcon) { throw 'Missing Start menu link or uninstall icon' }
$links | ForEach-Object { Write-Output "Start menu link: $($_.Name)" }
Uninstall-Preview
Test-PreviewStore 'fresh'
# Preserve the clean-install profile separately before generating a legacy profile with the pinned W2 importer.
Move-Item -LiteralPath $data -Destination ($data + '.clean-' + [guid]::NewGuid())
python tools/seed-w2.py $data
if ($LASTEXITCODE -ne 0) { throw 'W2 profile generation failed' }
Test-PreviewStore 'w2'
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch -ExpectBackup
Test-PreviewStore 'upgraded'
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch -ExpectBackup
Test-PreviewStore 'reinstall'
Uninstall-Preview
Test-PreviewStore 'uninstall'
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch -ExpectBackup
Test-PreviewStore 'installed again after uninstall'
Uninstall-Preview
Test-PreviewStore 'final uninstall'
Write-Output 'NSIS preview lifecycle passed'
