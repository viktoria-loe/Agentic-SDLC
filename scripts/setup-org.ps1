#Requires -Version 7
<#
.SYNOPSIS
Sets up the factory in a GitHub organisation: the agent's half of
docs/factory/SETUP.md, version B.

DRAFT, 30 November 2026: not yet run against a real organisation. Run it with
-WhatIf first, and expect to fix things the first time.

.DESCRIPTION
An organisation owner first does the person steps in SETUP.md: Copilot
policies, the service account, the two Apps, the tokens, the organisation
secrets and variables and the team. This script checks for what
it can see of those (the team, secrets and variables) and stops, listing
what is missing.

Then it does each step below, skipping any that is already done:

  1. The custom property `factory` (true or false) on the organisation.
  2. An organisation ruleset on the default branch of every repository where
     `factory` is true: the same rules as the reference repository's ruleset.
  3. The factory repository, private: a copy of the reference with its
     history, the organisation's team written in, shared with the
     organisation's workflows, its workflows registered, `factory` set to true
     (it runs its own factory), and promoted to stable. Every factory repository
     calls its workflows at stable and syncs its skills from it. stable is kept
     from deletion or, with -PromoteAppId, locked so only the promote App moves it.
  4. The factory-template repository: the factory repository's template files
     (Get-TemplateFiles), its workflows as callers of the factory repository's at
     stable, and the team written in; marked as a template.
  5. With -Repo: a new factory repository from the template, with a commit
     that registers its workflows, then `factory` set to true, the labels, the security settings, and access to the
     organisation's secrets and variables.
     With -CopyProjectFrom, it also gets its own board: a copy of that Project,
     titled with the repository's name and linked to it.

With -WhatIf it reads everything and changes nothing.

Its tests are in scripts/tests/setup-org.tests.ps1.

.EXAMPLE
./scripts/setup-org.ps1 -Org example-org -Team factory-owners -WhatIf

.EXAMPLE
./scripts/setup-org.ps1 -Org example-org -Team factory-owners -Repo first-product
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    # The organisation, such as example-org.
    [Parameter(Mandatory)] [string]$Org,
    # The team that owns the factory files and is told when a hold starts.
    [string]$Team = "factory-owners",
    # The organisation's factory repository: every factory repository calls its workflows and syncs its skills.
    [string]$FactoryRepo = "factory",
    [string]$TemplateRepo = "factory-template",
    # A new factory repository to create from the template. Leave it out to set up the organisation only.
    [string]$Repo,
    # Where the files come from.
    [string]$SourceFactory = "viktoria-loe/Agentic-SDLC",
    # Private repositories without GitHub Code Security and Secret Protection: leave out
    # dependency review, CodeQL and secret scanning, which those add-ons pay for.
    [switch]$NoSecurityAddOns,
    # The App ID of the organisation's promote App, the only thing allowed to move the factory
    # repository's stable branch. Leave it out on the first run: stable is then only kept from deletion.
    [int]$PromoteAppId,
    # A board to copy for each new project repository, as owner/number (such as example-org/1). Each project gets
    # its own board; without this, a person makes one by hand (SETUP.md).
    [string]$CopyProjectFrom,
    # Who approves: team (a code owner other than the author approves each pull request into owned paths) or
    # solo (one person maintains and merges, which a second-person rule would force through the admin bypass).
    # Asked when left out; an agent gets team. Written into the template's merge-policy.yml as people:.
    [ValidateSet("solo", "team")] [string]$People
)

$ErrorActionPreference = "Stop"
$script:Cmdlet = $PSCmdlet

# Use gh from PATH if it's there, otherwise the default install location.
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$SourceOwner = $SourceFactory.Split("/")[0]
$PropertyName = "factory"
$RulesetName = "factory default branch"
$Secrets = "FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN"
$Variables = "FACTORY_APP_CLIENT_ID", "REVIEWER_APP_CLIENT_ID", "REVIEWER_APP_SLUG"
$GitHubActionsAppId = 15368   # the GitHub Actions integration, which reports the required checks
$StableRuleset = "stable: only Promote to stable moves it"

