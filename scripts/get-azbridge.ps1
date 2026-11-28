$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root '.tools'
$archive = Join-Path $tools 'azbridge-0.16.1-win-x64.zip'
$destination = Join-Path $tools 'azbridge-win-x64'
$url = 'https://github.com/Azure/azure-relay-bridge/releases/download/v0.16.1/azbridge.0.16.1.win-x64.zip'
$expectedHash = '4ac85f4270c55271a419c3f5a13cb40606cf1edb5a4fa3c6bae066c7f7fc86f9'

New-Item -ItemType Directory -Path $tools -Force | Out-Null
Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing
if ((Get-FileHash -Path $archive -Algorithm SHA256).Hash -ne $expectedHash) {
    throw 'azbridge archive checksum mismatch'
}
Expand-Archive -Path $archive -DestinationPath $destination -Force
Remove-Item $archive
Write-Host "azbridge is available at $destination\azbridge.exe"
