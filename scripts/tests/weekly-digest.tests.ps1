#Requires -Version 7
<#
.SYNOPSIS
Tests the decisions in scripts/weekly-digest.ps1 without calling GitHub.

.DESCRIPTION
Loads the script's functions from its syntax tree (so nothing in it runs) and
checks what the digest says about a week, given pull requests shaped like
GitHub's GraphQL answer. Each check prints PASS or throws with FAIL.

.EXAMPLE
pwsh ./scripts/tests/weekly-digest.tests.ps1
#>
$ErrorActionPreference = "Stop"

$root = Resolve-Path (Join-Path $PSScriptRoot "../..")
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "scripts/weekly-digest.ps1"), [ref]$null, [ref]$errors)
if ($errors) { throw "FAIL parse errors: $($errors -join '; ')" }
$functions = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($f in $functions) { . ([scriptblock]::Create($f.Extent.Text)) }
Write-Host "PASS parses, $($functions.Count) functions"

function Expect($actual, $wanted, [string]$what) {
    if ((ConvertTo-Json @($actual) -Compress) -ne (ConvertTo-Json @($wanted) -Compress)) { throw "FAIL ${what}: got $(ConvertTo-Json @($actual) -Compress), wanted $(ConvertTo-Json @($wanted) -Compress)" }
}

# --- The reviewer's rounds ------------------------------------------------------------

$sentBackThenPass = "**Factory review · round 1 · changes needed** · abc", "**Factory review · round 2 · pass** · def", "Fixed in def"
$r = Get-ReviewRounds $sentBackThenPass
Expect @($r.Rounds, $r.SentBack, $r.Final) @(2, $true, "pass") "sent back, then passed"
$r = Get-ReviewRounds @("**Factory review · round 1 · pass** · abc")
Expect @($r.Rounds, $r.SentBack, $r.Final) @(1, $false, "pass") "passed first time"
$r = Get-ReviewRounds @("**Factory review · round 1 · changes needed** · abc")
Expect @($r.Rounds, $r.SentBack, $r.Final) @(1, $true, "changes needed") "merged with changes still needed"
$r = Get-ReviewRounds @()
Expect @($r.Rounds, $r.Final) @(0, "") "not reviewed (a skills sync)"
# Read through a console that is not UTF-8, the header's middle dot arrives as other characters.
$r = Get-ReviewRounds @("**Factory review Â· round 1 Â· changes needed** Â· abc", "**Factory review ? round 2 ? pass** ? def")
Expect @($r.Rounds, $r.SentBack, $r.Final) @(2, $true, "pass") "a header whose separator was garbled"
Write-Host "PASS review rounds: how many, whether sent back, and the last verdict"

# --- Findings, threads and merges --------------------------------------------------------

Expect (Get-FindingCategory "**[scope]** This PR adds a new workflow...") "scope" "a scope finding"
Expect (Get-FindingCategory "**[criterion]** _Applies to the whole file._ No evidence...") "criterion" "a criterion finding"
Expect (Get-FindingCategory "Consider renaming this variable.") "other" "a thread from another reviewer"

$byPerson = [pscustomobject]@{ resolvedBy = [pscustomobject]@{ __typename = "User"; login = "owner" }; comments = [pscustomobject]@{ nodes = @() } }
$byReviewer = [pscustomobject]@{ resolvedBy = [pscustomobject]@{ __typename = "Bot"; login = "agentic-sdlc-reviewer" }; comments = [pscustomobject]@{ nodes = @() } }
$open = [pscustomobject]@{ resolvedBy = $null; comments = [pscustomobject]@{ nodes = @() } }
Expect @((Test-PersonResolved $byPerson), (Test-PersonResolved $byReviewer), (Test-PersonResolved $open)) @($true, $false, $false) "who resolved a thread"
# GitHub reports the reviewer App resolving a thread as a User named "<app>[bot]" (seen on digest #79).
$appAsUser = [pscustomobject]@{ resolvedBy = [pscustomobject]@{ __typename = "User"; login = "agentic-sdlc-reviewer[bot]" }; comments = [pscustomobject]@{ nodes = @() } }
Expect (Test-PersonResolved $appAsUser) $false "the reviewer App, reported as a User"
$copilot = [pscustomobject]@{ resolvedBy = [pscustomobject]@{ __typename = "User"; login = "Copilot" }; comments = [pscustomobject]@{ nodes = @() } }
$robert = [pscustomobject]@{ resolvedBy = [pscustomobject]@{ __typename = "User"; login = "robot" }; comments = [pscustomobject]@{ nodes = @() } }
Expect @((Test-PersonResolved $copilot), (Test-PersonResolved $robert)) @($false, $true) "Copilot is not a person; a person whose name ends in t still is"

