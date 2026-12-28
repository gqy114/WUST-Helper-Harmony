[CmdletBinding()]
param(
    [ValidateSet('debug', 'release')]
    [string]$BuildMode = 'debug',
    [string]$OutputDirectory = ''
)

$ErrorActionPreference = 'Stop'

function Find-Directory([string[]]$Candidates) {
    foreach ($candidate in $Candidates) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-Path -LiteralPath $candidate -PathType Container)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return $null
}

function Find-File([string[]]$Candidates) {
    foreach ($candidate in $Candidates) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    return $null
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$devecoHome = Find-Directory @(
    $env:DEVECO_STUDIO_HOME,
    $env:DEVECO_HOME,
    'C:\Program Files\Huawei\DevEco Studio'
)

$hvigor = Find-File @(
    $env:HVIGORW,
    $(if ($devecoHome) { Join-Path $devecoHome 'tools\hvigor\bin\hvigorw.bat' }),
    $(if ($devecoHome) { Join-Path $devecoHome 'tools\hvigor\bin\hvigorw' })
)
if (-not $hvigor) {
    throw 'hvigorw was not found. Install DevEco Studio or set HVIGORW/DEVECO_STUDIO_HOME.'
}

if ([string]::IsNullOrWhiteSpace($env:DEVECO_SDK_HOME)) {
    $sdkHome = $null
    if ($devecoHome) {
        $sdkHome = Join-Path $devecoHome 'sdk'
    }
    if ($sdkHome -and (Test-Path -LiteralPath $sdkHome -PathType Container)) {
        $env:DEVECO_SDK_HOME = (Resolve-Path -LiteralPath $sdkHome).Path
    }
}
if ([string]::IsNullOrWhiteSpace($env:DEVECO_SDK_HOME) -or -not (Test-Path -LiteralPath $env:DEVECO_SDK_HOME -PathType Container)) {
    throw 'HarmonyOS SDK was not found. Set DEVECO_SDK_HOME to the DevEco Studio sdk directory.'
}

Push-Location $repoRoot
try {
    # hvigor 在没有可停止的守护进程时会向 stderr 输出提示，PowerShell 5.1
    # 在 Stop 模式下会把该提示当成异常。停止失败不影响后续的全量构建。
    & $hvigor --stop-daemon 1>$null 2>$null
    & $hvigor assembleHap --mode module -p 'product=default' -p "buildMode=$BuildMode"
    if ($LASTEXITCODE -ne 0) {
        throw "Hvigor build failed with exit code $LASTEXITCODE."
    }

    $hapRoot = Join-Path $repoRoot 'entry\build\default\outputs\default'
    $hap = Get-ChildItem -LiteralPath $hapRoot -Filter '*.hap' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if (-not $hap) {
        throw "Build completed without an HAP artifact: $hapRoot"
    }

    if (-not [string]::IsNullOrWhiteSpace($OutputDirectory)) {
        New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
        Copy-Item -LiteralPath $hap.FullName -Destination (Join-Path $OutputDirectory $hap.Name) -Force
    }

    $hash = (Get-FileHash -LiteralPath $hap.FullName -Algorithm SHA256).Hash
    Write-Output "HAP_BUILD_SUCCESS=$($hap.FullName)"
    Write-Output "HAP_SHA256=$hash"
}
finally {
    Pop-Location
}
