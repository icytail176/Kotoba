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

function Invoke-PreviewInstaller([string]$File, [string]$Options) {
    $installer = Start-Process -FilePath $File -ArgumentList $Options -PassThru
    if (!$installer.WaitForExit(150000)) { throw 'Installer timeout' }
    if ($installer.ExitCode -ne 0) { throw "Installer exit code $($installer.ExitCode)" }
}

function Test-PreviewLaunch([switch]$ExpectBackup) {
    $apps = @(Get-ChildItem -LiteralPath $dir -Filter '*.exe' | Where-Object Name -ne 'uninstall.exe')
    if ($apps.Count -ne 1) { throw 'Expected one installed application' }
    $binary = $apps[0]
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
    @'
from pathlib import Path
import json, sqlite3, sys
path, phase = Path(sys.argv[1]), sys.argv[2]
with sqlite3.connect(path.as_uri() + '?mode=rw', uri=True) as db:
    assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
    assert not db.execute('PRAGMA foreign_key_check').fetchall()
    assert db.execute('SELECT count(*) FROM vocabulary_words').fetchone()[0] == 10609
    assert db.execute('PRAGMA user_version').fetchone() == (5,)
    assert db.execute('SELECT enabled FROM automatic_backup').fetchone() == (1,)
    if phase == "initial":
        db.execute("UPDATE vocabulary_words SET is_favorite = 1 WHERE canonical_key = 'jlpt:n5:000001'")
        # The external fixture connection has no app TEMP triggers. Simulate a
        # committed edit which was interrupted before its backup deadline.
        db.execute("UPDATE automatic_backup SET revision=revision+1, first_change=0, last_change=0")
    else:
        assert db.execute('SELECT first_change,last_change FROM automatic_backup').fetchone() == (None,None)
        folder = path.parent / 'automatic-backups'
        entries = json.loads((folder / 'index.json').read_bytes())['entries']
        assert len(entries) == 1
        backup = json.loads((folder / ('Kotoba-' + entries[0]['id'] + '.json')).read_bytes())
        assert backup['formatVersion'] == 2 and len(backup['words']) == 10609
        assert next(w for w in backup['words'] if w['canonicalKey'] == 'jlpt:n5:000001')['isFavorite']
        print("Automatic backup verified on", phase)
    assert db.execute("SELECT is_favorite FROM vocabulary_words WHERE canonical_key = 'jlpt:n5:000001'").fetchone() == (1,)
    print("Preview database valid, 10609 words, synthetic favorite retained:", phase)
'@ | python - $db $Phase
    if ($LASTEXITCODE -ne 0) { throw "Preview store verification failed at $Phase" }
}

# NSIS requires the unquoted destination to be the last argument, including spaces.
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch
Test-PreviewStore 'initial'
$entry = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object DisplayName -eq $config.productName | Select-Object -First 1
if (!$entry) { throw 'Preview missing from uninstall list' }
Write-Output "Uninstall entry: $($entry.DisplayName) $($entry.DisplayVersion) icon $($entry.DisplayIcon)"
Get-ChildItem ([Environment]::GetFolderPath('Programs')) -Recurse -Filter '*Kotoba*.lnk' |
    ForEach-Object { Write-Output "Start menu link: $($_.Name)" }
Invoke-PreviewInstaller $setup "/S /D=$dir"
Test-PreviewLaunch -ExpectBackup
Test-PreviewStore 'reinstall'
Invoke-PreviewInstaller (Join-Path $dir 'uninstall.exe') '/S'
$deadline = [datetime]::UtcNow.AddSeconds(30)
while ((Test-Path (Join-Path $dir 'uninstall.exe')) -and [datetime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 500
}
if (Get-ChildItem -LiteralPath $dir -Filter '*.exe' -ErrorAction SilentlyContinue) { throw 'Uninstall left an executable' }
Test-PreviewStore 'uninstall'
Write-Output 'NSIS preview lifecycle passed'
