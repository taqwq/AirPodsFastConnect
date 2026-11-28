param(
    [switch]$Start,
    [switch]$RemoveStartup,
    [string]$AhkExe = ''
)
$ErrorActionPreference = 'Stop'
$scriptFile = Join-Path $PSScriptRoot 'AirPodsFastConnect.ahk'
$startupDirectory = [Environment]::GetFolderPath('Startup')
$startupLink = Join-Path $startupDirectory 'AirPodsFastConnect.lnk'
if ($RemoveStartup) {
    if (Test-Path -LiteralPath $startupLink) {
        Remove-Item -LiteralPath $startupLink
    }
    Write-Output '自動起動を解除しました。常駐終了はトレイの「終了」から行ってください。'
    exit
}
# winget installs AutoHotkey per-user or machine-wide depending on the PC, so look in both.
if (-not $AhkExe) {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe')
    )
    $AhkExe = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $AhkExe) { $AhkExe = $candidates -join ' / ' }
}
if (-not (Test-Path -LiteralPath $AhkExe)) {
    throw "AutoHotkey v2 (64bit) が見つかりません: $AhkExe`n先にインストールしてください:  winget install AutoHotkey.AutoHotkey"
}
# Detect the paired AirPods and this PC's A2DP output, then save config.ini.
$out = Join-Path $env:TEMP 'apfc-setup.txt'
$setup = Start-Process -FilePath $AhkExe -ArgumentList ('/ErrorStdOut "' + $scriptFile + '" --setup') -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput $out
$message = if (Test-Path $out) { Get-Content $out -Encoding UTF8 -Raw } else { '' }
if ($setup.ExitCode -ne 0) { throw "AirPodsの検出に失敗しました。`n$message" }
Write-Output $message.Trim()
if (Test-Path -LiteralPath $startupLink) {
    $backupLink = $startupLink + '.backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -LiteralPath $startupLink -Destination $backupLink
}
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($startupLink)
$link.TargetPath = $AhkExe
$link.Arguments = '"' + $scriptFile + '"'
$link.WorkingDirectory = $PSScriptRoot
$link.Description = 'Resident AirPods A2DP connector; hotkey owned by AHK'
$link.Hotkey = ''
$link.Save()
if ($Start) {
    Start-Process -FilePath $AhkExe -ArgumentList ('"' + $scriptFile + '"') -WindowStyle Hidden
}
Write-Output 'ログイン時の自動起動を登録しました。Ctrl+Alt+Pは常駐AHK自身が受け取ります。'
