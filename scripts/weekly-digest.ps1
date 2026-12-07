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

function Test-NotAPerson($Actor) {
    # GitHub reports an App as a Bot, or, resolving a thread, as a User whose login ends in "[bot]" (seen on
    # digest #79); Copilot comes as a User named "Copilot". None of them is a person.
    return $Actor.__typename -eq "Bot" -or $Actor.login -match '\[bot\]$' -or $Actor.login -eq "Copilot"
}

function Test-PersonResolved($Thread) {
    $by = $Thread.resolvedBy
    return [bool]$by -and -not (Test-NotAPerson $by)
}

function Get-CloseReason([string]$Comment) {
    # The closing comment's first sentence, or its first 120 characters.
    $text = ($Comment -replace '\s+', ' ').Trim()
    if (-not $text) { return "no reason given" }
    if ($text -match '^(.{1,120}?[.!?])(\s|$)') { return $Matches[1] }
    if ($text.Length -le 120) { return $text }
    return $text.Substring(0, 119) + "…"
}

function Test-FirstPushRed($State) { return $State -in "FAILURE", "ERROR" }

function Get-ReviewerAgreement($Threads) {
    # The reviewer's threads are the ones a non-person started. People "overruled or took over" when a person
    # resolved the thread or answered it won't fix, instead of the reviewer closing it after a fix.
    $reviewer = @($Threads | Where-Object { $first = $_.comments.nodes[0].author; $first -and (Test-NotAPerson $first) })
    $overruled = @($reviewer | Where-Object { (Test-PersonResolved $_) -or (Test-WontFix $_) })
    return [pscustomobject]@{ ReviewerThreads = $reviewer.Count; Overruled = $overruled.Count }
}

function Test-WontFix($Thread) { return [bool]($Thread.comments.nodes | Where-Object { $_.body -match "won'?t fix" }) }

function Get-HoursToMerge($ReadyAt, $CreatedAt, $MergedAt) {
    $from = if ($ReadyAt) { [datetime]$ReadyAt } else { [datetime]$CreatedAt }
    return [Math]::Round(([datetime]$MergedAt - $from).TotalHours, 1)
}

function Test-Revert([string]$Title) { return $Title -match '^Revert\b' }

function Get-RevertedNumber([string]$Body) {
    # GitHub's Revert button writes "Reverts <owner>/<repo>#<number>" at the top of the revert's body.
    if ($Body -match '(?m)^Reverts \S+#(\d+)') { return [int]$Matches[1] }
    return $null
}

function Get-TicketReadyAt($Tickets) {
    # When the work became ready: each ticket's last status:ready label (a ticket sent back to triage and made
    # ready again starts over), and the earliest of those when a pull request closes several tickets.
    $times = @(foreach ($t in @($Tickets)) {
            $ready = @($t.timelineItems.nodes | Where-Object { $_.label.name -eq "status:ready" })
            if ($ready) { $ready[-1].createdAt }
        })
    if (-not $times) { return $null }
    return @($times | Sort-Object { [datetime]$_ })[0]
}

function Get-Median($Values) {
    $sorted = @($Values | Where-Object { $null -ne $_ } | Sort-Object)
    if (-not $sorted) { return $null }
    $mid = [Math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$mid] }
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}

function Get-Measures($Merged, $Reverted = @()) {
    # The numbers the factory is judged by, over the agents' pull requests only: people's own work on the
    # factory would swamp them. No person stepped in when the merge gate merged it, no person resolved or
    # answered won't fix to a thread, and it did not merge with the reviewer's changes still needed. An agent pull
    # request the reviewer passed that a pull request merged this week reverted (whenever it merged) is a miss by
    # the reviewer; $Reverted holds those reverted pull requests.
    $agent = @($Merged | Where-Object Agent)
    $untouched = @($agent | Where-Object { $_.MergedByGate -and $_.PersonResolved -eq 0 -and $_.WontFix -eq 0 -and $_.Final -ne "changes needed" })
    return [pscustomobject]@{
        AgentMerged       = $agent.Count
        Untouched         = $untouched.Count
        MedianTicketHours = Get-Median @($agent | ForEach-Object TicketHours)
        ReviewerMissed    = @($Reverted | Where-Object { $_.Agent -and $_.Final -eq "pass" }).Count
    }
}

