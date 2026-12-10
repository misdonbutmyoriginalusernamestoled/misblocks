<# 
MisBlocks Deploy Manager
PowerShell TUI for building and deploying MisBlocks Studio/Client and site.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

# --- Config ---
$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptRoot
$SiteRoot = 'C:\MisBlocks Site'
$GodotExe = 'C:\Godot_v4.7.2-stable_win64.exe'
$DefaultTarget = if ($env:MISBLOCKS_DEPLOY_TARGET) { $env:MISBLOCKS_DEPLOY_TARGET } else { 'root@YOUR_SERVER_IP' }
$RemoteSiteDir = '/home/misblocks/site'
$RemoteService = 'misblocks-site'
$BackupDir = Join-Path $ScriptRoot 'backups'
$LogDir = Join-Path $ScriptRoot 'logs'

$StudioPresets = @(
    @{ Name='GodotEngine';          Platform='Windows'; Artifact='build/windows/MisBlocks.exe';              Package='MisBlocks-Editor-Windows.zip'; DownloadName='MisBlocks-Editor-Windows.zip' },
    @{ Name='MisBlocks Linux';      Platform='Linux';   Artifact='build/linux/MisBlocks.x86_64';            Package='MisBlocks-Editor-Linux.zip';   DownloadName='MisBlocks-Editor-Linux.zip' },
    @{ Name='MisBlocks macOS';      Platform='macOS';   Artifact='build/macos/MisBlocks.zip';               Package='MisBlocks-Editor-macOS.zip';   DownloadName='MisBlocks-Editor-macOS.zip' }
)
$ClientPresets = @(
    @{ Name='MisBlocks Client';       Platform='Windows'; Artifact='build/windows/MisBlocksClient.exe';       Package='MisBlocks-Client-Windows.zip'; DownloadName='MisBlocks-Client-Windows.zip' },
    @{ Name='MisBlocks Client Linux'; Platform='Linux';   Artifact='build/linux/MisBlocksClient.x86_64';     Package='MisBlocks-Client-Linux.zip';   DownloadName='MisBlocks-Client-Linux.zip' },
    @{ Name='MisBlocks Client macOS'; Platform='macOS';   Artifact='build/macos/MisBlocksClient.zip';        Package='MisBlocks-Client-macOS.zip';   DownloadName='MisBlocks-Client-macOS.zip' }
)

function Ensure-Dir([string]$Path) { if (!(Test-Path $Path)) { New-Item -ItemType Directory -Force -Path $Path | Out-Null } }
Ensure-Dir $BackupDir
Ensure-Dir $LogDir

function Write-Log([string]$Message) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    $line | Tee-Object -FilePath (Join-Path $LogDir ("deploy-{0}.log" -f (Get-Date -Format 'yyyyMMdd'))) -Append
}

function Pause-Enter([string]$Message = 'Нажмите Enter для продолжения...') {
    Write-Host ''
    Write-Host $Message -ForegroundColor DarkGray
    [void][Console]::ReadLine()
}

function Read-Menu([string]$Title, [string[]]$Items, [int]$Selected = 0) {
    $prevCursorVisible = [Console]::CursorVisible
    try { [Console]::CursorVisible = $false } catch {}
    $firstDraw = $true
    try {
        while ($true) {
            if ($firstDraw) {
                Clear-Host
                $firstDraw = $false
            } else {
                try { [Console]::SetCursorPosition(0, 0) } catch { Clear-Host }
            }
            Write-Host '*---- Средство управления деплоем ----*' -ForegroundColor Cyan
            Write-Host ''
            Write-Host "  $Title" -ForegroundColor Yellow
            Write-Host ''
            for ($i = 0; $i -lt $Items.Count; $i++) {
                $prefix = if ($i -eq $Selected) { '>' } else { ' ' }
                $color = if ($i -eq $Selected) { 'Green' } else { 'Gray' }
                $line = "  {0} {1}" -f $prefix, $Items[$i]
                $pad = [Math]::Max(0, [Console]::WindowWidth - 1 - $line.Length)
                Write-Host ($line + (' ' * $pad)) -ForegroundColor $color
            }
            Write-Host ''
            Write-Host '--------------------------------------' -ForegroundColor DarkCyan
            Write-Host '↑ ↓ — навигация  Enter — выбор  Esc — назад/выход' -ForegroundColor DarkGray
            try {
                $key = [Console]::ReadKey($true)
                switch ($key.Key) {
                    'UpArrow'   { $Selected = if ($Selected -le 0) { $Items.Count - 1 } else { $Selected - 1 } }
                    'DownArrow' { $Selected = if ($Selected -ge $Items.Count - 1) { 0 } else { $Selected + 1 } }
                    'Enter'     { return $Selected }
                    'Escape'    { return -1 }
                }
            } catch {
                $raw = Read-Host 'Выбор (номер)'
                if ($raw -match '^\d+$') {
                    $n = [int]$raw
                    if ($n -ge 1 -and $n -le $Items.Count) { return $n - 1 }
                }
                return -1
            }
        }
    } finally {
        try { [Console]::CursorVisible = $prevCursorVisible } catch {}
    }
}

