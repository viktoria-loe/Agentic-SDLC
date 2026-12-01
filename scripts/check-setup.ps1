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
  - the shared skills: at the release stable points to, and each one loads;
  - the skills repository itself: main and stable protected, its workflows
    registered, its plugin listed;
  - the copied factory files match the reference repository, apart from the
    differences that are meant to be there;
  - a Project is linked.

Everything it needs is read from the repository itself: the reference from
the SETUP.md link in docs/factory/README.md, the skills repository from
.github/merge-policy.yml, the labels from scripts/setup-labels.ps1.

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
# Copied files that are meant to name their own repository, owner or Project.
$ExpectedDifferences = ".github/CODEOWNERS", ".github/merge-policy.yml", ".github/workflows/skills-sync.yml", "scripts/setup-labels.ps1", "README.md", "docs/factory/README.md"
# AGENTS.md gains the repository's own commands once it has a stack.
$OwnFilesOnceBuilt = "AGENTS.md"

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

function Test-SameApartFromExpected([string]$Path, [string]$Ours, [string]$Theirs, [string[]]$Names, [string[]]$Expected) {
    # Line endings, trailing spaces and trailing blank lines (the registration commit adds one) never count.
    # In the files meant to name their own repository, lines naming either repository or owner, a Project, the
    # setup guide or the quirks register (the reference links them beside itself, a copy links the reference's)
    # do not count either.
    $normalise = {
        param($text)
        $lines = @(($text -replace "`r`n", "`n").TrimEnd() -split "`n" | ForEach-Object { $_.TrimEnd() })
        if ($Path -in $Expected) {
            $lines = @($lines | Where-Object { $line = $_; -not ($Names | Where-Object { $line.Contains($_) }) -and $line -notmatch '/projects/\d+|\]\((SETUP|github-quirks)\.md\)' })
        }
        $lines -join "`n"
    }
    return (& $normalise $Ours) -eq (& $normalise $Theirs)
}

function Get-ReferenceFromReadme([string]$Text) {
    # The reference links SETUP.md beside it; a copy links the reference's copy.
    if ($Text -match '\]\(SETUP\.md\)') { return "self" }
    if ($Text -match 'https://github\.com/([^/\s]+/[^/\s]+)/blob/[^/\s]+/docs/factory/SETUP\.md') { return $Matches[1] }
    return $null
}

