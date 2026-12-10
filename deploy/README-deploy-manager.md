# MisBlocks Deploy Manager

PowerShell TUI for packaging and deploying MisBlocks Studio/Client builds and
the website downloads.

## Running

From Windows:

```powershell
C:\MisBlocks\deploy\DeployManager.cmd
```

Or directly:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\MisBlocks\deploy\DeployManager.ps1
```

## What it does

- **Publish**: export Godot releases (Studio/Client), pack them into zip files,
  back up the remote `downloads/` directory, upload to the site and restart the
  `misblocks-site` service.
- **Update**: deploy the website through its own `deploy/deploy.sh`
  (bash/rsync/ssh).
- **Manage**: re-upload packages, check service status, restore a backup and
  remove old packages/backups.

## Requirements

- Windows PowerShell 5+ / PowerShell 7+.
- `ssh` and `scp`.
- `bash` + `rsync` for website deployment (usually WSL or Git Bash).
- Godot 4.7.2 at `C:\Godot_v4.7.2-stable_win64.exe` or `godot` in `PATH`.
- SSH access to the target host. Set `MISBLOCKS_DEPLOY_TARGET` or enter the
  target when prompted.

## Paths

- MisBlocks repository: `C:\MisBlocks`
- Website: `C:\MisBlocks Site`
- Build artifacts: `C:\MisBlocks\build\...`
- Download packages: `C:\MisBlocks\build\packages\...`
- Local backup metadata: `C:\MisBlocks\deploy\backups\...`
- Logs: `C:\MisBlocks\deploy\logs\...`

These defaults match the maintainers' Windows layout. Adjust the variables at
the top of `DeployManager.ps1` if your checkout lives elsewhere.

## Notes

- Rollback restores the remote `downloads/` directory from the backup created
  before publishing/updating.
- Removing packages deletes `MisBlocks-Editor-*.zip` and
  `MisBlocks-Client-*.zip` from the remote downloads.
- Before deploying, verify SSH access:
  `ssh <target> echo ok`.