function Format-Digest($Week) {
    $merged = @($Week.Merged)
    $byGate = @($merged | Where-Object MergedByGate).Count
    $sentBack = @($merged | Where-Object SentBack)
    $personResolved = [int]($merged | Measure-Object -Property PersonResolved -Sum).Sum
    $reverts = @($merged | Where-Object Revert)
    $link = { param($p) "[#$($p.Number)]($($p.Url))" }
    $plural = { param($n, $word) "$n $word$(if ($n -eq 1) { '' } else { 's' })" }

    $closed = @($Week.Closed)
    $firstPushRed = @($Week.FirstPushRed)
    $lines = @(
        "# Factory digest: $($Week.Repo), $($Week.From) to $($Week.To)"
        ""
        "$(& $plural $merged.Count 'pull request') merged ($byGate by the merge gate, $($merged.Count - $byGate) by a person); $($closed.Count) closed without merging; $($firstPushRed.Count) with CI red on the first push; $($sentBack.Count) sent back by the reviewer; $(& $plural $personResolved 'review thread') resolved by a person; $(& $plural $reverts.Count 'revert')."
        ""
        "## Measures"
        ""
    )
    $m = Get-Measures $merged @($Week.Reverted)
    $lines += if ($m.AgentMerged) {
        $hours = if ($null -ne $m.MedianTicketHours) { [Math]::Round($m.MedianTicketHours, 1) } else { "no ticket made ready" }
        "Agent pull requests merged: $($m.AgentMerged). With no person stepping in: $($m.Untouched) of $($m.AgentMerged) ($([Math]::Round(100 * $m.Untouched / $m.AgentMerged))%). Hours from ticket ready to merged, median: $hours. Reverted after the reviewer passed them: $($m.ReviewerMissed)."
    }
    else { "No agent pull request merged this week, so there is nothing to measure the factory by." }
    $lines += "", "## Merged", ""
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

    $lines += "", "## Closed without merging", ""
    $lines += if ($closed) { $closed | ForEach-Object { "- $(& $link $_) $($_.Title): closed by $($_.ClosedBy): $($_.Reason)" } } else { "None." }

    $lines += "", "## CI red on the first push", ""
    $lines += if ($firstPushRed) { $firstPushRed | ForEach-Object { "- $(& $link $_) $($_.Title)" } } else { "None." }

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

    $lines += "", "## The reviewer and people", ""
    $agree = $Week.Reviewer
    $lines += if ($agree -and $agree.ReviewerThreads) {
        "People overruled or took over $($agree.Overruled) of the reviewer's $($agree.ReviewerThreads) threads ($([Math]::Round(100 * $agree.Overruled / $agree.ReviewerThreads))%): a person resolved them or answered won't fix, instead of the reviewer closing them after a fix. A high share means the reviewer and people disagree, or the reviewer cannot close what was fixed outside the code."
    }
    else { "The reviewer opened no threads." }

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
    $lines += "Pick at most three changes to the factory from this week, most frequent and most severe first, and file each with the **Factory improvement** issue form: the failure mode and its evidence, the part that failed, where the change goes (a check first, then the reviewer's skill, then a skill's gotchas, AGENTS.md only as a pointer), a case that reproduces it, and the number it should move with its counter-metric. A pull request closed without merging, CI red on the first push, a sent-back pull request, a thread a person had to take over and a revert are the places to look first. Close this issue when the review is done; next week's digest closes it otherwise."
    return $lines -join "`n"
}

# --- Reading GitHub ------------------------------------------------------------

