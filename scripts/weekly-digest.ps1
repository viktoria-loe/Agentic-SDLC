#Requires -Version 7
<#
.SYNOPSIS
Writes the factory's weekly digest: what happened to its pull requests and
tickets in a week, from GitHub's own record. It only reads.

.DESCRIPTION
The input to the gardening review. The gardeners read it and pick one to
three changes to the factory: a skill, AGENTS.md's "Things agents get wrong",
the merge policy or a workflow. It reports; they decide.

For the week it shows:
  - the pull requests merged, by the merge gate or a person, with hours from
    ready (or opened) to merged and how the factory's reviewer judged them;
  - which ones the reviewer sent back, and its findings by category;
  - where a person had to step in: threads they resolved, threads answered
    "won't fix", merges with changes still needed;
  - pull requests and tickets waiting on a person now;
  - reverted merges, the strongest signal there is;
  - the setup check's latest result.

.github/workflows/weekly-digest.yml runs it every Monday and opens one issue
with it. Its tests are in scripts/tests/weekly-digest.tests.ps1.

.EXAMPLE
./scripts/weekly-digest.ps1 -Repo <owner>/<repository>
#>
[CmdletBinding()]
param(
    # owner/name; defaults to the repository of the current folder.
    [string]$Repo,
    # How many days back the week reaches.
    [int]$Days = 7
)

$ErrorActionPreference = "Stop"
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
# gh writes UTF-8; read it as such, or titles and the reviewer's headers arrive garbled on a Windows console.
[Console]::OutputEncoding = [Text.Encoding]::UTF8

# --- Decisions (tested in scripts/tests/weekly-digest.tests.ps1) ---------------

function Get-ReviewRounds([string[]]$Bodies) {
    # The factory reviewer's header: "**Factory review · round N · pass|changes needed**". The separator is
    # matched loosely: read through a console that is not UTF-8, the middle dot arrives as other characters.
    $verdicts = @($Bodies | ForEach-Object { if ($_ -match 'Factory review\s*\S+\s*round (\d+)\s*\S+\s*(pass|changes needed)') { [pscustomobject]@{ Round = [int]$Matches[1]; Verdict = $Matches[2] } } })
    if (-not $verdicts) { return [pscustomobject]@{ Rounds = 0; SentBack = $false; Final = "" } }
    return [pscustomobject]@{
        Rounds   = [int]($verdicts.Round | Measure-Object -Maximum).Maximum
        SentBack = [bool]($verdicts | Where-Object Verdict -EQ "changes needed")
        Final    = $verdicts[-1].Verdict
    }
}

function Get-FindingCategory([string]$Body) {
    if ($Body -match '^\*\*\[([a-z-]+)\]\*\*') { return $Matches[1] }
    return "other"
}

function Test-PersonResolved($Thread) {
    # GitHub reports an App resolving a thread as a User whose login ends in "[bot]" (seen on digest #79),
    # and Copilot as a User named "Copilot"; neither is a person.
    $by = $Thread.resolvedBy
    return $by.__typename -eq "User" -and $by.login -notmatch '\[bot\]$' -and $by.login -ne "Copilot"
}

function Test-WontFix($Thread) { return [bool]($Thread.comments.nodes | Where-Object { $_.body -match "won'?t fix" }) }

function Get-HoursToMerge($ReadyAt, $CreatedAt, $MergedAt) {
    $from = if ($ReadyAt) { [datetime]$ReadyAt } else { [datetime]$CreatedAt }
    return [Math]::Round(([datetime]$MergedAt - $from).TotalHours, 1)
}

function Test-Revert([string]$Title) { return $Title -match '^Revert\b' }

function Format-Digest($Week) {
    $merged = @($Week.Merged)
    $byGate = @($merged | Where-Object MergedByGate).Count
    $sentBack = @($merged | Where-Object SentBack)
    $personResolved = [int]($merged | Measure-Object -Property PersonResolved -Sum).Sum
    $reverts = @($merged | Where-Object Revert)
    $link = { param($p) "[#$($p.Number)]($($p.Url))" }
    $plural = { param($n, $word) "$n $word$(if ($n -eq 1) { '' } else { 's' })" }

    $lines = @(
        "# Factory digest: $($Week.Repo), $($Week.From) to $($Week.To)"
        ""
        "$(& $plural $merged.Count 'pull request') merged ($byGate by the merge gate, $($merged.Count - $byGate) by a person); $($sentBack.Count) sent back by the reviewer; $(& $plural $personResolved 'review thread') resolved by a person; $(& $plural $reverts.Count 'revert')."
        ""
        "## Merged"
        ""
    )
    if ($merged) {
        $lines += "| Pull request | Merged by | Hours to merge | Review |"
        $lines += "| --- | --- | --- | --- |"
        foreach ($p in $merged | Sort-Object Number -Descending) {
            $review = if ($p.Rounds -eq 0) { "not reviewed" }
            elseif ($p.Final -eq "changes needed") { "merged with changes needed" }
            elseif ($p.Rounds -gt 1) { "pass after $($p.Rounds) rounds" }
            else { "pass" }
            $lines += "| $(& $link $p) $($p.Title) | $(if ($p.MergedByGate) { 'merge gate' } else { 'a person' }) | $($p.Hours) | $review |"
        }
    }
    else { $lines += "None." }

    $lines += "", "## Sent back by the reviewer", ""
    if ($sentBack) {
        foreach ($p in $sentBack) {
            $what = (@($p.Findings) | Group-Object | ForEach-Object { $_.Name }) -join ", "
            $after = if ($p.Final -eq "pass") { ", then passed in round $($p.Rounds)" } else { ", merged with changes still needed" }
            $lines += "- $(& $link $p) $($p.Title): $(if ($what) { $what } else { 'no thread' })$after"
        }
    }
    else { $lines += "None." }

    $lines += "", "## Findings by category", ""
    $categories = @($merged | ForEach-Object { $_.Findings } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending)
    $lines += if ($categories) { ($categories | ForEach-Object { "$($_.Name) $($_.Count)" }) -join ", " } else { "None." }

    $lines += "", "## Where a person stepped in", ""
    $stepped = @()
    foreach ($p in $merged | Where-Object { $_.PersonResolved -gt 0 }) { $stepped += "- $(& $link $p): $(& $plural $p.PersonResolved 'thread') resolved by a person" }
    foreach ($p in $merged | Where-Object { $_.WontFix -gt 0 }) { $stepped += "- $(& $link $p): $(& $plural $p.WontFix 'thread') answered won't fix" }
    foreach ($p in $merged | Where-Object { $_.Rounds -gt 0 -and $_.Final -eq "changes needed" }) { $stepped += "- $(& $link $p): merged with the reviewer's changes still needed" }
    $lines += if ($stepped) { $stepped } else { "None." }

    $lines += "", "## Waiting on a person now", ""
    $lines += if ($Week.Waiting) { @($Week.Waiting) | ForEach-Object { "- $(& $link $_) $($_.Title): $($_.Why)" } } else { "None." }

    $lines += "", "## Reverts", ""
    $lines += if ($reverts) { $reverts | ForEach-Object { "- $(& $link $_) $($_.Title)" } } else { "None." }

    $lines += "", "## Setup check", "", $Week.Setup
    $lines += "", "## For the weekly review", ""
    $lines += "Pick one to three changes to the factory from this week (a skill, a line in AGENTS.md's ""Things agents get wrong"", the merge policy or a workflow) and file each as a ``track:factory`` ticket. A sent-back pull request, a thread a person had to resolve and a revert are the places to look first. Close this issue when the review is done."
    return $lines -join "`n"
}

