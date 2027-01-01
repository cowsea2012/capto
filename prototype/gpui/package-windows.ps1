param(
    [Parameter(Mandatory=$true)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [string]$SignTemplate
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$out = Join-Path $root "build/windows-gpui/$Version"
if (Test-Path $out) { throw 'Choose a fresh staging directory before packing.' }
$stage = Join-Path $out 'publish'
$release = Join-Path $out 'releases'
$target = 'x86_64-pc-windows-msvc'
Push-Location $PSScriptRoot
try {
    cargo test --release --locked --features installed --target $target
    if ($LASTEXITCODE) { throw 'Editor tests failed' }
    cargo build --release --locked --features installed --target $target
    if ($LASTEXITCODE) { throw 'Editor build failed' }
    dotnet publish native/windows/CaptoLab.Native.csproj -c Release -r win-x64 --self-contained true -p:InstalledCapto=true -p:RestoreLockedMode=true -p:Version=$Version -o $stage
    if ($LASTEXITCODE) { throw 'Capto host build failed' }
    Copy-Item "target/$target/release/capto-lab.exe" (Join-Path $stage 'Capto.Editor.exe')
    Copy-Item LICENSE-GPUI $stage
    # ScreenRecorderLib uses the VC++ runtime even with a self-contained .NET host.
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw "Visual Studio C++ tools missing" }
    $crt = Get-Item "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" | Sort-Object FullName -Descending | Select-Object -First 1
    if (!$crt) { throw "Missing x64 VC redistributables" }
    Copy-Item "$($crt.FullName)\*.dll" $stage
    Get-ChildItem $stage -Filter '*.pdb' | Remove-Item
    if (!(Test-Path (Join-Path $stage 'Capto.exe'))) { throw 'Missing update host' }
    Set-Location (Join-Path $root 'windows')
    dotnet tool restore
    if ($LASTEXITCODE) { throw 'vpk restore failed' }
    $options = @('tool','run','vpk','--','pack','--runtime','win-x64','--channel','win','--packId','Capto','--packVersion',$Version,'--packDir',$stage,'--mainExe','Capto.exe','--packTitle','Capto','--noInst','--delta','None','--outputDir',$release)
    if ($SignTemplate) { $options += @('--signTemplate',$SignTemplate) }
    else { Write-Warning 'Local test package only. No Windows signing template supplied.' }
    dotnet @options
    if ($LASTEXITCODE) { throw 'vpk pack failed' }
    $zip = Join-Path $release "Capto-win-$Version-Portable.zip"
    Move-Item (Join-Path $release 'Capto-win-Portable.zip') $zip
    Get-FileHash -Algorithm SHA256 $zip
} finally { Pop-Location }
