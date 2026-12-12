$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$payload = Join-Path $root 'payload'
$zip = 'C:\MisBlocks\build\packages\MisBlocks-Editor-Windows.zip'
$clientZip = 'C:\MisBlocks\build\packages\MisBlocks-Client-Windows.zip'
$out = Join-Path $root 'out'

if (!(Test-Path $zip)) { throw "Payload zip not found: $zip" }
if (!(Test-Path $clientZip)) { throw "Payload zip not found: $clientZip" }
if (Test-Path $payload) { Remove-Item $payload -Recurse -Force }
New-Item -ItemType Directory -Force -Path $payload | Out-Null
Expand-Archive -Path $zip -DestinationPath $payload -Force
Expand-Archive -Path $clientZip -DestinationPath $payload -Force
New-Item -ItemType Directory -Force -Path $out | Out-Null

$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
& wix build (Join-Path $root 'Package.wxs') `
  -arch x64 `
  -ext WixToolset.UI.wixext `
  -d PayloadDir=$payload `
  -o (Join-Path $out 'MisBlocksSetup.msi')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$siteDl = 'C:\MisBlocks Site\downloads\MisBlocksSetup.msi'
if (Test-Path 'C:\MisBlocks Site\downloads') {
  Copy-Item (Join-Path $out 'MisBlocksSetup.msi') $siteDl -Force
  Write-Host "Copied to $siteDl"
}
Write-Host "Built $out\MisBlocksSetup.msi"
