$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Push-Location (Join-Path $root 'windows')
try {
  dotnet build .\Capto.Core.Tests\Capto.Core.Tests.csproj -p:RestoreLockedMode=true
  if($LASTEXITCODE -ne 0){throw 'Core test build failed'}
  dotnet build .\Capto.Update.Tests\Capto.Update.Tests.csproj -p:RestoreLockedMode=true
  if($LASTEXITCODE -ne 0){throw 'Update test build failed'}
} finally {Pop-Location}
Push-Location $root
try {
  dotnet exec (Join-Path $root 'windows\Capto.Core.Tests\bin\Debug\net10.0\Capto.Core.Tests.dll')
  if($LASTEXITCODE -ne 0){throw 'Core tests failed'}
  dotnet exec (Join-Path $root 'windows\Capto.Update.Tests\bin\Debug\net10.0\Capto.Update.Tests.dll')
  if($LASTEXITCODE -ne 0){throw 'Update tests failed'}
} finally {Pop-Location}
