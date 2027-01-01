param(
  [Parameter(Mandatory=$true)][string]$V1PortableZip,
  [Parameter(Mandatory=$true)][string]$V2ReleaseDirectory,
  [string]$WorkingDirectory = "$env:TEMP\CaptoUpdateAcceptance-$(Get-Date -Format yyyyMMddHHmmss)",
  [int]$Port = 8765,
  [int]$TimeoutSeconds = 180,
  [ValidateSet('None','Offline','BadFeed','BadPackage')][string]$Fault = 'None'
)
$ErrorActionPreference = 'Stop'
if($env:OS -ne 'Windows_NT' -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Run natively in x64 PowerShell on the target Windows x64 machine' }
$os=Get-CimInstance Win32_OperatingSystem
if([int]$os.BuildNumber -lt 19045){throw 'Windows 10 22H2 (19045) or newer is required'}
$V1PortableZip=(Resolve-Path $V1PortableZip).Path
$V2ReleaseDirectory=(Resolve-Path $V2ReleaseDirectory).Path
if (Test-Path $WorkingDirectory) { throw "WorkingDirectory exists: $WorkingDirectory" }
New-Item -ItemType Directory -Path $WorkingDirectory | Out-Null
$WorkingDirectory=(Resolve-Path $WorkingDirectory).Path
@{os=$os.Caption;build=$os.BuildNumber;architecture=$env:PROCESSOR_ARCHITECTURE;fault=$Fault;startedUtc=[DateTime]::UtcNow.ToString('o');v1ZipSha256=(Get-FileHash $V1PortableZip -Algorithm SHA256).Hash} | ConvertTo-Json | Set-Content (Join-Path $WorkingDirectory 'environment.json')
$root = Join-Path $WorkingDirectory 'Capto'
Expand-Archive -Path $V1PortableZip -DestinationPath $root
if (!(Test-Path "$root\Update.exe") -or !(Test-Path "$root\current\Capto.exe") -or !(Test-Path "$root\Capto.exe")) { throw 'Unexpected real Velopack portable layout' }
$feed = Join-Path $WorkingDirectory 'feed'
Copy-Item -Path $V2ReleaseDirectory -Destination $feed -Recurse
if (!(Test-Path "$feed\releases.win.json") -or !(Test-Path "$feed\capto-manifest.json")) { throw 'Missing v2 feed' }
if($Fault -eq 'BadFeed'){[IO.File]::AppendAllText("$feed\releases.win.json",' ')}
if($Fault -eq 'BadPackage'){
  $package=Get-ChildItem $feed -Filter '*-full.nupkg' | Select-Object -First 1
  if(!$package){throw 'Missing v2 package'}
  [IO.File]::AppendAllText($package.FullName,'tampered')
}
$data = Join-Path $root 'Data'
New-Item -ItemType Directory -Path "$data\Recovery" -Force | Out-Null
[IO.File]::WriteAllText("$data\Recovery\sentinel.txt", 'must-survive-update')
$config = @{ sourceUrl = "http://127.0.0.1:$Port"; publicKeyPem = ''; localUnsignedTest = $true; timeoutSeconds = 60 } | ConvertTo-Json
[IO.File]::WriteAllText("$data\update-settings.json", $config)
$job = if($Fault -ne 'Offline'){Start-Job -ArgumentList $feed,$Port -ScriptBlock {
  param($folder,$port)
  $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$port)
  $listener.Start()
  Write-Output 'CAPTO_FEED_READY'
  try {
    while($true) {
      $client=$listener.AcceptTcpClient()
      try {
        $stream=$client.GetStream()
        $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::ASCII,$false,1024,$true)
        $request=$reader.ReadLine()
        if(!$request){continue}
        while(($line=$reader.ReadLine()) -ne $null -and $line -ne ''){}
        $parts=$request.Split(' ')
        $name=if($parts.Count -ge 2){[IO.Path]::GetFileName($parts[1].Split('?')[0])}else{''}
        $path=Join-Path $folder $name
        if($parts[0] -ne 'GET' -or !(Test-Path $path -PathType Leaf)) {
          $header=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 404 Not Found`r`nContent-Length: 0`r`nConnection: close`r`n`r`n")
          $stream.Write($header,0,$header.Length)
        } else {
          $bytes=[IO.File]::ReadAllBytes($path)
          $header=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
          $stream.Write($header,0,$header.Length)
          $stream.Write($bytes,0,$bytes.Length)
        }
      } finally { $client.Close() }
    }
  } finally { $listener.Stop() }
}} else {$null}
try {
  $ready=$Fault -eq 'Offline'
  for($i=0;$i -lt 50 -and !$ready;$i++) {
    if($job.State -eq 'Failed'){throw "Feed server failed: $(Receive-Job $job)"}
    if(@(Receive-Job $job -ErrorAction Stop) -contains 'CAPTO_FEED_READY'){$ready=$true;break}
    Start-Sleep -Milliseconds 100
  }
  if(!$ready){throw 'Local feed server did not become ready'}
  $before=[regex]::Match([IO.File]::ReadAllText("$root\current\sq.version"),'<version>([^<]+)</version>').Groups[1].Value
  $process=Start-Process -FilePath "$root\Capto.exe" -ArgumentList '--update-smoke' -PassThru
  $resultPath="$data\UpdateSmoke\result.json"
  $deadline=(Get-Date).AddSeconds($TimeoutSeconds)
  $result=$null
  while((Get-Date) -lt $deadline -and !$result){
    if(Test-Path $resultPath){try{$result=Get-Content $resultPath -Raw | ConvertFrom-Json}catch{}}
    if(!$result){Start-Sleep -Milliseconds 500}
  }
  if(!$result){throw "Update smoke timed out; starting process PID $($process.Id)"}
  $after=[regex]::Match([IO.File]::ReadAllText("$root\current\sq.version"),'<version>([^<]+)</version>').Groups[1].Value
  if((Get-Content "$data\Recovery\sentinel.txt" -Raw) -ne 'must-survive-update'){throw 'Portable Data sentinel lost'}
  if($Fault -eq 'None') {
    if($before -eq $after -or $result.version -ne "$after.0"){throw "Version mismatch: before=$before after=$after result=$($result.version)"}
    if($result.result -ne "pass" -or $result.width -ne 32 -or $result.height -ne 24 -or $result.name -ne "Capto Update Smoke"){throw "Recovery failed: $(Get-Content $resultPath -Raw)"}
    Write-Host "PASS v$before -> v$after; recovery and Data sentinel survived"
  } else {
    if($before -ne $after){throw "Fault $Fault unexpectedly updated the app"}
    if($result.result -ne 'fail'){throw "Fault $Fault was not detected: $(Get-Content $resultPath -Raw)"}
    Write-Host "PASS $Fault preserved v$before and Data sentinel"
  }
  Write-Host "Evidence: $resultPath"
} finally {
  if($job){Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue}
  # Only close the disposable synthetic instance owned by this invocation. Never kill another Capto.
  foreach($appProcess in @(Get-Process -Name Capto -ErrorAction SilentlyContinue)) {
    if($appProcess.Path -eq "$root\current\Capto.exe" -or $appProcess.Path -eq "$root\Capto.exe") {
      if($appProcess.MainWindowHandle -ne 0){$null=$appProcess.CloseMainWindow()}
      if(!$appProcess.WaitForExit(15000)){Write-Warning "Synthetic test instance PID $($appProcess.Id) remains open; close it normally before the next run."}
    }
  }
}
