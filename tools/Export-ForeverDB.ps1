<#
.SYNOPSIS
  Exports profession recipe data from the ForeverDB API for GoldForge.

.DESCRIPTION
  Calls https://api.foreverdb.net/api/v1/professions/{slug} for each profession,
  following pagination, and saves every page as raw JSON in ..\export\.
  GoldForge's build step turns those files into Overlay.lua.

  The API key is never stored. It is read from $env:FOREVERDB_KEY if set,
  otherwise prompted for (hidden input) and kept only in memory for this run.

.PARAMETER Professions
  ForeverDB profession slugs. Default: all 12.
  Valid: alchemy, blacksmithing, enchanting, engineering, leatherworking, tailoring,
         herbalism, mining, skinning, cooking, first-aid, fishing

.PARAMETER Gathering
  ForeverDB gathering slugs (what each gathering profession yields).
  Default: herbalism, fishing. Valid: herbalism, mining, skinning, fishing

.PARAMETER GatheringOnly
  Export only the gathering lists (-Gathering, default herbalism, fishing, mining,
  skinning). Nothing else is fetched or deleted.

.PARAMETER Creatures
  Export mob drop tables instead of professions: the creature list, then one
  detail file per farmable creature (export\creatures\<id>.json). Resumable:
  creatures already saved are skipped, so just run it again to continue.

.PARAMETER Vendors
  Export NPC vendors and what they sell (for GoldForge's Flips tab): the vendor
  list with full stock. If the list doesn't include stock, each vendor's detail
  is fetched instead (export\vendors\<id>.json, resumable like -Creatures).

.PARAMETER CountOnly
  With -Creatures: fetch only the creature list and report how many detail
  calls a full run would need. Fetches no details.

.PARAMETER MinDrops
  With -Creatures: skip mobs with fewer possible drops than this (default 4);
  those are named NPCs and quest givers, not farm targets.

.PARAMETER MaxRequests
  Stop after this many API calls in this run (default 3000). Calls are also
  spaced ~1.1 s apart (under the 60/minute limit).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1 -Professions alchemy,cooking
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1 -Creatures -CountOnly
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1 -Creatures -MaxRequests 2000
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1 -Vendors
  powershell -ExecutionPolicy Bypass -File .\Export-ForeverDB.ps1 -GatheringOnly
#>
[CmdletBinding()]
param(
    [string[]]$Professions = @('alchemy','blacksmithing','enchanting','engineering','leatherworking','tailoring',
                               'herbalism','mining','skinning','cooking','first-aid','fishing'),
    [string[]]$Gathering = @('herbalism','fishing','mining','skinning'),
    [switch]$GatheringOnly,
    [switch]$Creatures,
    [switch]$Vendors,
    [switch]$CountOnly,
    [int]$MaxRequests = 3000,
    [int]$MinLevel = 1,
    [int]$MaxLevel = 60,
    [int]$MinDrops = 4
)

$ErrorActionPreference = 'Stop'
$BaseUrl   = 'https://api.foreverdb.net/api/v1'
$UserAgent = 'GoldForge-Export/0.1 (personal WoW addon data export)'
$PageSize  = 100
$OutDir    = Join-Path (Split-Path -Parent $PSScriptRoot) 'export'

# --- key: env var or hidden prompt, memory only -------------------------------
$Key = $env:FOREVERDB_KEY
if ([string]::IsNullOrWhiteSpace($Key)) {
    $secure = Read-Host -Prompt 'ForeverDB API key (input hidden)' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $Key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}
if ([string]::IsNullOrWhiteSpace($Key)) { throw 'No API key given.' }

$Headers = @{ 'X-API-Key' = $Key; 'Accept' = 'application/json' }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$script:RequestCount = 0
$script:LastCall = [DateTime]::MinValue
$MinGapMs = 1100   # ~55 calls/minute
$BudgetMsg = 'GOLDFORGE_BUDGET_EXHAUSTED'

function Invoke-Fdb {
    param([string]$Path)
    $uri = "$BaseUrl$Path"
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        if ($script:RequestCount -ge $MaxRequests) {
            throw $BudgetMsg
        }
        $gap = ((Get-Date) - $script:LastCall).TotalMilliseconds
        if ($gap -lt $MinGapMs) { Start-Sleep -Milliseconds ([int]($MinGapMs - $gap)) }
        $script:LastCall = Get-Date
        try {
            $script:RequestCount++
            $resp = Invoke-WebRequest -Uri $uri -Headers $Headers -UserAgent $UserAgent -UseBasicParsing
            return $resp.Content
        }
        catch {
            $err = $_   # inside the switch below, $_ is the status code, not the error
            $status = $null
            if ($err.Exception.Response) { $status = [int]$err.Exception.Response.StatusCode }
            switch ($status) {
                401 { throw "401 Unauthorized: the API key was rejected." }
                402 { throw "402 Payment Required: the key's account has no active subscription." }
                403 { throw "403 Forbidden for $uri (check the key, or the User-Agent was blocked)." }
                429 {
                    $wait = 30
                    try {
                        $ra = $err.Exception.Response.Headers['Retry-After']
                        if ($ra) { [int]::TryParse([string]$ra, [ref]$wait) | Out-Null }
                    } catch { }
                    Write-Host "  rate limited, waiting $wait s..."
                    Start-Sleep -Seconds $wait
                }
                default {
                    if ($attempt -ge 4) { throw $err }
                    Write-Host "  request failed ($status), retrying..."
                    Start-Sleep -Seconds (2 * $attempt)
                }
            }
        }
    }
    throw "Giving up on $uri"
}

