[CmdletBinding()]
param(
    [ValidateSet('debug', 'release')]
    [string]$BuildMode = 'debug',
    [string]$OutputDirectory = '',
    [switch]$Unsigned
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

# PowerShell 5.1 在 Stop 模式下会把原生命令写往 stderr 的提示当成异常并终止脚本。
# 调用 hvigor 期间临时切到 Continue，只依据 $LASTEXITCODE 判断成功失败。
function Invoke-Hvigor([string[]]$Arguments) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    if ($Arguments -contains '--stop-daemon') {
        # 停止守护进程的提示不应进入函数返回管道，也不影响后续构建。
        & $hvigor @Arguments 1>$null 2>$null
    } else {
        # Out-Host 实时显示构建日志，同时避免原生命令输出污染函数返回值。
        & $hvigor @Arguments | Out-Host
    }
    $ErrorActionPreference = $previous
    $exitCode = [int]$LASTEXITCODE
    return $exitCode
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

if ($Unsigned -and $BuildMode -ne 'debug') {
    throw 'Unsigned builds are only supported for debug mode.'
}

Push-Location $repoRoot
$profilePath = Join-Path $repoRoot 'build-profile.json5'
$unsignedProfilePath = Join-Path $repoRoot 'build-profile.ci.json5'
$profileBackupPath = $null
$hadProfile = Test-Path -LiteralPath $profilePath -PathType Leaf
try {
    if ($Unsigned) {
        if (-not (Test-Path -LiteralPath $unsignedProfilePath -PathType Leaf)) {
            throw "Unsigned build profile was not found: $unsignedProfilePath"
        }
        $profileBackupPath = Join-Path ([IO.Path]::GetTempPath()) ("wusthelper-build-profile-" + [Guid]::NewGuid().ToString() + '.json5')
        if ($hadProfile) {
            [IO.File]::Copy($profilePath, $profileBackupPath, $true)
        }
        [IO.File]::Copy($unsignedProfilePath, $profilePath, $true)
    }
    # hvigor 在没有可停止的守护进程时会向 stderr 输出提示；停止失败不影响后续的全量构建。
    $null = Invoke-Hvigor @('--stop-daemon')
    $buildExit = Invoke-Hvigor @('assembleHap', '--mode', 'module', '-p', 'product=default', '-p', "buildMode=$BuildMode")
    if ($buildExit -ne 0) {
        throw "Hvigor build failed with exit code $buildExit."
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
    if ($Unsigned) {
        if ($hadProfile) {
            [IO.File]::Copy($profileBackupPath, $profilePath, $true)
        } elseif (Test-Path -LiteralPath $profilePath -PathType Leaf) {
            [IO.File]::Delete($profilePath)
        }
        if ($profileBackupPath -and (Test-Path -LiteralPath $profileBackupPath -PathType Leaf)) {
            [IO.File]::Delete($profileBackupPath)
        }
    }
}
