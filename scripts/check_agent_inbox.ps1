<#
.SYNOPSIS
  Read-only per-chat Google Drive inbox checker for Numista_HQ ORDERS_AND_CARDS.
  Strictly Windows PowerShell 5.1 compatible. Single Drive API call by default.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$FolderId,

  [Parameter(Mandatory = $true)]
  [string]$ChatId,

  [string]$SinceUtc = "",

  [string]$OutJson = "",

  [switch]$VerifyAckBodies,

  [string]$MockJsonPath = "",

  [string]$MockRetrySequence = "",

  [string]$BackoffSchedule = "20,40"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Validate inputs fail-closed
$trimmedFolder = $FolderId.Trim()
if ($trimmedFolder -notmatch '^[A-Za-z0-9_-]{10,}$') {
  [Console]::Error.WriteLine("ABORT(2): Invalid -FolderId '$FolderId'. Expected Drive ID matching ^[A-Za-z0-9_-]{10,}$.")
  exit 2
}

$normChatId = $ChatId.Trim().ToLowerInvariant()
if ($normChatId -notmatch '^[0-9a-f]{8}$') {
  [Console]::Error.WriteLine("ABORT(2): Invalid -ChatId '$ChatId'. Expected 8 lowercase hex characters (^[0-9a-f]{8}$).")
  exit 2
}

$hasSinceUtc = $false
$sinceDto = [DateTimeOffset]::MinValue
if (-not [string]::IsNullOrWhiteSpace($SinceUtc)) {
  $parsedDto = [DateTimeOffset]::MinValue
  if (-not [DateTimeOffset]::TryParse(
        $SinceUtc.Trim(),
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::AssumeUniversal,
        [ref]$parsedDto)) {
    [Console]::Error.WriteLine("ABORT(2): Invalid -SinceUtc '$SinceUtc'. Expected ISO-8601 UTC timestamp.")
    exit 2
  }
  $sinceDto = $parsedDto.ToUniversalTime()
  $hasSinceUtc = $true
}

function Invoke-DriveListOnce {
  param(
    [string]$TargetFolderId,
    [string]$MockFile,
    [string]$SimOutcome
  )

  if (-not [string]::IsNullOrWhiteSpace($SimOutcome)) {
    if ($SimOutcome -eq '403') {
      return @{
        ExitCode = 1
        Output = 'googleapi: Error 403: Rate Limit Exceeded, RATE_LIMIT_EXCEEDED'
      }
    }
    if ($SimOutcome -eq 'ok' -and -not [string]::IsNullOrWhiteSpace($MockFile)) {
      $txt = [System.IO.File]::ReadAllText($MockFile, [System.Text.Encoding]::UTF8)
      return @{
        ExitCode = 0
        Output = $txt
      }
    }
    return @{
      ExitCode = 1
      Output = "Mock outcome error: $SimOutcome"
    }
  }

  if (-not [string]::IsNullOrWhiteSpace($MockFile)) {
    $txt = [System.IO.File]::ReadAllText($MockFile, [System.Text.Encoding]::UTF8)
    return @{
      ExitCode = 0
      Output = $txt
    }
  }

  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $combined = & gdrive readonly ls $TargetFolderId --max 0 --json 2>&1 | Out-String
    $ec = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prevPref
  }
  return @{
    ExitCode = $ec
    Output = $combined
  }
}

$backoffValues = @()
if (-not [string]::IsNullOrWhiteSpace($BackoffSchedule)) {
  foreach ($part in $BackoffSchedule.Split(',')) {
    $trimmedPart = $part.Trim()
    if ($trimmedPart -ne '') {
      $val = 0
      if (-not [int]::TryParse($trimmedPart, [ref]$val) -or $val -lt 0) {
        [Console]::Error.WriteLine("ABORT(2): Invalid backoff seconds value '$trimmedPart'.")
        exit 2
      }
      $backoffValues += $val
    }
  }
}

$retryTokens = @()
if (-not [string]::IsNullOrWhiteSpace($MockRetrySequence)) {
  $retryTokens = @($MockRetrySequence.Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -ne '' })
}

$maxRetries = $backoffValues.Count
$attempt = 0
$retriesUsed = 0
$apiCalls = 0
$rawJsonText = $null