# --- meta (records the game build the data comes from) ------------------------
$metaRaw = Invoke-Fdb '/meta'
Set-Content -Path (Join-Path $OutDir 'meta.json') -Value $metaRaw -Encoding UTF8
Write-Host "Saved meta.json"

# --- fetch every page of an endpoint by following meta.next --------------------
function Save-AllPages {
    param([string]$FirstPath, [string]$FilePrefix)
    $path = $FirstPath
    $page = 1
    while ($path) {
        $raw  = Invoke-Fdb $path
        $json = $raw | ConvertFrom-Json
        $file = Join-Path $OutDir ("{0}-page{1}.json" -f $FilePrefix, $page)
        Set-Content -Path $file -Value $raw -Encoding UTF8
        $total = $null
        if ($json.meta -and $json.meta.total) { $total = $json.meta.total }
        Write-Host ("Saved {0}{1}" -f (Split-Path -Leaf $file), $(if ($total) { "  (total $total)" } else { "" }))

        $path = $null
        if ($json.meta -and $json.meta.next) {
            $path = [string]$json.meta.next
            if ($path.StartsWith('/api/v1')) { $path = $path.Substring(7) }
        }
        $page++
        if ($page -gt 50) { Write-Host 'Stopping at 50 pages as a safety limit.'; break }
    }
}

if (-not $Creatures -and -not $Vendors) {
# clear old page files so removed pages don't linger (never the creature or vendor exports)
$keep = { $_.Name -notlike 'creatures-*' -and $_.Name -notlike 'vendors-*' }
if ($GatheringOnly) { $keep = { $_.Name -like 'gathering-*' } }
Get-ChildItem -Path $OutDir -Filter '*-page*.json' -ErrorAction SilentlyContinue |
    Where-Object $keep | Remove-Item -Force

if ($GatheringOnly) { $Professions = @() }
foreach ($slug in $Professions) {
    $slug = $slug.Trim().ToLower()
    Save-AllPages -FirstPath "/professions/$slug`?limit=$PageSize" -FilePrefix $slug
}
foreach ($slug in $Gathering) {
    $slug = $slug.Trim().ToLower()
    Save-AllPages -FirstPath "/gathering/$slug" -FilePrefix "gathering-$slug"
}
}