$wontFix = [pscustomobject]@{ comments = [pscustomobject]@{ nodes = @([pscustomobject]@{ body = "**[test]** missing" }, [pscustomobject]@{ body = "Won't fix: the ticket says no tests." }) } }
$fixed = [pscustomobject]@{ comments = [pscustomobject]@{ nodes = @([pscustomobject]@{ body = "**[test]** missing" }, [pscustomobject]@{ body = "Fixed in abc." }) } }
Expect @((Test-WontFix $wontFix), (Test-WontFix $fixed)) @($true, $false) "a won't-fix answer"

Expect (Get-HoursToMerge "2026-12-01T10:00:00Z" "2026-12-01T09:00:00Z" "2026-12-01T12:30:00Z") 2.5 "hours from ready, when it was a draft"
Expect (Get-HoursToMerge $null "2026-12-01T09:00:00Z" "2026-12-01T09:45:00Z") 0.8 "hours from opening, when it never was a draft"
Expect @((Test-Revert "Revert `"Add a thing`""), (Test-Revert "Add a thing")) @($true, $false) "a reverted merge"
Write-Host "PASS findings by category, who resolved a thread, won't-fix answers, hours to merge and reverts"

# --- Who is a person, closing reasons, first pushes and the reviewer's agreement ------------

Expect @((Test-NotAPerson ([pscustomobject]@{ __typename = "Bot"; login = "agentic-sdlc-reviewer" })),
    (Test-NotAPerson ([pscustomobject]@{ __typename = "User"; login = "agentic-sdlc-reviewer[bot]" })),
    (Test-NotAPerson ([pscustomobject]@{ __typename = "User"; login = "Copilot" })),
    (Test-NotAPerson ([pscustomobject]@{ __typename = "User"; login = "owner" }))) @($true, $true, $true, $false) "who is not a person"

Expect (Get-CloseReason "Folded into #49, which changes the same lines. More text follows here.") "Folded into #49, which changes the same lines." "a closing comment's first sentence"
Expect (Get-CloseReason "") "no reason given" "no closing comment"
Expect ((Get-CloseReason ("x" * 300)).Length -le 121) $true "a long comment is cut short"

Expect @((Test-FirstPushRed "FAILURE"), (Test-FirstPushRed "ERROR"), (Test-FirstPushRed "SUCCESS"), (Test-FirstPushRed $null)) @($true, $true, $false, $false) "CI red on the first push"

$reviewerThread = { param($resolvedBy, $reply) [pscustomobject]@{
        resolvedBy = $resolvedBy
        comments   = [pscustomobject]@{ nodes = @([pscustomobject]@{ author = [pscustomobject]@{ __typename = "Bot"; login = "agentic-sdlc-reviewer" }; body = "**[test]** missing" }) + @(if ($reply) { [pscustomobject]@{ author = [pscustomobject]@{ __typename = "User"; login = "owner" }; body = $reply } }) } } }
$threads = @(
    (& $reviewerThread ([pscustomobject]@{ __typename = "User"; login = "agentic-sdlc-reviewer[bot]" }) "")   # the reviewer closed its own
    (& $reviewerThread ([pscustomobject]@{ __typename = "User"; login = "owner" }) "")                        # a person resolved it
    (& $reviewerThread $null "Won't fix: out of scope.")                                                       # answered won't fix
    [pscustomobject]@{ resolvedBy = $null; comments = [pscustomobject]@{ nodes = @([pscustomobject]@{ author = [pscustomobject]@{ __typename = "User"; login = "owner" }; body = "a person's own note" }) } }
)
$agreement = Get-ReviewerAgreement $threads
Expect @($agreement.ReviewerThreads, $agreement.Overruled) @(3, 2) "the reviewer's threads, and how many people overruled or took over"
Write-Host "PASS who is a person, closing reasons, CI red on the first push and the reviewer's agreement"

# --- The measures ------------------------------------------------------------------------

$labeled = { param($name, $at) [pscustomobject]@{ createdAt = $at; label = [pscustomobject]@{ name = $name } } }
$ticket = { param($events) [pscustomobject]@{ timelineItems = [pscustomobject]@{ nodes = @($events) } } }
# Made ready, sent back to triage, made ready again: the clock runs from the last time it became ready.
$again = & $ticket @((& $labeled "status:ready" "2026-12-01T08:00:00Z"), (& $labeled "status:triage" "2026-12-01T09:00:00Z"), (& $labeled "status:ready" "2026-12-01T10:00:00Z"))
Expect (Get-TicketReadyAt @($again)) "2026-12-01T10:00:00Z" "the last time the ticket became ready"
$other = & $ticket @((& $labeled "status:ready" "2026-12-01T07:00:00Z"))
Expect (Get-TicketReadyAt @($again, $other)) "2026-12-01T07:00:00Z" "two tickets: the earlier one"
Expect (Get-TicketReadyAt @((& $ticket @((& $labeled "risk:low" "2026-12-01T07:00:00Z"))))) $null "never made ready"
Expect (Get-TicketReadyAt @()) $null "no ticket"

Expect (Get-Median @(5, 1, 3)) 3 "the median of three"
Expect (Get-Median @(4, 1, 3, 2)) 2.5 "the median of four"
Expect (Get-Median @()) $null "the median of nothing"

$pr = { param($agent, $gate, $hours, $final = "pass", $resolved = 0, $wontFix = 0, $revert = $false)
    [pscustomobject]@{ Agent = $agent; MergedByGate = $gate; TicketHours = $hours; Final = $final; Rounds = if ($final) { 1 } else { 0 }; PersonResolved = $resolved; WontFix = $wontFix; Revert = $revert } }
$m = Get-Measures @(
    (& $pr $true $true 2.0)                          # untouched
    (& $pr $true $false 6.0)                         # a person merged it
    (& $pr $true $true 4.0 "pass" 1)                 # a person resolved a thread
    (& $pr $true $true $null)                        # no ticket: no lead time, still untouched
    (& $pr $false $false 1.0)                        # a person's own pull request: not counted
)
Expect @($m.AgentMerged, $m.Untouched, $m.MedianTicketHours) @(4, 2, 4.0) "agent pull requests, the ones no person touched, and the median hours from ready to merged"
$m = Get-Measures @((& $pr $true $true 1.0 "pass"), (& $pr $true $true 1.0 "changes needed"))
Expect $m.Untouched 1 "merging with changes needed is a person stepping in"

# A miss is an agent pull request the reviewer passed that a later pull request reverted, whatever week it merged in.
Expect (Get-RevertedNumber "Reverts viktoria-loe/Agentic-SDLC#53`n`nBroke the gate.") 53 "GitHub's revert body names the pull request it undoes"
Expect (Get-RevertedNumber "Fixes the gate.") $null "a pull request that reverts nothing"
$reverted = @(
    [pscustomobject]@{ Agent = $true; Final = "pass" }             # the reviewer passed it: a miss
    [pscustomobject]@{ Agent = $true; Final = "changes needed" }   # a person merged it over the reviewer: not the reviewer's miss
    [pscustomobject]@{ Agent = $false; Final = "pass" }            # a person's own pull request: not counted
)
Expect (Get-Measures @((& $pr $true $true 1.0)) $reverted).ReviewerMissed 1 "reverted agent pull requests the reviewer passed"
# The revert itself is a person's pull request, passed by the reviewer; it is not a miss.
$revertPr = [pscustomobject]@{ Agent = $false; MergedByGate = $false; TicketHours = $null; Final = "pass"; Rounds = 1; PersonResolved = 0; WontFix = 0; Revert = $true }
Expect (Get-Measures @($revertPr) @()).ReviewerMissed 0 "a revert pull request is not itself a miss"
Write-Host "PASS the measures: hours from ready to merged, agent pull requests no person touched, and reviewer misses"

# --- The digest itself -----------------------------------------------------------------

$week = [pscustomobject]@{
    Repo     = "acme/factory"; From = "2026-11-24"; To = "2026-12-01"
    Merged   = @(
        [pscustomobject]@{ Number = 74; Title = "Weekly setup check"; Url = "u74"; Agent = $false; TicketHours = $null; MergedByGate = $false; Hours = 3.2; Rounds = 2; SentBack = $true; Final = "pass"; Findings = @("scope"); PersonResolved = 0; WontFix = 0; Revert = $false }
        [pscustomobject]@{ Number = 69; Title = "Sync skills"; Url = "u69"; Agent = $false; TicketHours = $null; MergedByGate = $true; Hours = 0.6; Rounds = 0; SentBack = $false; Final = ""; Findings = @(); PersonResolved = 0; WontFix = 0; Revert = $false }
        [pscustomobject]@{ Number = 12; Title = "Bring in the check"; Url = "u12"; Agent = $true; TicketHours = 5.0; MergedByGate = $false; Hours = 1.0; Rounds = 1; SentBack = $true; Final = "changes needed"; Findings = @("criterion", "criterion"); PersonResolved = 2; WontFix = 0; Revert = $false }
    )
    Waiting  = @([pscustomobject]@{ Number = 30; Title = "Old reviewer"; Url = "u30"; Why = "needs-person" })
    Closed   = @([pscustomobject]@{ Number = 48; Title = "Gate notice"; Url = "u48"; ClosedBy = "owner"; Reason = "Folded into #49." })
    FirstPushRed = @([pscustomobject]@{ Number = 74; Title = "Weekly setup check"; Url = "u74" })
    Reviewer = [pscustomobject]@{ ReviewerThreads = 5; Overruled = 2 }
    Setup    = "Nothing failed (run 1 December)"
}
$md = Format-Digest $week
foreach ($want in @(
        "# Factory digest: acme/factory, 2026-11-24 to 2026-12-01",
        "3 pull requests merged (1 by the merge gate, 2 by a person)",
        "2 sent back by the reviewer",
        "2 review threads resolved by a person",
        "[#74](u74)", "pass after 2 rounds", "not reviewed", "merged with changes needed",
        "criterion 2", "scope 1",
        "[#30](u30)", "needs-person",
        "Nothing failed (run 1 December)",
        "Pick at most three changes", "Factory improvement",
        "1 closed without merging", "## Closed without merging", "[#48](u48) Gate notice: closed by owner: Folded into #49.",
        "1 with CI red on the first push", "## CI red on the first push",
        "## Measures", "Agent pull requests merged: 1. With no person stepping in: 0 of 1 (0%). Hours from ticket ready to merged, median: 5. Reverted after the reviewer passed them: 0.",
        "## The reviewer and people", "People overruled or took over 2 of the reviewer's 5 threads (40%)")) {
    if (-not $md.Contains($want)) { throw "FAIL the digest lacks '$want':`n$md" }
}
if ($md -notmatch "## Reverts\s+None\.") { throw "FAIL a week with no reverts should say None.`n$md" }
Write-Host "PASS the digest: headline numbers, the merged table, sent back, findings, waiting on a person, reverts, the setup check and the prompt for the review"
