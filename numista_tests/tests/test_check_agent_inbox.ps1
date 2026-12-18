<#
.SYNOPSIS
  Offline verification suite for scripts/check_agent_inbox.ps1 (KMA1 b1912742 + GEM M1-M5).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$targetScript = Join-Path $repoRoot 'scripts\check_agent_inbox.ps1'

if (-not (Test-Path $targetScript)) {
  throw "Missing target script: $targetScript"
}

$failures = 0
function Assert-True {
  param([bool]$Condition, [string]$Message)
  if ($Condition) {
    Write-Output "PASS: $Message"
  } else {
    Write-Output "FAIL: $Message"
    $script:failures++
  }
}

# 1. PowerShell AST parse & PS 5.1 compatibility check
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($targetScript, [ref]$tokens, [ref]$parseErrors)
Assert-True ($parseErrors.Count -eq 0) "AST parse produces 0 syntax errors (found $($parseErrors.Count))"

$ps7Ops = @($tokens | Where-Object { $_.Text -eq '??' -or $_.Text -eq '??=' -or $_.Text -eq '?:' })
Assert-True ($ps7Ops.Count -eq 0) "PS 5.1 compatibility: 0 PS7-only null-coalescing/ternary tokens"

# 2. Static forbidden-string scan (both raw file AND AST comment-stripped tokens)
$rawText = [System.IO.File]::ReadAllText($targetScript, [System.Text.Encoding]::UTF8)
$nonCommentText = (($tokens | Where-Object { $_.Kind -ne 'Comment' } | ForEach-Object { $_.Text }) -join ' ')
$forbidden = @(
  ('gdrive ' + 'upload'),
  ('gdrive ' + 'mutate'),
  '00_STATUS_BOARD',
  '01_DECISION_LOG',
  '02_REVIEW_QUEUE',
  '00_MISSION_CONTROL',
  'ag_doorbell_key'
)
foreach ($needle in $forbidden) {
  Assert-True (-not $rawText.Contains($needle)) "Raw source excludes forbidden literal '$needle'"
  Assert-True (-not $nonCommentText.Contains($needle)) "AST non-comment tokens exclude forbidden literal '$needle'"
}

