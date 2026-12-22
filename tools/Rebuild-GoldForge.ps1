<#
.SYNOPSIS
  Refreshes GoldForge's data in one step: ForeverDB export, then the three converters.

.DESCRIPTION
  Steps, in order (each stops the script if it fails):
    1. Export-ForeverDB.ps1                 professions + gathering lists   (~35 API calls)
    2. Export-ForeverDB.ps1 -Vendors        vendor stock                    (~12 calls)
    3. Export-ForeverDB.ps1 -Creatures      mob drop tables, only with -Creatures (~2,000 calls, ~40 min, resumable)
    4. build_overlay.py   -> Overlay.lua     recipes, trainers, recipe vendors
    5. build_farm.py      -> FarmData.lua    mobs, fishing, herbalism, mining
    6. build_vendors.py   -> VendorData.lua  vendor items, Darkmoon Faire list
  Then /reload in game (no restart needed: no new files).

  The API key is asked for once (hidden input) unless $env:FOREVERDB_KEY is already set.
  It is held only in this PowerShell window's memory for the run and cleared at the end,
  even if a step fails. It is never written to a file.

.PARAMETER Creatures
  Also re-export mob drop tables. Only needed after a big content patch.
  Already-saved creatures are skipped, so an interrupted run can just be started again.

.PARAMETER SkipExport
  Don't call the API; just rebuild the .lua files from what's already in ..\export.

.PARAMETER AddonPath
  The GoldForge addon folder. Default: the GOLDFORGE_ADDON environment variable, else
  N:\wow-forever\World of Warcraft\_forever_\Interface\AddOns\GoldForge

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Rebuild-GoldForge.ps1
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Rebuild-GoldForge.ps1 -Creatures
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Rebuild-GoldForge.ps1 -SkipExport
#>
param(
    [switch]$Creatures,
    [switch]$SkipExport,
    [string]$AddonPath
)

$ErrorActionPreference = 'Stop'
$Tools = $PSScriptRoot

if (-not $AddonPath) { $AddonPath = $env:GOLDFORGE_ADDON }
if (-not $AddonPath) { $AddonPath = 'N:\wow-forever\World of Warcraft\_forever_\Interface\AddOns\GoldForge' }
if (-not (Test-Path (Join-Path $AddonPath 'GoldForge.toc'))) {
    throw "GoldForge.toc not found in '$AddonPath'. Pass -AddonPath or set GOLDFORGE_ADDON."
}

# Find Python 3: the py launcher first, then python.
$Py = $null
if (Get-Command py -ErrorAction SilentlyContinue) { $Py = @('py', '-3') }
elseif (Get-Command python -ErrorAction SilentlyContinue) { $Py = @('python') }
else { throw 'Python 3 not found. Install it from python.org (tick "Add to PATH").' }

function Step($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }

# Switches go in a hashtable: splatting an array would pass '-Vendors' as plain text.
function Run-Export([hashtable]$ExportArgs) {
    & (Join-Path $Tools 'Export-ForeverDB.ps1') @ExportArgs
    if (-not $?) { throw "Export-ForeverDB.ps1 $($ExportArgs.Keys -join ' ') failed." }
}

function Run-Py([string]$Script) {
    $exe = $Py[0]
    $pre = @($Py | Select-Object -Skip 1)
    & $exe @pre (Join-Path $Tools $Script) $AddonPath
    if ($LASTEXITCODE -ne 0) { throw "$Script failed (exit code $LASTEXITCODE)." }
}

$setKeyHere = $false
try {
    if (-not $SkipExport) {
        if (-not $env:FOREVERDB_KEY) {
            $secure = Read-Host -Prompt 'ForeverDB API key (input hidden)' -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
            try { $env:FOREVERDB_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
            $setKeyHere = $true
        }
        Step 'Exporting professions and gathering lists'
        Run-Export @{}
        Step 'Exporting vendors'
        Run-Export @{ Vendors = $true }
        if ($Creatures) {
            Step 'Exporting creatures (long; resumable)'
            Run-Export @{ Creatures = $true }
        }
    }

    Step 'Building Overlay.lua';    Run-Py 'build_overlay.py'
    Step 'Building FarmData.lua';   Run-Py 'build_farm.py'
    Step 'Building VendorData.lua'; Run-Py 'build_vendors.py'

    Write-Host ''
    Write-Host 'Done. Type /reload in game.' -ForegroundColor Green
    if (-not $SkipExport) {
        Write-Host 'Reminder: the files in ..\export carry your key''s ID; don''t share that folder.' -ForegroundColor Yellow
    }
}
finally {
    if ($setKeyHere) { Remove-Item Env:\FOREVERDB_KEY -ErrorAction SilentlyContinue }
}
