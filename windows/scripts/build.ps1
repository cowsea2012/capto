param([string]$Version = '0.1.0')
$ErrorActionPreference='Stop'
if($Version -notmatch '^\d+\.\d+\.\d+$'){throw 'Version must be N.N.N'}
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Push-Location (Join-Path $root 'windows')
try {
  dotnet publish .\Capto.Windows\Capto.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=false -p:Version=$Version -p:AssemblyVersion="$Version.0" -p:RestoreLockedMode=true -o (Join-Path $root 'build\windows\publish')
  if($LASTEXITCODE -ne 0){throw 'dotnet publish failed'}
} finally {Pop-Location}