# Prepare mock fixture JSON
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("kma1_test_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
  $mockFile = Join-Path $tmpDir 'mock_drive_ls.json'
  $mockItems = @(
    @{
      id = '1111aaaa_other_chat'
      name = 'TO_0e82e052_SOMETHING_20261218_0900ET.md'
      modifiedTime = '2026-12-18T14:00:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '2222bbbb_acked_to'
      name = 'TO_13be9389_WAVE1_20261218_0905ET.md'
      modifiedTime = '2026-12-18T14:05:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '2222cccc_ack_for_wave1'
      name = 'ACK_13be9389_WAVE1_20261218_0912ET.md'
      modifiedTime = '2026-12-18T14:12:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '3333dddd_older_ack'
      name = 'ACK_13be9389_WAVE2_20261218_0800ET.md'
      modifiedTime = '2026-12-18T13:00:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '3333eeee_newer_to'
      name = 'TO_13be9389_WAVE2_20261218_1000ET.md'
      modifiedTime = '2026-12-18T15:00:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '4444ffff_auth_card'
      name = 'AUTH_BUILD_13be9389_KMA_20261218.md'
      modifiedTime = '2026-12-18T14:30:00.000Z'
      mimeType = 'text/markdown'
    },
    @{
      id = '5555gggg_other_card'
      name = 'DEPLOY_CARD_0e82e052_20261218.md'
      modifiedTime = '2026-12-18T14:40:00.000Z'
      mimeType = 'text/markdown'
    }
  )
  [System.IO.File]::WriteAllText($mockFile, ($mockItems | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))

  # 3. Fail-closed invalid ChatId / FolderId tests
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId '12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw' -ChatId 'bad!' -MockJsonPath $mockFile 2>&1 | Out-Null
  $badChatExit = $LASTEXITCODE
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId 'short' -ChatId '13be9389' -MockJsonPath $mockFile 2>&1 | Out-Null
  $badFolderExit = $LASTEXITCODE
  $ErrorActionPreference = $prevPref
  Assert-True ($badChatExit -eq 2) "Invalid -ChatId exits fail-closed with code 2 (got $badChatExit)"
  Assert-True ($badFolderExit -eq 2) "Invalid -FolderId exits fail-closed with code 2 (got $badFolderExit)"

  # 4. Misroute isolation + uppercase normalization + deterministic ACK pairing
  $outJson1 = Join-Path $tmpDir 'out1.json'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId '12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw' -ChatId '13BE9389' -MockJsonPath $mockFile -OutJson $outJson1 | Out-Null
  $ec1 = $LASTEXITCODE
  Assert-True ($ec1 -eq 0) "Mock inbox run with uppercase ChatId exits 0 (got $ec1)"
  $res1 = Get-Content -Raw $outJson1 | ConvertFrom-Json
  Assert-True ($res1.chatId -eq '13be9389') "ChatId normalized to lowercase '13be9389'"
  Assert-True ($res1.apiCalls -eq 1) "Single API call count verified (got $($res1.apiCalls))"
  Assert-True (-not (@($res1.items | Where-Object { $_.id -eq '1111aaaa_other_chat' }).Count -gt 0)) "Misroute isolation: TO_0e82e052_* excluded"
  Assert-True (-not (@($res1.items | Where-Object { $_.id -eq '5555gggg_other_card' }).Count -gt 0)) "Filename isolation: DEPLOY_CARD_0e82e052_* excluded"

  $wave1Item = @($res1.items | Where-Object { $_.id -eq '2222bbbb_acked_to' })[0]
  $wave2Item = @($res1.items | Where-Object { $_.id -eq '3333eeee_newer_to' })[0]
  $authItem = @($res1.items | Where-Object { $_.id -eq '4444ffff_auth_card' })[0]
  Assert-True ($null -ne $wave1Item -and $wave1Item.hasAck -eq $true) "Older TO + newer ACK same topic => hasAck=true"
  Assert-True ($null -ne $wave2Item -and $wave2Item.hasAck -eq $false) "Newer TO after older ACK same topic => hasAck=false (not falsely suppressed)"
  Assert-True ($null -ne $authItem -and $authItem.kind -eq 'AUTH_OR_DEPLOY_CARD') "AUTH_*<ChatId>* filename match detected"
  Assert-True ($res1.pendingCount -eq 1) "Pending count equals 1 (got $($res1.pendingCount))"

  # 5. -SinceUtc cutoff filter
  $outJson2 = Join-Path $tmpDir 'out2.json'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId '12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw' -ChatId '13be9389' -SinceUtc '2026-12-18T14:20:00Z' -MockJsonPath $mockFile -OutJson $outJson2 | Out-Null
  $res2 = Get-Content -Raw $outJson2 | ConvertFrom-Json
  Assert-True ($res2.matchedCount -eq 2) "-SinceUtc filter keeps only 2 items >= 14:20Z (got $($res2.matchedCount))"

  # 6. 403 RATE_LIMIT_EXCEEDED retry & cap verification
  $outJsonRetry = Join-Path $tmpDir 'out_retry.json'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId '12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw' -ChatId '13be9389' -MockJsonPath $mockFile -MockRetrySequence '403,403,ok' -BackoffSchedule '0,0' -OutJson $outJsonRetry | Out-Null
  $retryPassEc = $LASTEXITCODE
  $resRetry = Get-Content -Raw $outJsonRetry | ConvertFrom-Json
  Assert-True ($retryPassEc -eq 0 -and $resRetry.retriesUsed -eq 2) "403,403,ok recovers on 2nd retry and exits 0 (ec=$retryPassEc retries=$($resRetry.retriesUsed))"

  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  & powershell -NoProfile -ExecutionPolicy Bypass -File $targetScript -FolderId '12e1cvefge2-chi0vzC0CL3rJ9zLm65Rw' -ChatId '13be9389' -MockJsonPath $mockFile -MockRetrySequence '403,403,403' -BackoffSchedule '0,0' 2>&1 | Out-Null
  $retryExhaustEc = $LASTEXITCODE
  $ErrorActionPreference = $prevPref
  Assert-True ($retryExhaustEc -eq 3) "403,403,403 caps at 2 retries and exits 3 (got $retryExhaustEc)"
} finally {
  Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
}

if ($failures -gt 0) {
  Write-Output "SUITE RESULT: FAILED ($failures failures)"
  exit 1
}
Write-Output "SUITE RESULT: ALL TESTS PASSED"
exit 0