# --- Reading GitHub ------------------------------------------------------------

function Get-Week([string]$FullName, [int]$DaysBack) {
    $to = (Get-Date).ToUniversalTime()
    $from = $to.AddDays(-$DaysBack)
    $query = @'
query($q: String!) {
  search(query: $q, type: ISSUE, first: 100) {
    issueCount
    nodes { ... on PullRequest {
      number title url createdAt mergedAt
      mergedBy { __typename login }
      timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) { nodes { ... on ReadyForReviewEvent { createdAt } } }
      reviews(first: 50) { nodes { body } }
      reviewThreads(first: 50) { nodes { resolvedBy { __typename login } comments(first: 10) { nodes { body } } } }
    } }
  }
}
'@
    $answer = & $gh api graphql -f query=$query -f q="repo:$FullName is:pr merged:>=$($from.ToString('yyyy-MM-dd'))" | ConvertFrom-Json -Depth 50
    if ($LASTEXITCODE -ne 0) { throw "Could not read $FullName's pull requests." }
    $merged = foreach ($pr in $answer.data.search.nodes) {
        $review = Get-ReviewRounds @($pr.reviews.nodes.body)
        $threads = @($pr.reviewThreads.nodes)
        [pscustomobject]@{
            Number         = $pr.number
            Title          = $pr.title
            Url            = $pr.url
            MergedByGate   = $pr.mergedBy.__typename -eq "Bot"
            Hours          = Get-HoursToMerge $pr.timelineItems.nodes[0].createdAt $pr.createdAt $pr.mergedAt
            Rounds         = $review.Rounds
            SentBack       = $review.SentBack
            Final          = $review.Final
            Findings       = @($threads | ForEach-Object { Get-FindingCategory $_.comments.nodes[0].body })
            PersonResolved = @($threads | Where-Object { Test-PersonResolved $_ }).Count
            WontFix        = @($threads | Where-Object { Test-WontFix $_ }).Count
            Revert         = Test-Revert $pr.title
        }
    }

    $waiting = @()
    foreach ($p in (& $gh pr list --repo $FullName --state open --label needs-person --json number,title,url | ConvertFrom-Json)) { $waiting += [pscustomobject]@{ Number = $p.number; Title = $p.title; Url = $p.url; Why = "pull request labelled needs-person" } }
    foreach ($i in (& $gh issue list --repo $FullName --state open --label status:blocked --json number,title,url | ConvertFrom-Json)) { $waiting += [pscustomobject]@{ Number = $i.number; Title = $i.title; Url = $i.url; Why = "ticket blocked" } }

    $run = & $gh run list --repo $FullName --workflow setup-check.yml --limit 1 --json conclusion,createdAt,url 2>$null | ConvertFrom-Json
    $setup = if (-not $run) { "The setup check has not run yet." }
    else {
        $issue = & $gh issue list --repo $FullName --state open --search "Setup check in:title" --json number,url,title --jq '.[0] // empty' | ConvertFrom-Json
        $state = if ($issue) { "failing, [#$($issue.number)]($($issue.url)) $($issue.title)" } else { "nothing failed" }
        "Last run $(([datetime]$run[0].createdAt).ToString('yyyy-MM-dd')): $state ([run]($($run[0].url)))."
    }

    $note = if ($answer.data.search.issueCount -gt 100) { " (the first 100 of $($answer.data.search.issueCount))" } else { "" }
    return [pscustomobject]@{
        Repo = "$FullName$note"; From = $from.ToString("yyyy-MM-dd"); To = $to.ToString("yyyy-MM-dd")
        Merged = @($merged); Waiting = $waiting; Setup = $setup
    }
}

# --- Run -----------------------------------------------------------------------

if (-not $Repo) { $Repo = (& $gh repo view --json nameWithOwner --jq .nameWithOwner) }
Format-Digest (Get-Week $Repo $Days)