function Get-LabelNames([string]$Text) { return @([regex]::Matches($Text, 'Name\s*=\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }

function Get-ReferenceOnlyFiles([string]$SetupOrg) {
    $line = ($SetupOrg -split "`n" | Where-Object { $_ -match '^\$ReferenceOnlyFiles\s*=' } | Select-Object -First 1)
    if (-not $line) { return $null }
    return @([regex]::Matches($line, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
}

function Get-PolicyValue([string]$Policy, [string]$Key) {
    $line = $Policy -split "`n" | Where-Object { $_ -match "^$([regex]::Escape($Key)):" } | Select-Object -First 1
    if (-not $line) { return $null }
    return ($line -replace "^$([regex]::Escape($Key)):\s*", "" -replace '\s+#.*$', "").Trim()
}

function Get-RequiredCheckNames($Rules) {
    return @($Rules | Where-Object type -EQ "required_status_checks" | ForEach-Object { $_.parameters.required_status_checks.context })
}

function Test-HasStack([string]$AgentsText) {
    # AGENTS.md says "_TODO_" under "How to verify work" until the stack is chosen.
    $section = ($AgentsText -split '## How to verify work', 2)[1]
    return [bool]$section -and $section -notmatch '_TODO_'
}

function Get-StatusForError([string]$Message) {
    # A token that cannot see something (the weekly workflow's own token cannot list secrets or read admin
    # settings) skips that check; anything else that stops a check is a failure.
    if ($Message -match 'HTTP 403|Resource not accessible|Must have admin|need admin access') { return "SKIP" }
    return "FAIL"
}

function Get-ProjectStatus([string[]]$Titles, [bool]$InWorkflow) {
    # A workflow's own token is given an empty list of Projects rather than refused (seen on the weekly
    # check's first run, 1 December), so none seen there is a skip, not a failure.
    if (@($Titles | Where-Object { $_ }).Count) { return "PASS" }
    if ($InWorkflow) { return "SKIP" }
    return "FAIL"
}

function Test-SkillsRepository($MainRules, $StableRules, [string[]]$WorkflowPaths, [string]$Manifest) {
    # What every factory repository trusts: main takes changes by pull request with the skill check,
    # stable is never deleted, its three workflows run, and it serves the Claude Code plugin.
    $problems = @()
    if (-not ($MainRules | Where-Object type -EQ "pull_request")) { $problems += "main does not require a pull request" }
    if ("check" -notin (Get-RequiredCheckNames $MainRules)) { $problems += "main does not require the check job" }
    if (-not ($StableRules | Where-Object type -EQ "deletion")) { $problems += "stable can be deleted" }
    foreach ($workflow in "check.yml", "promote.yml", "sync.yml") {
        if (".github/workflows/$workflow" -notin $WorkflowPaths) { $problems += "$workflow is not registered" }
    }
    try {
        $marketplace = $Manifest | ConvertFrom-Json
        if (-not @($marketplace.plugins).Count) { $problems += "the marketplace lists no plugin" }
    }
    catch { $problems += "no valid .claude-plugin/marketplace.json, so developers cannot install the skills" }
    return $problems
}

# --- Reading GitHub ------------------------------------------------------------

function Invoke-GhApi {
    # Calls the REST API through gh and returns the parsed JSON. With -AllowNotFound, a 404 returns $null.
    param([string]$Path, [switch]$AllowNotFound)
    $errFile = New-TemporaryFile -WhatIf:$false
    try {
        $out = & $gh api $Path -H "X-GitHub-Api-Version: 2022-11-28" 2> $errFile.FullName
        $code = $LASTEXITCODE
        $err = Get-Content -Raw $errFile.FullName
    }
    finally { Remove-Item $errFile.FullName -Force -WhatIf:$false }
    if ($code -ne 0) {
        if ($AllowNotFound -and "$err $out" -match 'HTTP 404|"status":\s*"404"') { return $null }
        throw "gh api $Path failed: $err $out"
    }
    $text = $out -join "`n"
    if ($text.Trim()) { return $text | ConvertFrom-Json -Depth 50 }
}

function Get-RepoFile([string]$FullName, [string]$Path, [string]$Ref) {
    $file = Invoke-GhApi "repos/$FullName/contents/$($Path)?ref=$Ref" -AllowNotFound
    if (-not $file -or $file.type -ne "file") { return $null }
    return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($file.content -replace '\s', '')))
}

function Get-FactoryTree([string]$FullName, [string]$Ref) {
    # path -> blob sha for the factory's own files: .github/ without the synced skills, AGENTS.md, CLAUDE.md, docs/factory/, scripts/.
    $tree = Invoke-GhApi "repos/$FullName/git/trees/$($Ref)?recursive=1"
    $map = @{}
    foreach ($item in $tree.tree | Where-Object type -EQ "blob") {
        $p = $item.path
        if (($p -like ".github/*" -and $p -notlike ".github/skills/*") -or $p -in "AGENTS.md", "CLAUDE.md" -or $p -like "docs/factory/*" -or $p -like "scripts/*") { $map[$p] = $item.sha }
    }
    return $map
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
    if ($missing) { Add-Result "FAIL" "Workflows registered" "$($missing.Count) of $($files.Count) not registered: $($missing -join ', '). Push a commit to $Branch that adds a trailing blank line to each (SETUP.md, version A step 2)." }
    else { Add-Result "PASS" "Workflows registered" "all $($files.Count)" }
}

$agents = Get-RepoFile $Repo "AGENTS.md" $Branch
$hasStack = Test-HasStack $agents

Invoke-Check "Branch rules" {
    $rules = @(Invoke-GhApi "repos/$Repo/rules/branches/$Branch")
    $checks = Get-RequiredCheckNames $rules
    if (-not ($rules | Where-Object type -EQ "pull_request")) { Add-Result "FAIL" "Branch rules" "$Branch does not require a pull request (SETUP.md, version A step 5)." }
    if ("pr-shape" -notin $checks) { Add-Result "FAIL" "Branch rules" "pr-shape is not a required check." }
    if ("dependency-review" -notin $checks) { Add-Result "WARN" "Branch rules" "dependency-review is not required; right only for a private repository without GitHub Code Security." }
    if (-not ($rules | Where-Object type -EQ "code_scanning")) { Add-Result "WARN" "Branch rules" "no CodeQL rule; right only for a private repository without GitHub Code Security." }
    if ($hasStack -and "test" -notin $checks) { Add-Result "FAIL" "Branch rules" "AGENTS.md has commands but test is not a required check, so nothing runs the tests before a merge (start-project, Working phase)." }
    if ($rules | Where-Object type -EQ "pull_request") { Add-Result "PASS" "Branch rules" "required: $($checks -join ', ')" }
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
    $wanted = Get-LabelNames (Get-RepoFile $Repo "scripts/setup-labels.ps1" $Branch)
    $have = @(& $gh label list --repo $Repo --limit 200 --json name --jq '.[].name')
    $missing = @($wanted | Where-Object { $_ -notin $have })
    if (-not $wanted) { Add-Result "FAIL" "Labels" "no labels found in scripts/setup-labels.ps1" }
    elseif ($missing) { Add-Result "FAIL" "Labels" "missing: $($missing -join ', '). Run scripts/setup-labels.ps1." }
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
    if ($problems) { Add-Result "WARN" "Settings" "$($problems -join '; ') (SETUP.md, version A step 4; some are paid add-ons on a private repository)" }
    else { Add-Result "PASS" "Settings" "read-only token, secret scanning, push protection, Dependabot, CodeQL" }
}

Invoke-Check "Skills" {
    $policy = Get-RepoFile $Repo ".github/merge-policy.yml" $Branch
    $skillsRepo = Get-PolicyValue $policy "skills_repository"
    if (-not $skillsRepo) { Add-Result "FAIL" "Skills" "no skills_repository in .github/merge-policy.yml"; return }
    $stable = (Invoke-GhApi "repos/$skillsRepo/branches/stable").commit.sha
    $release = "$(Get-RepoFile $Repo ".github/skills/SKILLS_RELEASE" $Branch)".Trim()
    if ($release -eq $stable) { Add-Result "PASS" "Skills" "at $skillsRepo@$($stable.Substring(0, 7)), the release stable points to" }
    else {
        $open = & $gh pr list --repo $Repo --head factory/skills-sync --state open --json number --jq '.[0].number // empty'
        $from = if ($release) { $release.Substring(0, [Math]::Min(7, $release.Length)) } else { "none" }
        if ($open) { Add-Result "WARN" "Skills" "at $from, stable is $($stable.Substring(0, 7)); sync pull request #$open is open" }
        else { Add-Result "FAIL" "Skills" "at $from, stable is $($stable.Substring(0, 7)), and no sync pull request is open. Run gh workflow run skills-sync.yml --repo $Repo." }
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

Invoke-Check "Skills repository" {
    $skillsRepo = Get-PolicyValue (Get-RepoFile $Repo ".github/merge-policy.yml" $Branch) "skills_repository"
    if (-not $skillsRepo) { return }   # the Skills check already says so
    $problems = Test-SkillsRepository @(Invoke-GhApi "repos/$skillsRepo/rules/branches/main") @(Invoke-GhApi "repos/$skillsRepo/rules/branches/stable") `
        @((Invoke-GhApi "repos/$skillsRepo/actions/workflows?per_page=100").workflows.path) (Get-RepoFile $skillsRepo ".claude-plugin/marketplace.json" "main")
    if ($problems) { Add-Result "FAIL" "Skills repository" "$($skillsRepo): $($problems -join '; ') (its README, Protecting main and stable)" }
    else { Add-Result "PASS" "Skills repository" "$($skillsRepo): main and stable protected, its workflows registered, its plugin listed" }
}

Invoke-Check "Factory files current" {
    $reference = Get-ReferenceFromReadme (Get-RepoFile $Repo "docs/factory/README.md" $Branch)
    if ($reference -eq "self") { Add-Result "PASS" "Factory files current" "this is the reference repository"; return }
    if (-not $reference) { Add-Result "FAIL" "Factory files current" "docs/factory/README.md does not link the reference's SETUP.md, so the reference is unknown"; return }
    $referenceOnly = Get-ReferenceOnlyFiles (Get-RepoFile $reference "scripts/setup-org.ps1" "master")
    if ($null -eq $referenceOnly) { Add-Result "FAIL" "Factory files current" "could not read `$ReferenceOnlyFiles from $reference's scripts/setup-org.ps1"; return }
    $theirs = Get-FactoryTree $reference "master"
    $ours = Get-FactoryTree $Repo $Branch
    $names = @($reference, $Repo, $reference.Split("/")[0], $Repo.Split("/")[0], (Get-PolicyValue (Get-RepoFile $reference ".github/merge-policy.yml" "master") "skills_repository"), (Get-PolicyValue (Get-RepoFile $Repo ".github/merge-policy.yml" $Branch) "skills_repository")) | Where-Object { $_ } | Select-Object -Unique

    $missing = @(); $behind = @(); $own = @()
    foreach ($path in $theirs.Keys | Sort-Object) {
        if ($path -in $referenceOnly) { continue }
        if (-not $ours.ContainsKey($path)) { $missing += $path; continue }
        if ($ours[$path] -eq $theirs[$path]) { continue }
        $same = Test-SameApartFromExpected $path (Get-RepoFile $Repo $path $Branch) (Get-RepoFile $reference $path "master") $names $ExpectedDifferences
        if ($same) { continue }
        if ($path -in $OwnFilesOnceBuilt -and $hasStack) { $own += $path } else { $behind += $path }
    }
    if ($missing) { Add-Result "FAIL" "Factory files current" "missing from this repository: $($missing -join ', ')" }
    if ($behind) { Add-Result "FAIL" "Factory files current" "differ from $($reference): $($behind -join ', '). Bring them over by pull request (SETUP.md, Keep a factory repository current)." }
    if ($own) { Add-Result "WARN" "Factory files current" "differ from $reference, as they should once the stack is in: $($own -join ', '); check the factory's parts of them by eye" }
    if (-not ($missing -or $behind)) { Add-Result "PASS" "Factory files current" "match $reference, apart from the expected differences" }
}

Invoke-Check "Project" {
    $owner, $name = $Repo.Split("/")
    $projects = & $gh api graphql -f query="query{repository(owner:`"$owner`",name:`"$name`"){projectsV2(first:5){nodes{title}}}}" --jq '.data.repository.projectsV2.nodes[].title' 2>$null
    if ($LASTEXITCODE -ne 0) { Add-Result "WARN" "Project" "could not read the linked Projects (gh needs the project scope: gh auth refresh -s project)"; return }
    switch (Get-ProjectStatus @($projects) ($env:GITHUB_ACTIONS -eq "true")) {
        "PASS" { Add-Result "PASS" "Project" "linked: $($projects -join ', ')" }
        "SKIP" { Add-Result "SKIP" "Project" "a workflow's own token sees no Projects; run the check signed in as a person to see it" }
        default { Add-Result "FAIL" "Project" "no Project is linked (SETUP.md, version A step 3)" }
    }
}

# --- Report ------------------------------------------------------------------------

$width = ($script:Results.Check | Measure-Object -Maximum Length).Maximum
foreach ($r in $script:Results) { Write-Host ("{0,-4}  {1}  {2}" -f $r.Status, $r.Check.PadRight($width), $r.Detail) }
$skipped = @($script:Results | Where-Object Status -EQ "SKIP").Count
if ($skipped) { Write-Host "$skipped check(s) skipped: this token cannot see them. They fail only when someone changes them, which a person does by hand." }
Write-Host "Not checked (no API shows them): the Apps' installations, Copilot's access to the repository, and the Project's auto-add workflow."
$failed = @($script:Results | Where-Object Status -EQ "FAIL").Count
if ($failed) { Write-Host "$failed check(s) failed."; exit 1 }
Write-Host "Nothing failed."