function Invoke-Native([string]$File, [string[]]$Arguments, [string]$WorkDir = $RepoRoot) {
    Write-Log "RUN: $File $($Arguments -join ' ') (cwd=$WorkDir)"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"','\"') + '"' } else { $_ }
    }) -join ' '
    $psi.WorkingDirectory = $WorkDir
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $stdout = $p.StandardOutput.ReadToEnd()
    $stderr = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    if ($stdout) { Write-Host $stdout }
    if ($stderr) { Write-Host $stderr -ForegroundColor DarkYellow }
    Write-Log "EXIT: $($p.ExitCode)"
    if ($p.ExitCode -ne 0) { throw "Command failed ($($p.ExitCode)): $File $($Arguments -join ' ')" }
}

function Assert-Tool([string]$Name) {
    if (!(Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Требуемая команда не найдена: $Name"
    }
}

function Get-Target() {
    $target = Read-Host "SSH target [$DefaultTarget]"
    if ([string]::IsNullOrWhiteSpace($target)) { return $DefaultTarget }
    return $target.Trim()
}

function Build-Preset($Preset) {
    $godot = if (Get-Command 'godot' -ErrorAction SilentlyContinue) { 'godot' } elseif (Test-Path $GodotExe) { $GodotExe } else { throw "Godot не найден: $GodotExe" }
    $artifactPath = Join-Path $RepoRoot $Preset.Artifact
    $artifactDir = Split-Path -Parent $artifactPath
    Ensure-Dir $artifactDir
    Write-Host "==> Экспорт: $($Preset.Name)" -ForegroundColor Cyan
    Invoke-Native $godot @('--headless','--path',$RepoRoot,'--export-release',$Preset.Name,$artifactPath) $RepoRoot
    if (!(Test-Path $artifactPath)) { throw "Артефакт не создан: $artifactPath" }
    Write-Host "OK: $artifactPath" -ForegroundColor Green
}

function Package-Windows([string]$ArtifactPath, [string]$ZipPath) {
    $dir = Split-Path -Parent $ArtifactPath
    $base = [System.IO.Path]::GetFileNameWithoutExtension($ArtifactPath)
    $files = @($ArtifactPath)
    $console = Join-Path $dir ($base + '.console.exe')
    $pck = Join-Path $dir ($base + '.pck')
    if (Test-Path $console) { $files += $console }
    if (Test-Path $pck) { $files += $pck }
    if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
    Compress-Archive -Path $files -DestinationPath $ZipPath -Force
}

function Package-Linux([string]$ArtifactPath, [string]$ZipPath) {
    $dir = Split-Path -Parent $ArtifactPath
    $base = [System.IO.Path]::GetFileNameWithoutExtension($ArtifactPath)
    $files = @($ArtifactPath)
    $bin = Join-Path $dir ($base + '.bin')
    $pck = Join-Path $dir ($base + '.pck')
    if (Test-Path $bin) { $files += $bin }
    if (Test-Path $pck) { $files += $pck }
    if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
    Compress-Archive -Path $files -DestinationPath $ZipPath -Force
}

function Package-Preset($Preset) {
    $artifactPath = Join-Path $RepoRoot $Preset.Artifact
    $zipPath = Join-Path $RepoRoot (Join-Path 'build/packages' $Preset.Package)
    Ensure-Dir (Split-Path -Parent $zipPath)
    Write-Host "==> Упаковка: $($Preset.Package)" -ForegroundColor Cyan
    switch ($Preset.Platform) {
        'Windows' { Package-Windows $artifactPath $zipPath }
        'Linux'   { Package-Linux $artifactPath $zipPath }
        'macOS'   { 
            # Godot macOS export already produces .zip
            if ($artifactPath.ToLower().EndsWith('.zip')) {
                Copy-Item $artifactPath $zipPath -Force
            } else {
                if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
                Compress-Archive -Path $artifactPath -DestinationPath $zipPath -Force
            }
        }
        default { throw "Unknown platform: $($Preset.Platform)" }
    }
    if (!(Test-Path $zipPath)) { throw "Пакет не создан: $zipPath" }
    Write-Host "OK: $zipPath" -ForegroundColor Green
    return $zipPath
}

function Invoke-Ssh([string]$Target, [string]$Command) {
    Assert-Tool 'ssh'
    Invoke-Native 'ssh' @($Target, $Command) $RepoRoot
}

function Invoke-Scp([string]$Source, [string]$Dest) {
    Assert-Tool 'scp'
    Invoke-Native 'scp' @($Source, $Dest) $RepoRoot
}

function Deploy-Site([string]$Target) {
    if (!(Test-Path $SiteRoot)) { throw "Папка сайта не найдена: $SiteRoot" }
    Assert-Tool 'ssh'
    Write-Host "==> Деплой сайта на $Target" -ForegroundColor Cyan
    # Prefer site deploy script if running from WSL/bash is available; else do direct rsync/scp.
    $bash = Get-Command 'bash' -ErrorAction SilentlyContinue
    if ($bash -and (Test-Path (Join-Path $SiteRoot 'deploy/deploy.sh'))) {
        $siteWsl = '/mnt/c/MisBlocks Site'
        Invoke-Native 'bash' @('-lc', "cd '$siteWsl' && ./deploy/deploy.sh '$Target'") $RepoRoot
        return
    }
    throw "bash или deploy/deploy.sh не найден. Запускайте из WSL/Git Bash окружения."
}

function Publish-Packages([string]$Target, [object[]]$Presets) {
    $remoteDownloads = "$RemoteSiteDir/downloads"
    Invoke-Ssh $Target "mkdir -p '$remoteDownloads'"
    foreach ($p in $Presets) {
        $zipPath = Join-Path $RepoRoot (Join-Path 'build/packages' $p.Package)
        if (!(Test-Path $zipPath)) { throw "Пакет не найден: $zipPath" }
        $remotePath = "$Target`:$remoteDownloads/$($p.DownloadName)"
        Write-Host "==> Загрузка: $($p.Package) -> $remotePath" -ForegroundColor Cyan
        Invoke-Scp $zipPath $remotePath
    }
    Invoke-Ssh $Target "chown -R misblocks:misblocks '$remoteDownloads' && systemctl restart '$RemoteService' && sleep 2 && systemctl is-active --quiet '$RemoteService'"
}

function New-Backup([string]$Target, [string]$Name, [bool]$IncludeDownloads = $true) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupName = "$Name-$stamp"
    $localDir = Join-Path $BackupDir $backupName
    Ensure-Dir $localDir
    $remoteBackup = "/home/misblocks/backups/$backupName"
    Write-Host "==> Бэкап на сервере: $remoteBackup" -ForegroundColor Cyan
    $dlCmd = if ($IncludeDownloads) {
        "mkdir -p '$remoteBackup/downloads' && cp -al '$RemoteSiteDir/downloads/.' '$remoteBackup/downloads/' 2>/dev/null || cp -a '$RemoteSiteDir/downloads/.' '$remoteBackup/downloads/' 2>/dev/null || true"
    } else {
        "true"
    }
    $cmd = @(
        "set -euo pipefail",
        "mkdir -p '$remoteBackup'",
        $dlCmd,
        "cp -a '$RemoteSiteDir/package.json' '$remoteBackup/' 2>/dev/null || true",
        "cp -a '$RemoteSiteDir/server.js' '$remoteBackup/' 2>/dev/null || true",
        "echo '$remoteBackup'"
    ) -join '; '
    Invoke-Ssh $Target $cmd
    Set-Content -Path (Join-Path $localDir 'remote_path.txt') -Value $remoteBackup -Encoding UTF8
    Set-Content -Path (Join-Path $localDir 'target.txt') -Value $Target -Encoding UTF8
    Set-Content -Path (Join-Path $localDir 'includes_downloads.txt') -Value ([string]$IncludeDownloads) -Encoding UTF8
    Write-Host "OK: backup metadata $localDir" -ForegroundColor Green
    return $backupName
}

