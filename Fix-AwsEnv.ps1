<#
.SYNOPSIS
    Creates (or repairs) an isolated conda env with a matching boto3 / botocore / aiobotocore set,
    then verifies it. Windows counterpart of the WSL fix.

.EXAMPLE
    .\Fix-AwsEnv.ps1                 # create/repair env "aws" and verify
    .\Fix-AwsEnv.ps1 -CheckOnly      # just run the checks
    .\Fix-AwsEnv.ps1 -CleanBase      # also remove AWS libs from the base env
    .\Fix-AwsEnv.ps1 -EnvName s3 -PythonVersion 3.11
#>
[CmdletBinding()]
param(
    [string]$EnvName       = "aws",
    [string]$PythonVersion = "3.12",
    [switch]$CheckOnly,
    [switch]$CleanBase
)

$ErrorActionPreference = "Stop"

function Write-Step($msg) { Write-Host "`n== $msg ==" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "  [OK]   $msg" -ForegroundColor Green }
function Write-Bad($msg)  { Write-Host "  [FAIL] $msg" -ForegroundColor Red }

# --- Locate conda.exe ---------------------------------------------------------
function Find-Conda {
    $candidates = @()
    if ($env:CONDA_EXE) { $candidates += $env:CONDA_EXE }
    $cmd = Get-Command conda.exe -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }
    foreach ($root in @("$env:USERPROFILE\anaconda3", "$env:USERPROFILE\miniconda3",
                        "$env:ProgramData\anaconda3", "$env:ProgramData\miniconda3",
                        "$env:LOCALAPPDATA\anaconda3", "$env:LOCALAPPDATA\miniconda3")) {
        $candidates += Join-Path $root "Scripts\conda.exe"
    }
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    throw "conda.exe not found. Open an 'Anaconda PowerShell Prompt' or set `$env:CONDA_EXE."
}

$Conda = Find-Conda
Write-Host "Using conda: $Conda"

# Run python inside an env without needing 'conda activate'
function Invoke-EnvPython {
    param([string]$Env, [string[]]$PyArgs)
    $out = & $Conda run -n $Env python @PyArgs 2>&1
    return [pscustomobject]@{ Code = $LASTEXITCODE; Output = ($out | Out-String).Trim() }
}

function Test-EnvExists([string]$Env) {
    $json = & $Conda env list --json | Out-String | ConvertFrom-Json
    return [bool]($json.envs | Where-Object { (Split-Path $_ -Leaf) -eq $Env })
}

# --- Build / repair ------------------------------------------------------------
if (-not $CheckOnly) {
    Write-Step "Environment '$EnvName'"
    if (Test-EnvExists $EnvName) {
        Write-Ok "exists"
    } else {
        Write-Host "  creating with python=$PythonVersion ..."
        & $Conda create -y -n $EnvName "python=$PythonVersion" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "conda create failed" }
        Write-Ok "created"
    }

    Write-Step "Installing aiobotocore (sets the botocore range)"
    $r = Invoke-EnvPython $EnvName @("-m", "pip", "install", "-U", "aiobotocore")
    if ($r.Code -ne 0) { Write-Host $r.Output; throw "aiobotocore install failed" }
    Write-Ok "aiobotocore installed"

    $bc = (Invoke-EnvPython $EnvName @("-c", "import botocore; print(botocore.__version__)")).Output
    Write-Host "  botocore resolved to $bc"

    Write-Step "Installing boto3 matched to botocore $bc"
    $r = Invoke-EnvPython $EnvName @("-m", "pip", "install", "boto3==$bc")
    if ($r.Code -ne 0) {
        Write-Host "  exact boto3==$bc not available, letting pip pick a match ..."
        $r = Invoke-EnvPython $EnvName @("-m", "pip", "install", "boto3", "botocore==$bc")
        if ($r.Code -ne 0) { Write-Host $r.Output; throw "boto3 install failed" }
    }
    Write-Ok "boto3 installed"
}

# --- Verify --------------------------------------------------------------------
$failed = $false

Write-Step "pip check ($EnvName)"
$r = Invoke-EnvPython $EnvName @("-m", "pip", "check")
Write-Host "  $($r.Output)"
if ($r.Code -eq 0) { Write-Ok "no broken requirements" } else { Write-Bad "conflicts found"; $failed = $true }

Write-Step "Import test ($EnvName)"
$py = "import boto3, botocore, aiobotocore; " +
      "print('boto3', boto3.__version__, '| botocore', botocore.__version__, '| aiobotocore', aiobotocore.__version__); " +
      "assert boto3.__version__.split('.')[:2] == botocore.__version__.split('.')[:2], 'boto3/botocore minor mismatch'"
$r = Invoke-EnvPython $EnvName @("-c", $py)
Write-Host "  $($r.Output)"
if ($r.Code -eq 0) { Write-Ok "imports fine, versions in step" } else { Write-Bad "import or version check failed"; $failed = $true }

# --- Optional: clean base --------------------------------------------------------
if ($CleanBase) {
    Write-Step "Cleaning AWS libs from base"
    $r = Invoke-EnvPython "base" @("-m", "pip", "uninstall", "-y", "aiobotocore", "boto3", "botocore", "s3transfer")
    Write-Host $r.Output
    $r = Invoke-EnvPython "base" @("-m", "pip", "check")
    Write-Host "  base pip check: $($r.Output)"
}

Write-Step "Result"
if ($failed) {
    Write-Bad "Environment '$EnvName' needs attention (see above)."
    exit 1
} else {
    Write-Ok "Environment '$EnvName' is healthy. Use it with:  conda activate $EnvName"
    exit 0
}
