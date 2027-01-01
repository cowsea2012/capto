param([Parameter(Mandatory=$true)][string]$ReleaseDirectory)
$ErrorActionPreference='Stop'
$feed=Join-Path $ReleaseDirectory 'releases.win.json'
if(!(Test-Path $feed)){throw 'Real Velopack feed missing'}
$parsed=Get-Content $feed -Raw | ConvertFrom-Json
$files=[ordered]@{}
$files['releases.win.json']=(Get-FileHash $feed -Algorithm SHA256).Hash
foreach($asset in $parsed.Assets){
  $name=$asset.FileName
  if([IO.Path]::GetFileName($name) -ne $name){throw "Unsafe asset name: $name"}
  $path=Join-Path $ReleaseDirectory $name
  if(!(Test-Path $path)){throw "Missing real asset: $name"}
  $files[$name]=(Get-FileHash $path -Algorithm SHA256).Hash
}
Get-ChildItem $ReleaseDirectory -Filter '*-Portable.zip' | ForEach-Object { $files[$_.Name]=(Get-FileHash $_.FullName -Algorithm SHA256).Hash }
$sorted=[ordered]@{}
foreach($key in ($files.Keys | Sort-Object -CaseSensitive)){ $sorted[$key]=$files[$key] }
$json=$sorted | ConvertTo-Json -Compress -Depth 3
[IO.File]::WriteAllText((Join-Path $ReleaseDirectory 'capto-manifest.json'),$json,[Text.UTF8Encoding]::new($false))
Write-Host "Prepared $($files.Count) hashes; unsigned until signature added."