while ($true) {
  $simToken = ""
  if ($retryTokens.Count -gt 0) {
    if ($attempt -lt $retryTokens.Count) {
      $simToken = $retryTokens[$attempt]
    } else {
      $simToken = $retryTokens[$retryTokens.Count - 1]
    }
  }

  $res = Invoke-DriveListOnce -TargetFolderId $trimmedFolder -MockFile $MockJsonPath -SimOutcome $simToken
  $apiCalls++
  $outStr = $res.Output

  $isRateLimit = ($outStr -match 'RATE_LIMIT_EXCEEDED') -or
                 ($outStr -match 'googleapi:\s*Error\s*403') -or
                 (($res.ExitCode -ne 0) -and ($outStr -match '\b403\b'))

  if (-not $isRateLimit -and $res.ExitCode -eq 0) {
    $rawJsonText = $outStr
    break
  }

  if ($isRateLimit -and $retriesUsed -lt $maxRetries) {
    $delaySec = $backoffValues[$retriesUsed]
    if ($delaySec -gt 0) {
      Start-Sleep -Seconds $delaySec
    }
    $retriesUsed++
    $attempt++
    continue
  }

  if ($isRateLimit) {
    [Console]::Error.WriteLine("ABORT(3): Drive HTTP 403 / RATE_LIMIT_EXCEEDED persisted after $retriesUsed retries.")
    exit 3
  }

  [Console]::Error.WriteLine("ABORT(3): gdrive readonly ls failed (exit $($res.ExitCode)): $outStr")
  exit 3
}

$rawFiles = @()
if (-not [string]::IsNullOrWhiteSpace($rawJsonText)) {
  $parsed = $rawJsonText | ConvertFrom-Json
  if ($null -ne $parsed) {
    $hasFilesProp = $null -ne $parsed.PSObject.Properties['files']
    if ($hasFilesProp) {
      if ($null -ne $parsed.files) {
        $rawFiles = @($parsed.files)
      }
    } else {
      $rawFiles = @($parsed)
    }
  }
}

$toRegex = [regex]'^(?i)TO_([0-9a-f]{8})_(.+?)(?:_(\d{8})(?:_(\d{4})ET)?)?\.md$'
$ackRegex = [regex]'^(?i)ACK_([0-9a-f]{8})_(.+?)(?:_(\d{8})(?:_(\d{4})ET)?)?\.md$'
$cardRegex = [regex]'^(?i)(AUTH|DEPLOY)_.*\.md$'

$ackList = @()
foreach ($f in $rawFiles) {
  if ($null -eq $f -or [string]::IsNullOrWhiteSpace([string]$f.name)) { continue }
  $fname = [string]$f.name
  $mAck = $ackRegex.Match($fname)
  if ($mAck.Success -and ($mAck.Groups[1].Value.ToLowerInvariant() -eq $normChatId)) {
    $ackMod = [DateTimeOffset]::MinValue
    [void][DateTimeOffset]::TryParse(
      [string]$f.modifiedTime,
      [System.Globalization.CultureInfo]::InvariantCulture,
      [System.Globalization.DateTimeStyles]::AssumeUniversal,
      [ref]$ackMod
    )
    $ackList += [PSCustomObject]@{
      id = [string]$f.id
      name = $fname
      topic = $mAck.Groups[2].Value.ToLowerInvariant()
      modifiedTime = [string]$f.modifiedTime
      modDto = $ackMod.ToUniversalTime()
      mimeType = [string]$f.mimeType
    }
  }
}