# --- Helpers ---------------------------------------------------------------
# gh, git, the default-branch ruleset and workflow registration, kept apart from this script.
. (Join-Path $PSScriptRoot "setup-common.ps1")

$People = Read-SetupValue -Name "People" -Value $People -Default "team" -Interactive (Test-Interactive) `
    -Question "Solo (one person maintains each repository and merges) or team (a second person approves)?"
if ($People -notin "solo", "team") { throw "People must be solo or team, not '$People'." }

# --- 0. The person steps ---------------------------------------------------

function Test-PersonSteps {
    $me = (Invoke-GhApi "user").login
    $membership = Invoke-GhApi "orgs/$Org/memberships/$me" -AllowNotFound
    if ($membership.role -ne "admin") { throw "$me is not an owner of $Org; an organisation owner must run this script." }

    $missing = [System.Collections.Generic.List[string]]::new()
    if (-not (Invoke-GhApi "orgs/$Org/teams/$Team" -AllowNotFound)) { $missing.Add("the team $Org/$Team") }
    $haveSecrets = @((Invoke-GhApi "orgs/$Org/actions/secrets?per_page=100").secrets.name)
    foreach ($name in $Secrets) { if ($name -notin $haveSecrets) { $missing.Add("the organisation secret $name") } }
    $haveVariables = @((Invoke-GhApi "orgs/$Org/actions/variables?per_page=30").variables.name)
    foreach ($name in $Variables) { if ($name -notin $haveVariables) { $missing.Add("the organisation variable $name") } }

    if ($missing.Count) {
        throw "Do the person steps in docs/factory/SETUP.md (version B) first. Missing: $($missing -join '; ')."
    }
    Write-Host "Person steps found: the team $Org/$Team, $($Secrets.Count) secrets and $($Variables.Count) variables."
    Write-Host "Not checked (no API sees them): the Copilot policies, the service account's seat, and the Apps' installations."
}

# --- 1. The custom property ------------------------------------------------

function Set-FactoryProperty {
    $schema = @(Invoke-GhApi "orgs/$Org/properties/schema")
    if ($schema.property_name -contains $PropertyName) { Write-Host "Custom property '$PropertyName' exists."; return }
    if ($Cmdlet.ShouldProcess($Org, "create the custom property '$PropertyName'")) {
        Invoke-GhApi "orgs/$Org/properties/schema/$PropertyName" -Method PUT -Body @{
            value_type    = "true_false"
            required      = $false
            default_value = "false"
            description   = "Built and merged by the agentic SDLC factory"
        } | Out-Null
        Write-Host "Created the custom property '$PropertyName'."
    }
}

# --- 2. The organisation ruleset -------------------------------------------

function Set-OrgRuleset {
    $body = Get-RulesetBody -Organisation -People $(if ($People) { $People } else { "team" })
    $existing = @(Invoke-GhApi "orgs/$Org/rulesets?per_page=100") | Where-Object name -EQ $RulesetName
    if ($existing) {
        if ($Cmdlet.ShouldProcess("$Org ruleset '$RulesetName'", "update to the factory's rules")) {
            Invoke-GhApi "orgs/$Org/rulesets/$($existing.id)" -Method PUT -Body $body | Out-Null
            Write-Host "Updated the ruleset '$RulesetName'."
        }
    }
    elseif ($Cmdlet.ShouldProcess("$Org ruleset '$RulesetName'", "create it for every repository where $PropertyName is true")) {
        Invoke-GhApi "orgs/$Org/rulesets" -Method POST -Body $body | Out-Null
        Write-Host "Created the ruleset '$RulesetName'."
    }
}

# --- 3. The factory repository ---------------------------------------------

function New-CentralRepo {
    # The organisation's own copy of the reference, with its history: every factory repository calls its
    # workflows at stable and syncs its skills from it, and it runs its own factory from master.
    $full = "$Org/$FactoryRepo"
    if (Invoke-GhApi "repos/$full" -AllowNotFound) { Write-Host "$full exists; leaving it as it is (change it by pull request)."; return }
    if (-not $Cmdlet.ShouldProcess($full, "create it private from $SourceFactory master, with $Org's team, and promote to stable")) { return }

    Invoke-Gh @("repo", "create", $full, "--private", "--description", "The factory: workflows, skills and setup for every factory repository") | Out-Null
    $work = New-WorkFolder $FactoryRepo
    Invoke-Gh @("repo", "clone", $SourceFactory, $work, "--", "--branch", "master", "--single-branch") | Out-Null
    Edit-OwnerNames $work
    Invoke-Git @("-C", $work, "commit", "-q", "-am", "Name $Org's team as the factory's owners")
    Invoke-Git @("-C", $work, "push", "https://github.com/$full.git", "master:master")

    # Let the organisation's factory repositories call its workflows.
    Invoke-GhApi "repos/$full/actions/permissions/access" -Method PUT -Body @{ access_level = "organization" } | Out-Null
    Register-Workflows $full "master"

    # Promote to stable, which creates the stable branch. A registered workflow can take a moment to start.
    foreach ($try in 1..12) {
        & $gh workflow run promote.yml --repo $full --ref master 2>$null
        if ($LASTEXITCODE -eq 0) { break }
        if ($try -eq 12) { throw "Could not start Promote to stable in $full; run it by hand." }
        Start-Sleep -Seconds 5
    }
    Write-Host "Created $full and started Promote to stable. Check the stable branch exists before making a factory repository."
}

function Get-StableRulesetBody([int]$AppId = $PromoteAppId) {
    # stable is what every factory repository runs. With a promote App only that App may move it; without one,
    # Promote to stable pushes with the workflow's own token, which no ruleset can name, so stable is only kept
    # from deletion. master is covered by the organisation ruleset, as in every factory repository.
    $stable = @{
        name          = $StableRuleset
        target        = "branch"
        enforcement   = "active"
        bypass_actors = @()
        conditions    = @{ ref_name = @{ include = @("refs/heads/stable"); exclude = @() } }
        rules         = @(@{ type = "deletion" })
    }
    if ($AppId) {
        # Promote force-pushes to roll back, so the App passes every rule here.
        $stable.bypass_actors = @(@{ actor_id = $AppId; actor_type = "Integration"; bypass_mode = "always" })
        $stable.rules = @(
            @{ type = "update"; parameters = @{ update_allows_fetch_and_merge = $false } }
            @{ type = "deletion" }
            @{ type = "non_fast_forward" }
        )
    }
    return $stable
}

function Set-CentralProtection {
    $full = "$Org/$FactoryRepo"
    if (-not (Invoke-GhApi "repos/$full" -AllowNotFound)) { Write-Host "Protecting the factory repository needs $full to exist."; return }

    # It runs its own factory, so the organisation ruleset covers its master.
    $factory = @(Invoke-GhApi "repos/$full/properties/values") | Where-Object property_name -EQ $PropertyName
    if ($factory.value -ne "true" -and $Cmdlet.ShouldProcess($full, "set $PropertyName to true")) {
        Invoke-GhApi "orgs/$Org/properties/values" -Method PATCH -Body @{
            repository_names = @($FactoryRepo)
            properties       = @(@{ property_name = $PropertyName; value = "true" })
        } | Out-Null
    }

    # Lock stable to the promote App only once Promote can push as it; otherwise Promote would be locked out.
    $appId = $PromoteAppId
    if ($appId) {
        $missing = @()
        if ("PROMOTE_APP_CLIENT_ID" -notin @((Invoke-GhApi "repos/$full/actions/variables?per_page=30").variables.name)) { $missing += "the variable PROMOTE_APP_CLIENT_ID" }
        if ("PROMOTE_APP_PRIVATE_KEY" -notin @((Invoke-GhApi "repos/$full/actions/secrets?per_page=30").secrets.name)) { $missing += "the secret PROMOTE_APP_PRIVATE_KEY" }
        if ($missing) {
            Write-Warning "Not locking stable to App $appId yet: $full lacks $($missing -join ' and '). Set them, install the App on $full, and run this again."
            $appId = 0
        }
    }

    $body = Get-StableRulesetBody $appId
    $found = @(Invoke-GhApi "repos/$full/rulesets?per_page=100") | Where-Object name -EQ $body.name | Select-Object -First 1
    if (-not $Cmdlet.ShouldProcess("$full ruleset '$($body.name)'", $(if ($found) { "update it" } else { "create it" }))) { return }
    if ($found) { Invoke-GhApi "repos/$full/rulesets/$($found.id)" -Method PUT -Body $body | Out-Null }
    else { Invoke-GhApi "repos/$full/rulesets" -Method POST -Body $body | Out-Null }
    Write-Host "Set the ruleset '$($body.name)' on $full."
}

# --- 4. The template repository --------------------------------------------

function Edit-OwnerNames([string]$Dir) {
    # Writes the organisation's team where the reference names its owner: the code owners and the people told
    # when a hold starts. The factory repository's name goes into the callers (ConvertTo-Caller). Also who approves.
    $teamRef = "$Org/$Team"
    $edits = @(
        @{ File = ".github/CODEOWNERS"; From = "@$SourceOwner"; To = "@$teamRef" }
        @{ File = ".github/merge-policy.yml"; From = "  - $SourceOwner"; To = "  - $teamRef" }
    )
    foreach ($edit in $edits) {
        $path = Join-Path $Dir $edit.File
        $text = Get-Content -Raw $path
        if (-not $text.Contains($edit.From)) { throw "$($edit.File) no longer contains '$($edit.From)'; update Edit-OwnerNames." }
        Set-Content -Path $path -Value $text.Replace($edit.From, $edit.To) -NoNewline -Encoding utf8NoBOM
    }
    # Who approves is the organisation's answer, whatever the reference's own repository says.
    $path = Join-Path $Dir ".github/merge-policy.yml"
    $text = Get-Content -Raw $path
    $peopleLine = '(?m)^people:[ \t]*\w+'   # not $people: PowerShell names ignore case, and that is $People
    if ($text -notmatch $peopleLine) { throw ".github/merge-policy.yml has no people: line; update Edit-OwnerNames." }
    Set-Content -Path $path -Value ($text -replace $peopleLine, "people: $(if ($People) { $People } else { 'team' })") -NoNewline -Encoding utf8NoBOM
}

function Get-TemplateFiles([string]$Dir) {
    # What a factory repository gets: its own settings and documents, the two required checks (a called job's
    # check would be named "caller / callee", which the ruleset does not require), and a caller for each of the
    # factory's workflows. Everything else (the workflows' logic, the skills, the scripts, the guide) stays in
    # the factory repository.
    $root = (Resolve-Path $Dir).Path
    $own = ".gitattributes", ".gitignore", "AGENTS.md", "CLAUDE.md", "README.md",
        ".github/CODEOWNERS", ".github/merge-policy.yml", ".github/pull_request_template.md", ".github/dependabot.yml",
        ".github/workflows/pr-shape.yml", ".github/workflows/dependency-review.yml",
        "docs/architecture/README.md", "docs/plans/README.md", "docs/factory/README.md"
    $files = @($own | Where-Object { Test-Path (Join-Path $root $_) })
    foreach ($folder in ".github/ISSUE_TEMPLATE", ".github/instructions") {
        $files += @(Get-ChildItem -File (Join-Path $root $folder) -ErrorAction SilentlyContinue | ForEach-Object { "$folder/$($_.Name)" })
    }
    $files += @(Get-ChildItem -File (Join-Path $root ".github/workflows") -Filter *.yml |
            Where-Object { (Get-Content -Raw $_.FullName) -match 'uses: \./\.github/workflows/factory-' } |
            ForEach-Object { ".github/workflows/$($_.Name)" })
    return @($files | Sort-Object -Unique)
}

function ConvertTo-Caller([string]$Text, [string]$Factory) {
    # The factory repository's own callers use its workflows from the same commit; a factory repository's use
    # them from the factory repository at stable.
    return [regex]::Replace($Text, 'uses: \./\.github/workflows/(factory-[\w-]+\.yml)', "uses: $Factory/.github/workflows/`$1@stable")
}

