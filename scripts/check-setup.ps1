#Requires -Version 7
<#
.SYNOPSIS
Checks that a factory repository is set up and current. It only reads.

.DESCRIPTION
Run it at the end of setup (docs/factory/SETUP.md) and after a change to the
factory, and every Monday from .github/workflows/setup-check.yml. Each check
prints PASS, WARN, SKIP or FAIL with what to do; the script exits
1 if anything failed. Every problem found while setting up
ai-bids-agentic-sdlc on 30 November looked done and was not, and nothing said
so; this is the thing that says so.

It checks:
  - every workflow file is registered with GitHub Actions;
  - the default branch's rules: pull requests, the required checks, and the
    test check once the repository has a stack;
  - the secrets, variables and labels the factory needs;
  - the security settings and the workflow token's default;
  - the factory's workflows: a caller here for each one, calling the factory
    repository's at stable;
  - the skills: at the release the factory's stable points to, and each loads;
  - the factory repository itself: master and stable protected, Promote to
    stable registered, its plugin listed;
  - the project's board (a GitHub Project) is linked, and its Needs a person
    view shows every label a person acts on.

The factory repository is read from this repository's merge-gate.yml caller (in
the factory repository itself, the callers use its own workflows), and the
labels from setup-labels.ps1 beside this script. A factory repository may be
private: set FACTORY_GH_TOKEN to a token that can read it (the setup check
workflow does), or gh's own sign-in is used.

Its tests are in scripts/tests/check-setup.tests.ps1.

.EXAMPLE
./scripts/check-setup.ps1 -Repo <owner>/<repository>
#>
[CmdletBinding()]
param(
    # owner/name; defaults to the repository of the current folder.
    [string]$Repo,
    [string]$Branch = "master"
)

$ErrorActionPreference = "Stop"
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$RequiredSecrets = "FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN"
$RequiredVariables = "FACTORY_APP_CLIENT_ID", "REVIEWER_APP_CLIENT_ID", "REVIEWER_APP_SLUG"

# --- Decisions (tested in scripts/tests/check-setup.tests.ps1) ---------------