# --- creatures ---------------------------------------------------------------
function Get-Prop($obj, [string[]]$names) {
    foreach ($n in $names) {
        $p = $obj.PSObject.Properties[$n]
        if ($p -and $null -ne $p.Value) { return $p.Value }
    }
    return $null
}

# Rares, rare elites and bosses are kept: GoldForge labels them and shows their
# value per kill as one-spawn mobs. Other dungeon mobs are skipped.
function Test-Special($c) {
    foreach ($flag in 'boss','isBoss','worldBoss','rare','isRare','rareElite') {
        if ((Get-Prop $c @($flag)) -eq $true) { return $true }
    }
    return $false
}

# Returns $null if farmable, else the reason it's skipped.
function Get-SkipReason($c) {
    $special = Test-Special $c
    if (-not $special -and (Get-Prop $c @('instanceMapId'))) { return 'dungeon' }
    $locs = Get-Prop $c @('locations')
    # Mobs with no known spawn location are kept: GoldForge shows them in tooltips and search.
    $drops = Get-Prop $c @('dropCount')
    if ($null -ne $drops -and [int]$drops -lt $MinDrops) { return 'few-drops' }

    $lo = Get-Prop $c @('minLevel','levelMin')
    $hi = Get-Prop $c @('maxLevel','levelMax','level')
    $lv = Get-Prop $c @('levels')
    if ($lv) {
        if ($lv -is [System.Array] -and $lv.Count -gt 0) { $lo = $lv[0]; $hi = $lv[-1] }
        else {
            $lo = Get-Prop $lv @('min','minLevel'); $hi = Get-Prop $lv @('max','maxLevel')
        }
    }
    if ($null -eq $hi) { $hi = $lo }
    if ($null -ne $hi -and $hi -is [ValueType]) {
        if ([int]$hi -lt $MinLevel -or [int]$hi -gt $MaxLevel) { return "level $hi" }
    }
    return $null
}

if ($Creatures) {
    $CreatureDir = Join-Path $OutDir 'creatures'
    New-Item -ItemType Directory -Force -Path $CreatureDir | Out-Null
    $listFile = Join-Path $OutDir 'creatures-list.json'

    try {
        # 1. the list (re-fetched each run unless it's under a day old)
        $all = $null
        if ((Test-Path $listFile) -and ((Get-Date) - (Get-Item $listFile).LastWriteTime).TotalHours -lt 24) {
            $all = Get-Content $listFile -Raw -Encoding UTF8 | ConvertFrom-Json
            Write-Host "Using creature list from today ($(@($all).Count) creatures)."
        } else {
            $items = New-Object System.Collections.ArrayList
            $path = "/creatures?limit=$PageSize"
            $first = $true
            while ($path) {
                $raw  = Invoke-Fdb $path
                $json = $raw | ConvertFrom-Json
                if ($first) {
                    Set-Content -Path (Join-Path $OutDir 'creatures-list-sample.json') -Value $raw -Encoding UTF8
                    $first = $false
                }
                foreach ($c in @($json.data)) { [void]$items.Add($c) }
                Write-Host ("  list: {0} creatures{1}" -f $items.Count,
                    $(if ($json.meta.total) { " of $($json.meta.total)" } else { "" }))
                $path = $null
                if ($json.meta -and $json.meta.next) {
                    $path = [string]$json.meta.next
                    if ($path.StartsWith('/api/v1')) { $path = $path.Substring(7) }
                }
            }
            $all = $items.ToArray()
            ($all | ConvertTo-Json -Depth 20 -Compress) | Set-Content -Path $listFile -Encoding UTF8
        }

        # 2. filter
        $want = New-Object System.Collections.ArrayList
        $reasons = @{}
        foreach ($c in @($all)) {
            $r = Get-SkipReason $c
            if ($r) { $k = ($r -split ' ')[0]; $reasons[$k] = 1 + [int]$reasons[$k] }
            else { [void]$want.Add($c) }
        }
        $todo = @($want | Where-Object { -not (Test-Path (Join-Path $CreatureDir "$($_.id).json")) })

        Write-Host ""
        Write-Host "Creatures listed:     $(@($all).Count)"
        foreach ($k in $reasons.Keys) { Write-Host ("  skipped ({0}): {1}" -f $k, $reasons[$k]) }
        Write-Host "Farmable (level $MinLevel-$MaxLevel): $($want.Count)"
        Write-Host "Already downloaded:   $($want.Count - $todo.Count)"
        Write-Host "Detail calls needed:  $($todo.Count)"

        # 3. details
        if (-not $CountOnly) {
            $done = 0
            foreach ($c in $todo) {
                $raw = Invoke-Fdb "/creatures/$($c.id)"
                Set-Content -Path (Join-Path $CreatureDir "$($c.id).json") -Value $raw -Encoding UTF8
                $done++
                if ($done % 50 -eq 0) { Write-Host "  details: $done / $($todo.Count)" }
            }
            Write-Host "  details: $done / $($todo.Count) - complete."
        }
    }
    catch {
        if ("$($_.Exception.Message)" -ne $BudgetMsg) { throw }
        Write-Host ""
        Write-Host "Stopped at the -MaxRequests limit ($MaxRequests). Run the same command again later to continue;"
        Write-Host "creatures already saved are skipped."
    }
}