function Get-Backups() {
    if (!(Test-Path $BackupDir)) { return @() }
    return Get-ChildItem $BackupDir -Directory | Sort-Object Name -Descending
}

function Restore-Backup([string]$Target) {
    $backups = @(Get-Backups)
    if ($backups.Count -eq 0) { Write-Host 'Бэкапов нет.' -ForegroundColor Yellow; Pause-Enter; return }
    $items = @($backups | ForEach-Object { $_.Name }) + 'Назад'
    $idx = Read-Menu 'Откатить деплой' $items
    if ($idx -lt 0 -or $idx -ge $backups.Count) { return }
    $backup = $backups[$idx]
    $remotePathFile = Join-Path $backup.FullName 'remote_path.txt'
    if (!(Test-Path $remotePathFile)) { Write-Host 'remote_path.txt не найден.' -ForegroundColor Red; Pause-Enter; return }
    $remotePath = (Get-Content $remotePathFile -Raw).Trim()
    $incFile = Join-Path $backup.FullName 'includes_downloads.txt'
    $hasDownloads = (!(Test-Path $incFile)) -or ((Get-Content $incFile -Raw).Trim().ToLower() -ne 'false')
    Write-Host "==> Откат из $remotePath" -ForegroundColor Cyan
    $restoreDownloads = if ($hasDownloads) {
        "if [ -d '$remotePath/downloads' ]; then cp -a '$remotePath/downloads/.' '$RemoteSiteDir/downloads/' 2>/dev/null || true; chown -R misblocks:misblocks '$RemoteSiteDir/downloads' 2>/dev/null || true; fi"
    } else {
        "echo 'backup has no downloads snapshot'"
    }
    $cmd = @(
        "set -euo pipefail",
        "test -d '$remotePath'",
        $restoreDownloads,
        "systemctl restart '$RemoteService'",
        "sleep 2",
        "systemctl is-active --quiet '$RemoteService'",
        "echo ROLLBACK_OK"
    ) -join '; '
    Invoke-Ssh $Target $cmd
    Write-Host 'Откат выполнен.' -ForegroundColor Green
    Pause-Enter
}

