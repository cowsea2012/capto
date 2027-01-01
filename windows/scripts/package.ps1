param([Parameter(Mandatory=$true)][string]$Version,[string]$OutputDirectory,[string]$SignTemplate,[string]$SignParams)
$ErrorActionPreference='Stop'
if($SignTemplate -and $SignParams){throw 'Choose only one signing method'}
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if(!$OutputDirectory){$OutputDirectory=Join-Path $root "build\windows\releases\$Version"}
& (Join-Path $PSScriptRoot 'build.ps1') -Version $Version
if(!(Test-Path (Join-Path $root 'build\windows\publish\Capto.exe'))){throw 'Real Capto.exe missing'}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
Push-Location (Join-Path $root 'windows')
try {
  dotnet tool restore
  if($LASTEXITCODE -ne 0){throw 'vpk restore failed'}
  $vpkArgs=@('tool','run','vpk','--','pack','--runtime','win-x64','--channel','win','--packId','Capto','--packVersion',$Version,'--packDir',(Join-Path $root 'build\windows\publish'),'--mainExe','Capto.exe','--packTitle','Capto','--noInst','--delta','None','--outputDir',$OutputDirectory)
  if($SignTemplate){$vpkArgs+=@('--signTemplate',$SignTemplate)}
  if($SignParams){$vpkArgs+=@('--signParams',$SignParams)}
  & dotnet @vpkArgs
  if($LASTEXITCODE -ne 0){throw 'vpk pack failed'}
} finally {Pop-Location}
Move-Item (Join-Path $OutputDirectory 'Capto-win-Portable.zip') (Join-Path $OutputDirectory "Capto-win-$Version-Portable.zip") -Force
& (Join-Path $PSScriptRoot 'make-manifest.ps1') -ReleaseDirectory $OutputDirectory