function Get-Week([string]$FullName, [int]$DaysBack) {
    $to = (Get-Date).ToUniversalTime()
    $from = $to.AddDays(-$DaysBack)
    $since = $from.ToString('yyyy-MM-dd')
    $query = @'
query($q: String!) {
  search(query: $q, type: ISSUE, first: 100) {
    issueCount
    nodes { ... on PullRequest {
      number title url body createdAt mergedAt headRefName
      mergedBy { __typename login }
      closingIssuesReferences(first: 5) { nodes { timelineItems(itemTypes: [LABELED_EVENT], last: 30) { nodes { ... on LabeledEvent { createdAt label { name } } } } } }
      timelineItems(itemTypes: [READY_FOR_REVIEW_EVENT], last: 1) { nodes { ... on ReadyForReviewEvent { createdAt } } }
      commits(first: 1) { nodes { commit { statusCheckRollup { state } } } }
      reviews(first: 50) { nodes { body } }
      reviewThreads(first: 50) { nodes { resolvedBy { __typename login } comments(first: 10) { nodes { author { __typename login } body } } } }
    } }
  }
}
'@
    $answer = & $gh api graphql -f query=$query -f q="repo:$FullName is:pr merged:>=$since" | ConvertFrom-Json -Depth 50
    if ($LASTEXITCODE -ne 0) { throw "Could not read $FullName's pull requests." }

    $closedQuery = @'
query($q: String!) {
  search(query: $q, type: ISSUE, first: 100) {
    nodes { ... on PullRequest {
      number title url
      timelineItems(itemTypes: [CLOSED_EVENT], last: 1) { nodes { ... on ClosedEvent { actor { __typename login } } } }
      comments(last: 1) { nodes { body } }
      commits(first: 1) { nodes { commit { statusCheckRollup { state } } } }
      reviewThreads(first: 50) { nodes { resolvedBy { __typename login } comments(first: 10) { nodes { author { __typename login } body } } } }
    } }
  }
}
'@
    $closedAnswer = & $gh api graphql -f query=$closedQuery -f q="repo:$FullName is:pr is:closed is:unmerged closed:>=$since" | ConvertFrom-Json -Depth 50
    if ($LASTEXITCODE -ne 0) { throw "Could not read $FullName's closed pull requests." }
    $closedPrs = @($closedAnswer.data.search.nodes)
    $closed = foreach ($pr in $closedPrs) {
        $actor = $pr.timelineItems.nodes[0].actor
        [pscustomobject]@{
            Number = $pr.number; Title = $pr.title; Url = $pr.url
            ClosedBy = if (-not $actor) { "unknown" } elseif (Test-NotAPerson $actor) { "the factory ($($actor.login))" } else { $actor.login }
            Reason = Get-CloseReason $pr.comments.nodes[0].body
        }
    }

    $allPrs = @($answer.data.search.nodes) + $closedPrs
    $firstPushRed = @($allPrs | Where-Object { Test-FirstPushRed $_.commits.nodes[0].commit.statusCheckRollup.state } |
            ForEach-Object { [pscustomobject]@{ Number = $_.number; Title = $_.title; Url = $_.url } })
    $reviewer = Get-ReviewerAgreement @($allPrs | ForEach-Object { $_.reviewThreads.nodes })

    $merged = foreach ($pr in $answer.data.search.nodes) {
        $review = Get-ReviewRounds @($pr.reviews.nodes.body)
        $threads = @($pr.reviewThreads.nodes)
        $readyAt = Get-TicketReadyAt @($pr.closingIssuesReferences.nodes)
        [pscustomobject]@{
            Number         = $pr.number
            Title          = $pr.title
            Url            = $pr.url
            # The Copilot cloud agent's branches start with copilot/; everything else is a person's (or a sync's).
            Agent          = $pr.headRefName -like "copilot/*"
            TicketHours    = if ($readyAt) { [Math]::Round(([datetime]$pr.mergedAt - [datetime]$readyAt).TotalHours, 1) } else { $null }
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
    # needs-person: the automation stopped for a person; merge:person: a person merges it. Each pull request once.
    foreach ($p in (& $gh pr list --repo $FullName --state open --label needs-person --json number,title,url | ConvertFrom-Json)) { $waiting += [pscustomobject]@{ Number = $p.number; Title = $p.title; Url = $p.url; Why = "pull request labelled needs-person" } }
    foreach ($p in (& $gh pr list --repo $FullName --state open --label merge:person --json number,title,url | ConvertFrom-Json)) { if ($p.number -notin $waiting.Number) { $waiting += [pscustomobject]@{ Number = $p.number; Title = $p.title; Url = $p.url; Why = "pull request a person merges" } } }
    foreach ($i in (& $gh issue list --repo $FullName --state open --label status:blocked --json number,title,url | ConvertFrom-Json)) { $waiting += [pscustomobject]@{ Number = $i.number; Title = $i.title; Url = $i.url; Why = "ticket blocked" } }

    $run = & $gh run list --repo $FullName --workflow setup-check.yml --limit 1 --json conclusion,createdAt,url 2>$null | ConvertFrom-Json
    $setup = if (-not $run) { "The setup check has not run yet." }
    else {
        $issue = & $gh issue list --repo $FullName --state open --search "Setup check in:title" --json number,url,title --jq '.[0] // empty' | ConvertFrom-Json
        $state = if ($issue) { "failing, [#$($issue.number)]($($issue.url)) $($issue.title)" } else { "nothing failed" }
        "Last run $(([datetime]$run[0].createdAt).ToString('yyyy-MM-dd')): $state ([run]($($run[0].url)))."
    }

    $note = if ($answer.data.search.issueCount -gt 100) { " (the first 100 of $($answer.data.search.issueCount))" } else { "" }
    # The pull requests this week's reverts undid, whenever they merged: was each an agent's that the reviewer passed?
    $owner, $name = $FullName.Split("/")
    $reverted = foreach ($number in @($answer.data.search.nodes | ForEach-Object { Get-RevertedNumber $_.body } | Where-Object { $_ })) {
        $original = & $gh api graphql -f query='query($o: String!, $r: String!, $n: Int!) { repository(owner: $o, name: $r) { pullRequest(number: $n) { headRefName reviews(first: 50) { nodes { body } } } } }' -f o=$owner -f r=$name -F n=$number | ConvertFrom-Json -Depth 20
        $p = $original.data.repository.pullRequest
        if ($p) { [pscustomobject]@{ Number = $number; Agent = $p.headRefName -like "copilot/*"; Final = (Get-ReviewRounds @($p.reviews.nodes.body)).Final } }
    }

    return [pscustomobject]@{
        Repo = "$FullName$note"; From = $from.ToString("yyyy-MM-dd"); To = $to.ToString("yyyy-MM-dd")
        Merged = @($merged); Waiting = $waiting; Setup = $setup; Reverted = @($reverted)
        Closed = @($closed); FirstPushRed = $firstPushRed; Reviewer = $reviewer
    }
}

# --- Run -----------------------------------------------------------------------

if (-not $Repo) { $Repo = (& $gh repo view --json nameWithOwner --jq .nameWithOwner) }
Format-Digest (Get-Week $Repo $Days)
