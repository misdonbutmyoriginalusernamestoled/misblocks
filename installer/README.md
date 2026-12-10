# MisBlocks WiX Installer

Windows Installer (MSI) base for MisBlocks, built with WiX Toolset v7 and `WixUI_FeatureTree`.

## Prerequisites

- .NET SDK 8+
- WiX CLI v7 (`wix --version`)
- WiX UI extension: `wix extension add -g WixToolset.UI.wixext/7.0.1`
- OSMF EULA accepted for WiX v7: `wix eula accept wix7`

## Build

From Windows PowerShell:

```powershell
cd C:\MisBlocks\installer
.\build.ps1
```

Output: `C:\MisBlocks\installer\out\MisBlocksSetup.msi`

## Notes

- `build.ps1` extracts payload from `C:\MisBlocks\build\packages\MisBlocks-Editor-Windows.zip` into `installer\payload\`.
- Builds `out\MisBlocksSetup.msi` and copies it to `C:\MisBlocks Site\downloads\MisBlocksSetup.msi` when the site downloads folder exists.
- MSI UI is classic Windows Installer UI (`WixUI_FeatureTree`) with license, destination folder, feature selection, and progress.
- Features: Editor, Client. Shortcuts: Start Menu + Desktop (Editor) + Website shortcut.
- Branding: `MisBlocks.ico`, `installer-banner.bmp`, `installer-dialog.bmp`.
- For visual drag-drop dialog editing, use Visual Studio + HeatWave; raw WiX `.wxs` is XML.