function New-TemplateFiles([string]$Source, [string]$Dest, [string]$Factory) {
    # Builds the template's files from a copy of the factory repository.
    foreach ($file in Get-TemplateFiles $Source) {
        $to = Join-Path $Dest $file
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        $text = Get-Content -Raw (Join-Path $Source $file)
        if ($file -like ".github/workflows/*") { $text = ConvertTo-Caller $text $Factory }
        Set-Content -Path $to -Value $text -NoNewline -Encoding utf8NoBOM
    }
    Edit-OwnerNames $Dest

    # The factory README links the guide and the quirks register beside it; a factory repository has neither.
    $readme = Join-Path $Dest "docs/factory/README.md"
    $text = Get-Content -Raw $readme
    if (-not $text.Contains("](SETUP.md)")) { throw "docs/factory/README.md no longer links SETUP.md; update New-TemplateFiles." }
    foreach ($name in "SETUP.md", "github-quirks.md") { $text = $text.Replace("]($name)", "](https://github.com/$Factory/blob/master/docs/factory/$name)") }
    Set-Content -Path $readme -Value $text -NoNewline -Encoding utf8NoBOM

    # Anything that still names the reference's owner is for a person to look at. -Force: on Linux, .github is hidden.
    $left = Get-ChildItem -Path $Dest -Recurse -File -Force | Select-String -SimpleMatch $SourceOwner
    if ($left) { Write-Warning "Still names ${SourceOwner}; check these by hand:`n$($left -join "`n")" }
}

function New-TemplateRepo {
    $full = "$Org/$TemplateRepo"
    $factory = "$Org/$FactoryRepo"
    if (Invoke-GhApi "repos/$full" -AllowNotFound) { Write-Host "$full exists; leaving it as it is (change it by pull request)."; return }
    if (-not $Cmdlet.ShouldProcess($full, "create it private with $factory's template files and callers, as a template")) { return }

    $source = New-WorkFolder "$FactoryRepo-source"
    Invoke-Gh @("repo", "clone", $factory, $source, "--", "--branch", "master", "--depth", "1") | Out-Null
    $work = New-WorkFolder $TemplateRepo
    New-TemplateFiles $source $work $factory

    Invoke-Gh @("repo", "create", $full, "--private", "--description", "Template for factory repositories") | Out-Null
    Invoke-Git @("-C", $work, "init", "-q", "-b", "master")
    Invoke-Git @("-C", $work, "add", "-A")
    Invoke-Git @("-C", $work, "commit", "-q", "-m", "Factory repository files from $factory")
    Invoke-Git @("-C", $work, "push", "https://github.com/$full.git", "master:master")
    Invoke-GhApi "repos/$full" -Method PATCH -Body @{ is_template = $true } | Out-Null
    Write-Host "Created the template $full."
}

function Get-ProjectSource([string]$Value) {
    # "owner/number" -> the owner and the Project number; anything else is $null.
    if ($Value -match '^([A-Za-z0-9-]+)/(\d+)$') { return [pscustomobject]@{ Owner = $Matches[1]; Number = [int]$Matches[2] } }
    return $null
}

function Add-ProjectBoard([string]$FullName) {
    # Each project has its own board, where people see what is where and what needs them. The copy keeps the
    # views, their filters, the Status options and the built-in workflows, but not the auto-add, which only
    # the web page sets.
    $owner, $name = $FullName.Split("/")
    $linked = & $gh api graphql -f query="query{repository(owner:`"$owner`",name:`"$name`"){projectsV2(first:5){nodes{number}}}}" --jq '.data.repository.projectsV2.nodes[0].number' 2>$null
    if ($linked) { Write-Host "$FullName is linked to Project $linked."; return }
    $source = Get-ProjectSource $CopyProjectFrom
    if (-not $source) { Write-Warning "$FullName has no board. Pass -CopyProjectFrom <owner>/<number>, or make one by hand (SETUP.md)."; return }
    if (-not $Cmdlet.ShouldProcess($FullName, "copy Project $CopyProjectFrom as '$name' and link it")) { return }
    # Needs gh signed in with the project scope: gh auth refresh -s project
    $number = Invoke-Gh @("project", "copy", "$($source.Number)", "--source-owner", $source.Owner, "--target-owner", $owner, "--title", $name, "--format", "json", "--jq", ".number")
    Invoke-Gh @("project", "link", "$number", "--owner", $owner, "--repo", $FullName) | Out-Null
    Write-Host "Copied Project $CopyProjectFrom as $owner's Project $number and linked it to $FullName."
}

# --- 5. A new factory repository -------------------------------------------

function New-FactoryRepo {
    $full = "$Org/$Repo"
    $repository = Invoke-GhApi "repos/$full" -AllowNotFound
    if (-not $repository) {
        if (-not $Cmdlet.ShouldProcess($full, "create it private from $Org/$TemplateRepo")) {
            Write-Host "The rest of step 5 needs $full to exist."
            return
        }
        Invoke-Gh @("repo", "create", $full, "--private", "--template", "$Org/$TemplateRepo") | Out-Null
        Wait-ForBranch $full "master"
        $repository = Invoke-GhApi "repos/$full"
    }

    Register-Workflows $full

    if (-not $Cmdlet.ShouldProcess($full, "set $PropertyName, labels, security settings, secret and variable access")) { return }

    # The organisation ruleset applies once the property is true.
    Invoke-GhApi "orgs/$Org/properties/values" -Method PATCH -Body @{
        repository_names = @($Repo)
        properties       = @(@{ property_name = $PropertyName; value = "true" })
    } | Out-Null

    & (Join-Path $PSScriptRoot "setup-labels.ps1") -Repo $full

    # The workflows' own token reads only; each job asks for what it needs.
    Invoke-GhApi "repos/$full/actions/permissions/workflow" -Method PUT -Body @{
        default_workflow_permissions     = "read"
        can_approve_pull_request_reviews = $false
    } | Out-Null

    Invoke-GhApi "repos/$full/vulnerability-alerts" -Method PUT | Out-Null
    Invoke-GhApi "repos/$full/automated-security-fixes" -Method PUT | Out-Null
    if (-not $NoSecurityAddOns) {
        Invoke-GhApi "repos/$full" -Method PATCH -Body @{
            security_and_analysis = @{
                secret_scanning                 = @{ status = "enabled" }
                secret_scanning_push_protection = @{ status = "enabled" }
            }
        } | Out-Null
        Invoke-GhApi "repos/$full/code-scanning/default-setup" -Method PATCH -Body @{ state = "configured" } | Out-Null
    }

    # Organisation secrets and variables shared with selected repositories need this one added.
    foreach ($name in $Secrets) {
        $secret = Invoke-GhApi "orgs/$Org/actions/secrets/$name"
        if ($secret.visibility -eq "selected") {
            Invoke-GhApi "orgs/$Org/actions/secrets/$name/repositories/$($repository.id)" -Method PUT | Out-Null
        }
    }
    foreach ($name in $Variables) {
        $variable = Invoke-GhApi "orgs/$Org/actions/variables/$name"
        if ($variable.visibility -eq "selected") {
            Invoke-GhApi "orgs/$Org/actions/variables/$name/repositories/$($repository.id)" -Method PUT | Out-Null
        }
    }

    Add-ProjectBoard $full
    Write-Host "Set up $full."
}

# --- Run -------------------------------------------------------------------

Test-PersonSteps
Set-FactoryProperty
Set-OrgRuleset
New-CentralRepo
Set-CentralProtection
New-TemplateRepo
if ($Repo) { New-FactoryRepo }

Write-Host ""
Write-Host "Done. A person still checks, in the web page:"
Write-Host " - both Apps are installed on the new repositories (if they are installed on selected repositories only);"
Write-Host " - the Copilot cloud agent is allowed in them (if the Copilot policy names repositories)."
Write-Host " - the board's auto-add workflow is on for the new repository (Workflows, Auto-add to project; no API sets it)."
if ($Repo) {
    Write-Host "Then run ./scripts/check-setup.ps1 -Repo $Org/${Repo}: nothing may fail."
    Write-Host "Then check it works: gh workflow run skills-sync.yml --repo $Org/$Repo, and watch the merge gate merge"
    Write-Host "the sync pull request after the hold; then file one risk:low, route:agent ticket and watch it merge."
}
