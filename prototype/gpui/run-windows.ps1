$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $target = 'x86_64-pc-windows-msvc'
    $exe = Join-Path $PSScriptRoot "target\$target\debug\capto-lab.exe"
    if (Get-Process -Name 'capto-lab' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
        Write-Host 'Capto Lab is already running.'
        return
    }
    cargo test --locked --target $target
    if ($LASTEXITCODE -ne 0) { throw 'Capto Lab tests failed.' }
    cargo build --locked --target $target
    if ($LASTEXITCODE -ne 0) { throw 'Capto Lab build failed.' }
    $bridge = Join-Path (Split-Path $exe) 'native'
    dotnet restore native/windows/CaptoLab.Native.csproj --locked-mode
    if ($LASTEXITCODE -ne 0) { throw 'Native bridge dependency restore failed.' }
    dotnet publish native/windows/CaptoLab.Native.csproj --no-restore --configuration Release --self-contained false --output $bridge
    if ($LASTEXITCODE -ne 0) { throw 'Native bridge build failed.' }
    Start-Process -FilePath $exe
} finally {
    Pop-Location
}