# --- vendors -------------------------------------------------------------------
function Test-HasStock($v) {
    foreach ($n in 'stock','items','sells','stockLists') {
        $p = $v.PSObject.Properties[$n]
        if ($p -and $null -ne $p.Value) { return $true }
    }
    return $false
}

if ($Vendors) {
    try {
        Get-ChildItem -Path $OutDir -Filter 'vendors-page*.json' -ErrorAction SilentlyContinue | Remove-Item -Force
        $all = New-Object System.Collections.ArrayList
        $path = "/vendors?full=true&limit=$PageSize"
        $page = 1
        while ($path) {
            $raw  = Invoke-Fdb $path
            $json = $raw | ConvertFrom-Json
            Set-Content -Path (Join-Path $OutDir ("vendors-page{0}.json" -f $page)) -Value $raw -Encoding UTF8
            foreach ($v in @($json.data)) { [void]$all.Add($v) }
            Write-Host ("  vendors: {0}{1}" -f $all.Count, $(if ($json.meta.total) { " of $($json.meta.total)" } else { "" }))
            $path = $null
            if ($json.meta -and $json.meta.next) {
                $path = [string]$json.meta.next
                if ($path.StartsWith('/api/v1')) { $path = $path.Substring(7) }
            }
            $page++
            if ($page -gt 50) { break }
        }

        if ($all.Count -gt 0 -and -not (Test-HasStock $all[0])) {
            Write-Host "The vendor list has no stock in it; fetching each vendor's detail."
            $VendorDir = Join-Path $OutDir 'vendors'
            New-Item -ItemType Directory -Force -Path $VendorDir | Out-Null
            $todo = @($all | Where-Object { -not (Test-Path (Join-Path $VendorDir "$($_.id).json")) })
            Write-Host "Vendor detail calls needed: $($todo.Count)"
            if (-not $CountOnly) {
                $done = 0
                foreach ($v in $todo) {
                    $raw = Invoke-Fdb "/vendors/$($v.id)"
                    Set-Content -Path (Join-Path $VendorDir "$($v.id).json") -Value $raw -Encoding UTF8
                    $done++
                    if ($done % 50 -eq 0) { Write-Host "  details: $done / $($todo.Count)" }
                }
                Write-Host "  details: $done / $($todo.Count) - complete."
            }
        } else {
            Write-Host "Vendor list includes stock: no detail calls needed."
        }
    }
    catch {
        if ("$($_.Exception.Message)" -ne $BudgetMsg) { throw }
        Write-Host ""
        Write-Host "Stopped at the -MaxRequests limit ($MaxRequests). Run the same command again to continue."
    }
}

$Key = $null
$Headers = $null
Write-Host ""
Write-Host "Done: $($script:RequestCount) API requests. Files are in $OutDir"