function Remove-Deployment([string]$Target) {
    $items = @('Удалить опубликованные пакеты Studio/Client из downloads', 'Удалить удалённый бэкап', 'Назад')
    $idx = Read-Menu 'Удалить' $items
    if ($idx -eq 0) {
        $confirm = Read-Host "Удалить все MisBlocks-* из $RemoteSiteDir/downloads на $Target? (yes/no)"
        if ($confirm -ne 'yes') { return }
        Invoke-Ssh $Target "rm -f '$RemoteSiteDir/downloads'/MisBlocks-Editor-*.zip '$RemoteSiteDir/downloads'/MisBlocks-Client-*.zip && systemctl restart '$RemoteService' && echo DELETE_OK"
        Write-Host 'Пакеты удалены.' -ForegroundColor Green
        Pause-Enter
    } elseif ($idx -eq 1) {
        $backups = @(Get-Backups)
        if ($backups.Count -eq 0) { Write-Host 'Бэкапов нет.' -ForegroundColor Yellow; Pause-Enter; return }
        $bItems = @($backups | ForEach-Object { $_.Name }) + 'Назад'
        $bIdx = Read-Menu 'Удалить бэкап' $bItems
        if ($bIdx -lt 0 -or $bIdx -ge $backups.Count) { return }
        $backup = $backups[$bIdx]
        $remotePath = (Get-Content (Join-Path $backup.FullName 'remote_path.txt') -Raw).Trim()
        $confirm = Read-Host "Удалить $remotePath и локальную метадату? (yes/no)"
        if ($confirm -ne 'yes') { return }
        Invoke-Ssh $Target "rm -rf '$remotePath' && echo REMOTE_DELETED"
        Remove-Item $backup.FullName -Recurse -Force
        Write-Host 'Бэкап удалён.' -ForegroundColor Green
        Pause-Enter
    }
}