$matchedItems = @()
foreach ($f in $rawFiles) {
  if ($null -eq $f -or [string]::IsNullOrWhiteSpace([string]$f.name)) { continue }
  $fname = [string]$f.name
  $fid = [string]$f.id
  $fmodStr = [string]$f.modifiedTime
  $fmodDto = [DateTimeOffset]::MinValue
  $parsedTimeOk = [DateTimeOffset]::TryParse(
    $fmodStr,
    [System.Globalization.CultureInfo]::InvariantCulture,
    [System.Globalization.DateTimeStyles]::AssumeUniversal,
    [ref]$fmodDto
  )
  if ($parsedTimeOk) {
    $fmodDto = $fmodDto.ToUniversalTime()
  }

  if ($hasSinceUtc -and $parsedTimeOk -and ($fmodDto -lt $sinceDto)) {
    continue
  }

  $mTo = $toRegex.Match($fname)
  if ($mTo.Success -and ($mTo.Groups[1].Value.ToLowerInvariant() -eq $normChatId)) {
    $topic = $mTo.Groups[2].Value.ToLowerInvariant()
    $id8 = ""
    if ($fid.Length -ge 8) {
      $id8 = $fid.Substring(0, 8).ToLowerInvariant()
    }

    $matchedAck = $null
    foreach ($ack in $ackList) {
      if ($ack.modDto -lt $fmodDto) { continue }
      $idMatch = ($id8 -ne "") -and ($ack.name.ToLowerInvariant().Contains($id8))
      $topicMatch = ($ack.topic -eq $topic)
      if ($idMatch -or $topicMatch) {
        if ($null -eq $matchedAck -or $ack.modDto -lt $matchedAck.modDto) {
          $matchedAck = $ack
        }
      }
    }

    if ($VerifyAckBodies.IsPresent -and $null -eq $matchedAck -and $ackList.Count -gt 0 -and [string]::IsNullOrWhiteSpace($MockJsonPath)) {
      foreach ($ack in $ackList) {
        if ($ack.modDto -lt $fmodDto) { continue }
        Start-Sleep -Seconds 8
        $tmpPath = [System.IO.Path]::GetTempFileName()
        try {
          if ($ack.mimeType -eq 'application/vnd.google-apps.document') {
            & gdrive readonly export $ack.id $tmpPath --format txt 2>&1 | Out-Null
          } else {
            & gdrive readonly download $ack.id --out $tmpPath 2>&1 | Out-Null
          }
          $apiCalls++
          if (Test-Path $tmpPath) {
            $bodyText = [System.IO.File]::ReadAllText($tmpPath, [System.Text.Encoding]::UTF8)
            if ($bodyText -match [regex]::Escape($fid)) {
              $matchedAck = $ack
              break
            }
          }
        } finally {
          if (Test-Path $tmpPath) { Remove-Item -Force $tmpPath -ErrorAction SilentlyContinue }
        }
      }
    }

    $hasAckBool = ($null -ne $matchedAck)
    $ackIdStr = ""
    if ($hasAckBool) { $ackIdStr = $matchedAck.id }

    $matchedItems += [PSCustomObject]@{
      id = $fid
      name = $fname
      modifiedTime = $fmodStr
      kind = 'TO_ORDER'
      topic = $topic
      hasAck = $hasAckBool
      matchedAckId = $ackIdStr
    }
    continue
  }

  $mCard = $cardRegex.Match($fname)
  if ($mCard.Success -and $fname.ToLowerInvariant().Contains($normChatId)) {
    $matchedItems += [PSCustomObject]@{
      id = $fid
      name = $fname
      modifiedTime = $fmodStr
      kind = 'AUTH_OR_DEPLOY_CARD'
      topic = ""
      hasAck = $null
      matchedAckId = ""
    }
  }
}

$pendingToCount = @($matchedItems | Where-Object { $_.kind -eq 'TO_ORDER' -and $_.hasAck -eq $false }).Count

$resultObj = [PSCustomObject]@{
  folderId = $trimmedFolder
  chatId = $normChatId
  sinceUtc = $SinceUtc.Trim()
  apiCalls = $apiCalls
  retriesUsed = $retriesUsed
  totalFolderFiles = $rawFiles.Count
  matchedCount = $matchedItems.Count
  pendingCount = $pendingToCount
  items = @($matchedItems)
}

$jsonOutput = $resultObj | ConvertTo-Json -Depth 6
if (-not [string]::IsNullOrWhiteSpace($OutJson)) {
  $outDir = Split-Path -Parent $OutJson
  if (-not [string]::IsNullOrWhiteSpace($outDir) -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
  }
  [System.IO.File]::WriteAllText($OutJson, $jsonOutput + "`n", (New-Object System.Text.UTF8Encoding($false)))
}

Write-Output ("INBOX_SUMMARY chatId={0} folderId={1} totalFiles={2} matched={3} pendingTO={4} apiCalls={5} retries={6}" -f $normChatId, $trimmedFolder, $rawFiles.Count, $matchedItems.Count, $pendingToCount, $apiCalls, $retriesUsed)
if ($matchedItems.Count -gt 0) {
  $matchedItems | Select-Object id, name, modifiedTime, kind, hasAck | Format-Table -AutoSize | Out-String | Write-Output
}
Write-Output "---JSON---"
Write-Output $jsonOutput
exit 0