function Test-SkillFrontmatter([string]$Folder, [string]$Text) {
    # The same rules as the skills repository's Check skills, so a skill that would load empty is caught here too.
    $problems = @()
    $m = [regex]::Match(($Text -replace "`r`n", "`n"), '^---\n([\s\S]*?)\n---\n')
    if (-not $m.Success) { return @("no frontmatter between --- lines at the top") }
    $fields = @{}
    foreach ($line in $m.Groups[1].Value -split "`n") {
        if ($line -match '^([a-z_-]+):\s*(.*)$') { $fields[$Matches[1]] = $Matches[2].Trim() }
    }
    if ($fields.name -ne $Folder) { $problems += "name is `"$($fields.name)`", it must be `"$Folder`"" }
    if (-not $fields.description) { $problems += "description is missing" }
    foreach ($key in $fields.Keys) {
        $value = $fields[$key]
        if ($value -notmatch '^["'']' -and $value -match ': |:$| #') { $problems += "$key has an unquoted `": `" or `" #`", so its YAML does not parse and the skill loads with no name or description" }
    }
    return $problems
}

function Get-LabelNames([string]$Text) { return @([regex]::Matches($Text, 'Name\s*=\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }

function Get-RequiredCheckNames($Rules) {
    return @($Rules | Where-Object type -EQ "required_status_checks" | ForEach-Object { $_.parameters.required_status_checks.context })
}

function Get-PolicyPeople([string]$Text) {
    # merge-policy.yml's people: solo or team. A repository from before the setting is team, as its ruleset was.
    $m = [regex]::Match($Text, '(?m)^people:\s*([A-Za-z]+)')
    if ($m.Success) { return $m.Groups[1].Value }
    return "team"
}

function Test-PeopleRule($Rules, [string]$People) {
    # team: a code owner other than the author approves, and the last push. solo: one person maintains the
    # repository and cannot approve their own pull requests, so neither is asked, or every merge needs the bypass.
    if ($People -notin "solo", "team") { return @("people: in merge-policy.yml is `"$People`"; it must be solo or team.") }
    $pr = @($Rules | Where-Object type -EQ "pull_request")
    if (-not $pr) { return @("there is no pull request rule to check people: $People against.") }
    $codeOwner = [bool]$pr[0].parameters.require_code_owner_review
    $lastPush = [bool]$pr[0].parameters.require_last_push_approval
    if ($People -eq "solo" -and ($codeOwner -or $lastPush)) {
        return @("people: solo, but the ruleset asks for a code owner's review or approval of the last push, which the one maintainer cannot give, so every merge needs the admin bypass. Turn both off (SETUP.md), or set people: team.")
    }
    if ($People -eq "team" -and -not ($codeOwner -and $lastPush)) {
        return @("people: team, but the ruleset does not ask for both a code owner's review and approval of the last push, so nothing holds a pull request for a second person. Turn both on (SETUP.md), or set people: solo.")
    }
    return @()
}

function Get-CalledWorkflows([string]$Text) {
    # The factory workflows a caller uses, by file name, whether it calls them in place (./) or in the factory repository.
    return @([regex]::Matches($Text, 'uses: (?:\./|[^/\s]+/[^/\s]+/)\.github/workflows/(factory-[\w-]+\.yml)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
}

function Get-FactoryFromCaller([string]$Text) {
    # "self" in the factory repository, whose callers use its workflows from the same commit; otherwise the
    # repository and ref a factory repository's caller names; $null when the text calls no factory workflow.
    if ($Text -match 'uses: \./\.github/workflows/factory-') { return "self" }
    if ($Text -match 'uses: ([^/\s]+/[^/\s]+)/\.github/workflows/factory-[\w-]+\.yml@(\S+)') { return [pscustomobject]@{ Repository = $Matches[1]; Ref = $Matches[2] } }
    return $null
}

function Test-Callers($Wanted, $Ours, [string]$Factory) {
    # Wanted: the factory repository's callers at stable (file name -> text). Ours: this repository's files of the
    # same names (a missing one is $null). Each must call the same factory workflows, in $Factory at stable.
    $problems = @()
    foreach ($name in $Wanted.Keys | Sort-Object) {
        $text = $Ours[$name]
        if (-not $text) { $problems += "$name is missing"; continue }
        $want = (Get-CalledWorkflows $Wanted[$name]) -join ","
        if ((Get-CalledWorkflows $text) -join "," -ne $want) { $problems += "$name does not call $want"; continue }
        $from = Get-FactoryFromCaller $text
        if ($from -isnot [pscustomobject] -or $from.Repository -ne $Factory -or $from.Ref -ne "stable") { $problems += "$name does not call $Factory at stable" }
    }
    return $problems
}

function Test-FactoryRepository($MasterRules, $StableRules, [string[]]$WorkflowPaths, [string]$Manifest) {
    # What every factory repository trusts: master takes changes by pull request, stable is never deleted,
    # Promote to stable is registered, and the repository serves the skills as a Claude Code plugin.
    $problems = @()
    if (-not ($MasterRules | Where-Object type -EQ "pull_request")) { $problems += "master does not require a pull request" }
    if (-not ($StableRules | Where-Object type -EQ "deletion")) { $problems += "stable can be deleted" }
    if (".github/workflows/promote.yml" -notin $WorkflowPaths) { $problems += "promote.yml is not registered" }
    try {
        $marketplace = $Manifest | ConvertFrom-Json
        if (-not @($marketplace.plugins).Count) { $problems += "the marketplace lists no plugin" }
    }
    catch { $problems += "no valid .claude-plugin/marketplace.json, so developers cannot install the skills" }
    return $problems
}

function Test-HasStack([string]$AgentsText) {
    # AGENTS.md says "_TODO_" under "How to verify work" until the stack is chosen.
    $section = ($AgentsText -split '## How to verify work', 2)[1]
    return [bool]$section -and $section -notmatch '_TODO_'
}

function Get-ProjectStatus([string[]]$Titles, [bool]$InWorkflow) {
    # A workflow's own token is given an empty list of Projects rather than refused (seen on the weekly
    # check's first run, 1 December), so none seen there is a skip, not a failure.
    if (@($Titles | Where-Object { $_ }).Count) { return "PASS" }
    if ($InWorkflow) { return "SKIP" }
    return "FAIL"
}

function Get-MissingViewLabels([string]$Filter) {
    # The labels the board's Needs a person view must show (SETUP.md, the first board). A board is a copy of
    # another, so a label left out of one view spreads to every board copied from it: ai-bids' view left out
    # merge:person until 8 December, so pull requests waiting for a person's merge never showed there.
    $wanted = "status:triage", "status:needs-grilling", "status:blocked", "needs-person", "merge:person"
    # A filter names labels as label:a,b or label:"a","b"; read the names, quoted or not.
    $shown = foreach ($m in [regex]::Matches($Filter, '(?<![\S])label:((?:"[^"]*"|[^\s,"]+)(?:,(?:"[^"]*"|[^\s,"]+))*)')) {
        $m.Groups[1].Value -split ',' | ForEach-Object { $_.Trim('"') }
    }
    return @($wanted | Where-Object { $_ -notin @($shown) })
}

function Get-StatusForError([string]$Message) {
    # A token that cannot see something (the weekly workflow's own token cannot list secrets or read admin
    # settings) skips that check; anything else that stops a check is a failure.
    if ($Message -match 'HTTP 403|Resource not accessible|Must have admin|need admin access') { return "SKIP" }
    return "FAIL"
}

# --- Reading GitHub ------------------------------------------------------------

function Invoke-GhApi {
    # Calls the REST API through gh and returns the parsed JSON. With -AllowNotFound, a 404 returns $null.
    # With -Factory it reads the factory repository, with FACTORY_GH_TOKEN when that is set.
    param([string]$Path, [switch]$AllowNotFound, [switch]$Factory)
    $errFile = New-TemporaryFile -WhatIf:$false
    $saved = $env:GH_TOKEN
    try {
        if ($Factory -and $env:FACTORY_GH_TOKEN) { $env:GH_TOKEN = $env:FACTORY_GH_TOKEN }
        $out = & $gh api $Path -H "X-GitHub-Api-Version: 2022-11-28" 2> $errFile.FullName
        $code = $LASTEXITCODE
        $err = Get-Content -Raw $errFile.FullName
    }
    finally { $env:GH_TOKEN = $saved; Remove-Item $errFile.FullName -Force -WhatIf:$false }
    if ($code -ne 0) {
        if ($AllowNotFound -and "$err $out" -match 'HTTP 404|"status":\s*"404"') { return $null }
        throw "gh api $Path failed: $err $out"
    }
    $text = $out -join "`n"
    if ($text.Trim()) { return $text | ConvertFrom-Json -Depth 50 }
}

function Get-RepoFile([string]$FullName, [string]$Path, [string]$Ref, [switch]$Factory) {
    $file = Invoke-GhApi "repos/$FullName/contents/$($Path)?ref=$Ref" -AllowNotFound -Factory:$Factory
    if (-not $file -or $file.type -ne "file") { return $null }
    return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($file.content -replace '\s', '')))
}

# --- The checks ------------------------------------------------------------------

$script:Results = [System.Collections.Generic.List[object]]::new()
function Add-Result([string]$Status, [string]$Check, [string]$Detail) { $script:Results.Add([pscustomobject]@{ Status = $Status; Check = $Check; Detail = $Detail }) }

function Invoke-Check([string]$Check, [scriptblock]$Body) {
    # One check that cannot run is a failure of that check, not of the whole run; one this token cannot see is skipped.
    try { & $Body }
    catch {
        $message = $_.Exception.Message
        if ((Get-StatusForError $message) -eq "SKIP") { Add-Result "SKIP" $Check "not visible to this token; run the check signed in as an admin to see it" }
        else { Add-Result "FAIL" $Check "could not check: $message" }
    }
}

if (-not $Repo) { $Repo = (& $gh repo view --json nameWithOwner --jq .nameWithOwner) }
$repository = Invoke-GhApi "repos/$Repo"
$isOrg = $repository.owner.type -eq "Organization"
Write-Host "Checking $Repo ($Branch)"

Invoke-Check "Workflows registered" {
    $files = @(Invoke-GhApi "repos/$Repo/contents/.github/workflows?ref=$Branch" | Where-Object { $_.type -eq "file" -and $_.name -match '\.ya?ml$' } | ForEach-Object path)
    $registered = @((Invoke-GhApi "repos/$Repo/actions/workflows?per_page=100").workflows.path)
    $missing = @($files | Where-Object { $_ -notin $registered })
    if ($missing) { Add-Result "FAIL" "Workflows registered" "$($missing.Count) of $($files.Count) not registered: $($missing -join ', '). Push a commit to $Branch that adds a trailing blank line to each (SETUP.md)." }
    else { Add-Result "PASS" "Workflows registered" "all $($files.Count)" }
}

$agents = Get-RepoFile $Repo "AGENTS.md" $Branch
$hasStack = Test-HasStack $agents

Invoke-Check "Branch rules" {
    $rules = @(Invoke-GhApi "repos/$Repo/rules/branches/$Branch")
    $checks = Get-RequiredCheckNames $rules
    if (-not ($rules | Where-Object type -EQ "pull_request")) { Add-Result "FAIL" "Branch rules" "$Branch does not require a pull request (SETUP.md)." }
    if ("pr-shape" -notin $checks) { Add-Result "FAIL" "Branch rules" "pr-shape is not a required check." }
    if ("dependency-review" -notin $checks) { Add-Result "WARN" "Branch rules" "dependency-review is not required; right only for a private repository without GitHub Code Security." }
    if (-not ($rules | Where-Object type -EQ "code_scanning")) { Add-Result "WARN" "Branch rules" "no CodeQL rule; right only for a private repository without GitHub Code Security." }
    if ($hasStack -and "test" -notin $checks) { Add-Result "FAIL" "Branch rules" "AGENTS.md has commands but test is not a required check, so nothing runs the tests before a merge (start-project, Working phase)." }
    if ($rules | Where-Object type -EQ "pull_request") { Add-Result "PASS" "Branch rules" "required: $($checks -join ', ')" }
}

Invoke-Check "Who approves" {
    $people = Get-PolicyPeople (Get-RepoFile $Repo ".github/merge-policy.yml" $Branch)
    $rules = @(Invoke-GhApi "repos/$Repo/rules/branches/$Branch")
    $problems = @(Test-PeopleRule $rules $people)
    if ($problems) { $problems | ForEach-Object { Add-Result "FAIL" "Who approves" $_ } }
    elseif ($people -eq "solo") { Add-Result "PASS" "Who approves" "people: solo; the maintainer merges without the bypass" }
    else { Add-Result "PASS" "Who approves" "people: team; a code owner other than the author approves" }
}

Invoke-Check "Stack" {
    if (-not $hasStack) { Add-Result "PASS" "Stack" "not chosen yet: AGENTS.md still says _TODO_; start-project brings the commands and the test check" }
    elseif (-not (Get-RepoFile $Repo ".github/workflows/copilot-setup-steps.yml" $Branch)) { Add-Result "FAIL" "Stack" "AGENTS.md has commands but there is no copilot-setup-steps.yml, so Copilot starts without the tools." }
    else { Add-Result "PASS" "Stack" "commands in AGENTS.md and copilot-setup-steps.yml" }
}

Invoke-Check "Secrets" {
    $have = @((Invoke-GhApi "repos/$Repo/actions/secrets?per_page=100").secrets.name)
    if ($isOrg) { $have += @((Invoke-GhApi "repos/$Repo/actions/organization-secrets?per_page=100").secrets.name) }
    $missing = @($RequiredSecrets | Where-Object { $_ -notin $have })
    if ($missing) { Add-Result "FAIL" "Secrets" "missing: $($missing -join ', '). A person sets them with gh secret set." } else { Add-Result "PASS" "Secrets" "all $($RequiredSecrets.Count)" }
}

Invoke-Check "Variables" {
    $have = @((Invoke-GhApi "repos/$Repo/actions/variables?per_page=30").variables.name)
    if ($isOrg) { $have += @((Invoke-GhApi "repos/$Repo/actions/organization-variables?per_page=30").variables.name) }
    $missing = @($RequiredVariables | Where-Object { $_ -notin $have })
    if ($missing) { Add-Result "FAIL" "Variables" "missing: $($missing -join ', ')." } else { Add-Result "PASS" "Variables" "all $($RequiredVariables.Count)" }
}

Invoke-Check "Labels" {
    $wanted = Get-LabelNames (Get-Content -Raw (Join-Path $PSScriptRoot "setup-labels.ps1"))
    $have = @(& $gh label list --repo $Repo --limit 200 --json name --jq '.[].name')
    $missing = @($wanted | Where-Object { $_ -notin $have })
    if (-not $wanted) { Add-Result "FAIL" "Labels" "no labels found in setup-labels.ps1" }
    elseif ($missing) { Add-Result "FAIL" "Labels" "missing: $($missing -join ', '). Run the factory repository's scripts/setup-labels.ps1 -Repo $Repo." }
    else { Add-Result "PASS" "Labels" "all $($wanted.Count)" }
}

Invoke-Check "Settings" {
    $problems = @()
    # Only an admin sees the security settings; to anyone else GitHub leaves them out rather than refusing.
    $security = $repository.security_and_analysis
    if ($null -eq $security) { throw "the security settings need admin access" }
    if ((Invoke-GhApi "repos/$Repo/actions/permissions/workflow").default_workflow_permissions -ne "read") { $problems += "the workflow token is not read-only by default" }
    foreach ($feature in "secret_scanning", "secret_scanning_push_protection", "dependabot_security_updates") {
        if ($security.$feature.status -ne "enabled") { $problems += "$feature is off" }
    }
    $codeql = Invoke-GhApi "repos/$Repo/code-scanning/default-setup" -AllowNotFound
    if ($codeql.state -ne "configured") { $problems += "CodeQL default setup is not configured" }
    if ($problems) { Add-Result "WARN" "Settings" "$($problems -join '; ') (SETUP.md; some are paid add-ons on a private repository)" }
    else { Add-Result "PASS" "Settings" "read-only token, secret scanning, push protection, Dependabot, CodeQL" }
}

# Which factory repository this one runs: its merge-gate.yml caller names it.
$from = Get-FactoryFromCaller (Get-RepoFile $Repo ".github/workflows/merge-gate.yml" $Branch)
$factory = if ($from -eq "self") { $Repo } elseif ($from) { $from.Repository } else { $null }

Invoke-Check "Factory workflows" {
    if (-not $from) { Add-Result "FAIL" "Factory workflows" ".github/workflows/merge-gate.yml calls no factory workflow, so the factory repository is unknown"; return }
    if ($from -eq "self") { Add-Result "PASS" "Factory workflows" "this is the factory repository: its callers use its own workflows"; return }
    $files = @(Invoke-GhApi "repos/$factory/contents/.github/workflows?ref=stable" -Factory | Where-Object { $_.type -eq "file" -and $_.name -match '\.ya?ml$' })
    $wanted = @{}
    foreach ($f in $files) {
        $text = Get-RepoFile $factory $f.path "stable" -Factory
        if ($text -match 'uses: \./\.github/workflows/factory-') { $wanted[$f.name] = $text }
    }
    if (-not $wanted.Count) { Add-Result "FAIL" "Factory workflows" "found no callers in $factory at stable"; return }
    $ours = @{}
    foreach ($name in $wanted.Keys) { $ours[$name] = Get-RepoFile $Repo ".github/workflows/$name" $Branch }
    $problems = Test-Callers $wanted $ours $factory
    if ($problems) { Add-Result "FAIL" "Factory workflows" "$($problems -join '; '). Copy the caller from $factory's template repository by pull request." }
    else { Add-Result "PASS" "Factory workflows" "all $($wanted.Count) call $factory at stable" }
}

Invoke-Check "Skills" {
    if (-not $factory) { return }   # Factory workflows already says so
    if ($from -ne "self") {
        $stable = (Invoke-GhApi "repos/$factory/branches/stable" -Factory).commit.sha
        $release = "$(Get-RepoFile $Repo ".github/skills/SKILLS_RELEASE" $Branch)".Trim()
        if ($release -eq $stable) { Add-Result "PASS" "Skills" "at $factory@$($stable.Substring(0, 7)), the release stable points to" }
        else {
            $open = & $gh pr list --repo $Repo --head factory/skills-sync --state open --json number --jq '.[0].number // empty'
            $at = if ($release) { $release.Substring(0, [Math]::Min(7, $release.Length)) } else { "none" }
            if ($open) { Add-Result "WARN" "Skills" "at $at, stable is $($stable.Substring(0, 7)); sync pull request #$open is open" }
            else { Add-Result "FAIL" "Skills" "at $at, stable is $($stable.Substring(0, 7)), and no sync pull request is open. Run gh workflow run skills-sync.yml --repo $Repo." }
        }
    }
    $folders = @(Invoke-GhApi "repos/$Repo/contents/.github/skills?ref=$Branch" | Where-Object type -EQ "dir" | ForEach-Object name)
    $broken = @()
    foreach ($folder in $folders) {
        $problems = Test-SkillFrontmatter $folder (Get-RepoFile $Repo ".github/skills/$folder/SKILL.md" $Branch)
        if ($problems) { $broken += "$folder ($($problems -join '; '))" }
    }
    if ($broken) { Add-Result "FAIL" "Skills" "these will load with no name or description, or not at all: $($broken -join ', ')" }
    else { Add-Result "PASS" "Skills" "all $($folders.Count) load" }
}

Invoke-Check "Factory repository" {
    if (-not $factory) { return }
    $problems = Test-FactoryRepository @(Invoke-GhApi "repos/$factory/rules/branches/master" -Factory) @(Invoke-GhApi "repos/$factory/rules/branches/stable" -Factory) `
        @((Invoke-GhApi "repos/$factory/actions/workflows?per_page=100" -Factory).workflows.path) (Get-RepoFile $factory ".claude-plugin/marketplace.json" "master" -Factory)
    if ($problems) { Add-Result "FAIL" "Factory repository" "$($factory): $($problems -join '; ') (SETUP.md)" }
    else { Add-Result "PASS" "Factory repository" "$($factory): master and stable protected, Promote to stable registered, its plugin listed" }
}

Invoke-Check "Project" {
    $owner, $name = $Repo.Split("/")
    $projects = & $gh api graphql -f query="query{repository(owner:`"$owner`",name:`"$name`"){projectsV2(first:5){nodes{title}}}}" --jq '.data.repository.projectsV2.nodes[].title' 2>$null
    if ($LASTEXITCODE -ne 0) { Add-Result "WARN" "Project" "could not read the linked Projects (gh needs the project scope: gh auth refresh -s project)"; return }
    switch (Get-ProjectStatus @($projects) ($env:GITHUB_ACTIONS -eq "true")) {
        "PASS" { Add-Result "PASS" "Project" "linked: $($projects -join ', ')" }
        "SKIP" { Add-Result "SKIP" "Project" "a workflow's own token sees no Projects; run the check signed in as a person to see it" }
        default { Add-Result "FAIL" "Project" "no Project is linked (SETUP.md: the project's board)" }
    }
}

Invoke-Check "Board view" {
    # Only a person's sign-in sees Projects, so the weekly workflow skips this. The factory reads labels, not
    # the board, so a wrong view is a warning: people miss work, but nothing breaks.
    $owner, $name = $Repo.Split("/")
    $json = & $gh api graphql -f query="query{repository(owner:`"$owner`",name:`"$name`"){projectsV2(first:5){nodes{title views(first:30){nodes{name filter}}}}}}" 2>$null
    if ($LASTEXITCODE -ne 0) { Add-Result "WARN" "Board view" "could not read the board's views (gh needs the project scope: gh auth refresh -s project)"; return }
    $boards = @(($json | ConvertFrom-Json).data.repository.projectsV2.nodes)
    if (-not $boards) { Add-Result "SKIP" "Board view" "no board seen (see Project)"; return }
    foreach ($board in $boards) {
        $view = @($board.views.nodes | Where-Object name -EQ "Needs a person")[0]
        if (-not $view) { Add-Result "WARN" "Board view" "$($board.title) has no Needs a person view (SETUP.md: the first board)"; continue }
        $missing = Get-MissingViewLabels $view.filter
        if ($missing) { Add-Result "WARN" "Board view" "$($board.title)'s Needs a person view leaves out $($missing -join ', '), so that work never shows there. Add them to the view's filter in the web page (SETUP.md: the first board)." }
        else { Add-Result "PASS" "Board view" "$($board.title)'s Needs a person view shows every label a person acts on" }
    }
}

# --- Report ------------------------------------------------------------------------

$width = ($script:Results.Check | Measure-Object -Maximum Length).Maximum
foreach ($r in $script:Results) { Write-Host ("{0,-4}  {1}  {2}" -f $r.Status, $r.Check.PadRight($width), $r.Detail) }
$skipped = @($script:Results | Where-Object Status -EQ "SKIP").Count
if ($skipped) { Write-Host "$skipped check(s) skipped: this token cannot see them. They fail only when someone changes them, which a person does by hand." }
Write-Host "Not checked (no API shows them): the Apps' installations and Copilot's access to the repository."
$failed = @($script:Results | Where-Object Status -EQ "FAIL").Count
if ($failed) { Write-Host "$failed check(s) failed."; exit 1 }
Write-Host "Nothing failed."