function Change-Deployment([string]$Target) {
    $items = @('Перезалить текущие пакеты из build/packages', 'Перезапустить сервис сайта', 'Показать статус сервиса', 'Назад')
    $idx = Read-Menu 'Изменить текущий деплой' $items
    switch ($idx) {
        0 {
            $all = @($StudioPresets + $ClientPresets)
            Publish-Packages $Target $all
            Write-Host 'Пакеты перезалиты.' -ForegroundColor Green
            Pause-Enter
        }
        1 {
            Invoke-Ssh $Target "systemctl restart '$RemoteService' && sleep 2 && systemctl status '$RemoteService' --no-pager | head -12"
            Pause-Enter
        }
        2 {
            Invoke-Ssh $Target "systemctl status '$RemoteService' --no-pager | head -20; echo ---; ls -lh '$RemoteSiteDir/downloads' | tail -20"
            Pause-Enter
        }
    }
}

function Deploy-Product([string]$Target, [string]$Product, [object[]]$Presets) {
    Clear-Host
    Write-Host "==> $Product" -ForegroundColor Cyan
    $doBuild = Read-Host 'Собрать релизы из Godot? (y/n) [y]'
    if ([string]::IsNullOrWhiteSpace($doBuild)) { $doBuild = 'y' }
    $doPublish = Read-Host 'Загрузить пакеты на сайт/downloads? (y/n) [y]'
    if ([string]::IsNullOrWhiteSpace($doPublish)) { $doPublish = 'y' }

    if ($doBuild.ToLower() -eq 'y') {
        foreach ($p in $Presets) { Build-Preset $p }
        foreach ($p in $Presets) { Package-Preset $p }
    } else {
        foreach ($p in $Presets) {
            $artifact = Join-Path $RepoRoot $p.Artifact
            if (!(Test-Path $artifact)) { throw "Артефакт отсутствует: $artifact" }
            Package-Preset $p
        }
    }

    if ($doPublish.ToLower() -eq 'y') {
        $backup = New-Backup $Target $Product.Replace(' ','-') $true
        Write-Log "Backup created: $backup"
        Publish-Packages $Target $Presets
        Write-Host "Публикация $Product завершена." -ForegroundColor Green
    } else {
        Write-Host "Сборка/упаковка $Product завершена локально." -ForegroundColor Green
    }
    Pause-Enter
}

function Menu-Publish([string]$Target) {
    $items = @('Деплой MisBlocks Studio', 'Деплой MisBlocks Client', 'Назад')
    $idx = Read-Menu 'Публикация' $items
    switch ($idx) {
        0 { Deploy-Product $Target 'MisBlocks Studio' $StudioPresets }
        1 { Deploy-Product $Target 'MisBlocks Client' $ClientPresets }
    }
}

function Menu-Update([string]$Target) {
    $items = @('Деплой изменений на сайт', 'Назад')
    $idx = Read-Menu 'Обновление' $items
    if ($idx -eq 0) {
        # Site deploy rsync replaces site files; downloads/ is excluded, so backup only metadata.
        New-Backup $Target 'Site' $false | Out-Null
        Deploy-Site $Target
        Write-Host 'Сайт обновлён.' -ForegroundColor Green
        Pause-Enter
    }
}

function Menu-Manage([string]$Target) {
    $items = @('Изменить', 'Откатить', 'Удалить', 'Назад')
    $idx = Read-Menu 'Управление текущим деплоем' $items
    switch ($idx) {
        0 { Change-Deployment $Target }
        1 { Restore-Backup $Target }
        2 { Remove-Deployment $Target }
    }
}

function Main {
    $target = $DefaultTarget
    while ($true) {
        $items = @(
            "Публикация",
            "Обновление",
            "Управление текущим деплоем",
            "Сменить цель [$target]",
            "Выход"
        )
        $idx = Read-Menu 'Выберите действие:' $items
        switch ($idx) {
            0 { Menu-Publish $target }
            1 { Menu-Update $target }
            2 { Menu-Manage $target }
            3 { $target = Get-Target }
            4 { break }
            -1 { break }
        }
    }
    Clear-Host
    Write-Host 'Выход.' -ForegroundColor DarkGray
}

try {
    Main
} catch {
    Write-Host ''
    Write-Host "ОШИБКА: $($_.Exception.Message)" -ForegroundColor Red
    Write-Log "ERROR: $($_.Exception.Message)"
    if ($_.ScriptStackTrace) { Write-Log $_.ScriptStackTrace }
    Pause-Enter 'Нажмите Enter для выхода...'
    exit 1
}
