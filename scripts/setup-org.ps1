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
secrets and variables, the team and the Project. This script checks for what
it can see of those (the team, secrets and variables) and stops, listing
what is missing.

Then it does each step below, skipping any that is already done:

  1. The custom property `factory` (true or false) on the organisation.
  2. An organisation ruleset on the default branch of every repository where
     `factory` is true: the same rules as the reference repository's ruleset.
  3. The skills repository, private, copied from the reference skills
     repository's main branch, shared with the organisation's workflows, its
     workflows registered, and promoted to stable. Then its rulesets: main by
     pull request with the skill check; stable kept from deletion, or, with
     -PromoteAppId, locked so only the promote App can move it.
  4. The factory-template repository, copied from the reference factory with
     the organisation's team and skills repository written in, marked as a
     template.
  5. With -Repo: a new factory repository from the template, with a commit
     that registers its workflows, then `factory` set to true, the labels, the security settings, access to the
     organisation's secrets and variables, and a link to the Project.

With -WhatIf it reads everything and changes nothing.

Its tests are in scripts/tests/setup-org.tests.ps1.

.EXAMPLE
./scripts/setup-org.ps1 -Org phoenix -Team factory-owners -WhatIf

.EXAMPLE
./scripts/setup-org.ps1 -Org phoenix -Team factory-owners -Repo first-product -ProjectNumber 3
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    # The organisation, for example phoenix.
    [Parameter(Mandatory)] [string]$Org,
    # The team that owns the factory files and is told when a hold starts.
    [string]$Team = "factory-owners",
    [string]$SkillsRepo = "agentic-skills",
    [string]$TemplateRepo = "factory-template",
    # A new factory repository to create from the template. Leave it out to set up the organisation only.
    [string]$Repo,
    # The organisation's Project to link the new repository to.
    [int]$ProjectNumber,
    # Where the files come from.
    [string]$SourceFactory = "viktoria-loe/Agentic-SDLC",
    [string]$SourceSkills = "viktoria-loe/agentic-skills",
    # Private repositories without GitHub Code Security and Secret Protection: leave out
    # dependency review, CodeQL and secret scanning, which those add-ons pay for.
    [switch]$NoSecurityAddOns,
    # The App ID of the organisation's promote App, the only thing allowed to move the skills
    # repository's stable branch. Leave it out on the first run: stable is then only kept from deletion.
    [int]$PromoteAppId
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
# Files that stay in the reference repository: copies would go stale, or test a script the copy lacks.
$ReferenceOnlyFiles = "docs/factory/SETUP.md", "scripts/setup-org.ps1", "scripts/tests/setup-org.tests.ps1"
$SkillsMainRuleset = "main: pull requests with the skill check"
$SkillsStableRuleset = "stable: only Promote to stable moves it"

# --- Helpers ---------------------------------------------------------------
# Temporary files carry -WhatIf:$false, so a -WhatIf run can still read from the API.

function Invoke-Gh([string[]]$GhArgs) {
    # Runs gh; throws with its error output if it fails.
    $errFile = New-TemporaryFile -WhatIf:$false
    try {
        $out = & $gh @GhArgs 2> $errFile.FullName
        if ($LASTEXITCODE -ne 0) { throw "gh $($GhArgs -join ' ') failed: $(Get-Content -Raw $errFile.FullName)" }
        return $out
    }
    finally { Remove-Item $errFile.FullName -Force -WhatIf:$false }
}

function Invoke-GhApi {
    # Calls the REST API through gh and returns the parsed JSON. With -AllowNotFound, a 404 returns $null.
    param([string]$Path, [string]$Method = "GET", $Body, [switch]$AllowNotFound)
    $ghArgs = @("api", "-X", $Method, $Path, "-H", "X-GitHub-Api-Version: 2022-11-28")
    $bodyFile = $null
    if ($null -ne $Body) {
        $bodyFile = New-TemporaryFile -WhatIf:$false
        ConvertTo-Json -InputObject $Body -Depth 20 | Set-Content -Path $bodyFile.FullName -Encoding utf8NoBOM -WhatIf:$false
        $ghArgs += @("--input", $bodyFile.FullName)
    }
    $errFile = New-TemporaryFile -WhatIf:$false
    try {
        $out = & $gh @ghArgs 2> $errFile.FullName
        $code = $LASTEXITCODE
        $err = Get-Content -Raw $errFile.FullName
    }
    finally {
        Remove-Item $errFile.FullName -Force -WhatIf:$false
        if ($bodyFile) { Remove-Item $bodyFile.FullName -Force -WhatIf:$false }
    }
    if ($code -ne 0) {
        if ($AllowNotFound -and "$err $out" -match 'HTTP 404|"status":\s*"404"') { return $null }
        throw "gh api -X $Method $Path failed: $err $out"
    }
    $text = $out -join "`n"
    if ($text.Trim()) { return $text | ConvertFrom-Json -Depth 50 }
}

function Invoke-Git([string[]]$GitArgs) {
    # Runs git with gh as the only credential helper, so a push never stops at a sign-in prompt.
    $helper = "!`"$($gh -replace '\\', '/')`" auth git-credential"
    & git -c credential.helper= -c "credential.helper=$helper" @GitArgs
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed" }
}

function New-WorkFolder([string]$Name) {
    $path = Join-Path ([IO.Path]::GetTempPath()) "setup-org-$Name-$(Get-Random)"
    New-Item -ItemType Directory -Path $path | Out-Null
    return $path
}

function Wait-ForBranch([string]$FullName, [string]$Branch) {
    # Repositories made from a template are filled in the background.
    foreach ($try in 1..24) {
        if (Invoke-GhApi "repos/$FullName/branches/$Branch" -AllowNotFound) { return }
        Start-Sleep -Seconds 5
    }
    throw "$FullName has no $Branch branch after two minutes"
}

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

function Get-RulesetBody {
    $checks = @(@{ context = "pr-shape"; integration_id = $GitHubActionsAppId })
    if (-not $NoSecurityAddOns) { $checks += @{ context = "dependency-review"; integration_id = $GitHubActionsAppId } }

    $rules = @(
        @{ type = "deletion" }
        @{ type = "non_fast_forward" }
        @{
            type       = "pull_request"
            parameters = @{
                allowed_merge_methods                      = @("merge", "squash", "rebase")
                dismiss_stale_reviews_on_push              = $true
                require_code_owner_review                  = $true
                require_extra_approval_for_unattributed_changes = $true
                require_last_push_approval                 = $true
                required_approving_review_count            = 0
                required_review_thread_resolution          = $true
            }
        }
        @{
            type       = "required_status_checks"
            parameters = @{
                do_not_enforce_on_create             = $false
                required_status_checks               = $checks
                strict_required_status_checks_policy = $false
            }
        }
    )
    if (-not $NoSecurityAddOns) {
        $rules += @{
            type       = "code_scanning"
            parameters = @{ code_scanning_tools = @(@{ tool = "CodeQL"; alerts_threshold = "errors"; security_alerts_threshold = "high_or_higher" }) }
        }
    }

    return @{
        name          = $RulesetName
        target        = "branch"
        enforcement   = "active"
        # Repository admins may merge a pull request without the checks (the one-maintainer escape hatch).
        bypass_actors = @(@{ actor_id = 5; actor_type = "RepositoryRole"; bypass_mode = "pull_request" })
        conditions    = @{
            ref_name            = @{ include = @("~DEFAULT_BRANCH"); exclude = @() }
            repository_property = @{
                include = @(@{ name = $PropertyName; property_values = @("true"); source = "custom" })
                exclude = @()
            }
        }
        rules         = $rules
    }
}

function Set-OrgRuleset {
    $body = Get-RulesetBody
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

# --- 3. The skills repository ----------------------------------------------

function New-SkillsRepo {
    $full = "$Org/$SkillsRepo"
    if (Invoke-GhApi "repos/$full" -AllowNotFound) { Write-Host "$full exists; leaving it as it is."; return }
    if (-not $Cmdlet.ShouldProcess($full, "create it private, copy $SourceSkills main into it, and promote to stable")) { return }

    Invoke-Gh @("repo", "create", $full, "--private", "--description", "Shared agent skills for the factory") | Out-Null
    $work = New-WorkFolder $SkillsRepo
    Invoke-Gh @("repo", "clone", $SourceSkills, $work, "--", "--branch", "main", "--single-branch") | Out-Null
    Invoke-Git @("-C", $work, "push", "https://github.com/$full.git", "main:main")

    # Let the factory repositories' skills-sync call the reusable sync workflow in this private repository.
    Invoke-GhApi "repos/$full/actions/permissions/access" -Method PUT -Body @{ access_level = "organization" } | Out-Null

    # The workflows arrived in the first push, so GitHub has not registered Promote to stable yet.
    Register-Workflows $full "main"

    # Promote to stable, which creates the stable branch. A registered workflow can take a moment to start.
    foreach ($try in 1..12) {
        & $gh workflow run promote.yml --repo $full --ref main 2>$null
        if ($LASTEXITCODE -eq 0) { break }
        if ($try -eq 12) { throw "Could not start Promote to stable in $full; run it by hand." }
        Start-Sleep -Seconds 5
    }
    Write-Host "Created $full and started Promote to stable. Check that the stable branch exists before the first skills sync."
}

function Get-SkillsRulesetBodies([int]$AppId = $PromoteAppId) {
    # main takes changes by pull request with the skill check green. stable is what every factory repository
    # trusts (a sync matching it merges by itself), so with a promote App only that App may move it; without
    # one, Promote to stable pushes with the workflow's own token, which no ruleset can name, so stable is
    # only kept from deletion.
    $main = @{
        name          = $SkillsMainRuleset
        target        = "branch"
        enforcement   = "active"
        bypass_actors = @(@{ actor_id = 5; actor_type = "RepositoryRole"; bypass_mode = "pull_request" })
        conditions    = @{ ref_name = @{ include = @("refs/heads/main"); exclude = @() } }
        rules         = @(
            @{ type = "deletion" }
            @{ type = "non_fast_forward" }
            @{
                type       = "pull_request"
                parameters = @{
                    allowed_merge_methods             = @("merge", "squash", "rebase")
                    dismiss_stale_reviews_on_push     = $true
                    require_code_owner_review         = $false
                    require_extra_approval_for_unattributed_changes = $true
                    require_last_push_approval        = $false
                    required_approving_review_count   = 0
                    required_review_thread_resolution = $true
                }
            }
            @{
                type       = "required_status_checks"
                parameters = @{
                    do_not_enforce_on_create             = $false
                    required_status_checks               = @(@{ context = "check"; integration_id = $GitHubActionsAppId })
                    strict_required_status_checks_policy = $false
                }
            }
        )
    }
    $stable = @{
        name          = $SkillsStableRuleset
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
    return @($main, $stable)
}

function Set-SkillsProtection {
    $full = "$Org/$SkillsRepo"
    if (-not (Invoke-GhApi "repos/$full" -AllowNotFound)) { Write-Host "Protecting the skills repository needs $full to exist."; return }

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

    $existing = @(Invoke-GhApi "repos/$full/rulesets?per_page=100")
    foreach ($body in Get-SkillsRulesetBodies $appId) {
        $found = $existing | Where-Object name -EQ $body.name | Select-Object -First 1
        if (-not $Cmdlet.ShouldProcess("$full ruleset '$($body.name)'", $(if ($found) { "update it" } else { "create it" }))) { continue }
        if ($found) { Invoke-GhApi "repos/$full/rulesets/$($found.id)" -Method PUT -Body $body | Out-Null }
        else { Invoke-GhApi "repos/$full/rulesets" -Method POST -Body $body | Out-Null }
        Write-Host "Set the ruleset '$($body.name)' on $full."
    }
}

# --- 4. The template repository --------------------------------------------

function Edit-OwnerNames([string]$Dir) {
    # Writes the organisation's team and skills repository where the reference repository names its owner.
    $teamRef = "$Org/$Team"
    $edits = @(
        @{ File = ".github/CODEOWNERS"; From = "@$SourceOwner"; To = "@$teamRef" }
        @{ File = ".github/merge-policy.yml"; From = "  - $SourceOwner"; To = "  - $teamRef" }
        @{ File = ".github/merge-policy.yml"; From = $SourceSkills; To = "$Org/$SkillsRepo" }
        @{ File = ".github/workflows/skills-sync.yml"; From = $SourceSkills; To = "$Org/$SkillsRepo" }
        @{ File = "scripts/setup-labels.ps1"; From = $SourceFactory; To = "$Org/$TemplateRepo" }
    )
    foreach ($edit in $edits) {
        $path = Join-Path $Dir $edit.File
        $text = Get-Content -Raw $path
        if (-not $text.Contains($edit.From)) { throw "$($edit.File) no longer contains '$($edit.From)'; update Edit-OwnerNames." }
        Set-Content -Path $path -Value $text.Replace($edit.From, $edit.To) -NoNewline -Encoding utf8NoBOM
    }

    # The README links the reference repository's own Project.
    $readme = Join-Path $Dir "README.md"
    $projectUrl = if ($ProjectNumber) { "https://github.com/orgs/$Org/projects/$ProjectNumber" } else { "https://github.com/orgs/$Org/projects" }
    $text = Get-Content -Raw $readme
    Set-Content -Path $readme -Value ($text -replace "https://github\.com/users/$([regex]::Escape($SourceOwner))/projects/\d+", $projectUrl) -NoNewline -Encoding utf8NoBOM

    # Anything else that still names the old owner, outside the synced skills and the reference-only files, is for a person to look at.
    $root = (Resolve-Path $Dir).Path
    $left = Get-ChildItem -Path $Dir -Recurse -File |
        Where-Object {
            $relative = [IO.Path]::GetRelativePath($root, $_.FullName) -replace '\\', '/'
            $relative -notmatch '^\.git/|^\.github/skills/' -and $relative -notin $ReferenceOnlyFiles
        } |
        Select-String -SimpleMatch $SourceOwner
    if ($left) { Write-Warning "Still names ${SourceOwner}; check these by hand:`n$($left -join "`n")" }
}

function Remove-ReferenceOnlyFiles([string]$Dir) {
    # The setup guide, this script and its tests stay in the reference repository: a copy goes stale as soon as the reference changes.
    foreach ($file in $ReferenceOnlyFiles) {
        $path = Join-Path $Dir $file
        if (Test-Path $path) { Remove-Item -Force $path }
    }
    $readme = Join-Path $Dir "docs/factory/README.md"
    $text = Get-Content -Raw $readme
    if (-not $text.Contains("](SETUP.md)")) { throw "docs/factory/README.md no longer links SETUP.md; update Remove-ReferenceOnlyFiles." }
    Set-Content -Path $readme -Value $text.Replace("](SETUP.md)", "](https://github.com/$SourceFactory/blob/master/docs/factory/SETUP.md)") -NoNewline -Encoding utf8NoBOM
}

function New-TemplateRepo {
    $full = "$Org/$TemplateRepo"
    if (Invoke-GhApi "repos/$full" -AllowNotFound) { Write-Host "$full exists; leaving it as it is (change it by pull request)."; return }
    if (-not $Cmdlet.ShouldProcess($full, "create it private from $SourceFactory master's files, with $Org's names, as a template")) { return }

    $work = New-WorkFolder $TemplateRepo
    Invoke-Gh @("repo", "clone", $SourceFactory, $work, "--", "--branch", "master", "--depth", "1") | Out-Null
    # Only the files: the reference repository's history stays behind.
    Remove-Item -Recurse -Force (Join-Path $work ".git")
    Edit-OwnerNames $work
    Remove-ReferenceOnlyFiles $work

    Invoke-Gh @("repo", "create", $full, "--private", "--description", "Template for factory repositories") | Out-Null
    Invoke-Git @("-C", $work, "init", "-q", "-b", "master")
    Invoke-Git @("-C", $work, "add", "-A")
    Invoke-Git @("-C", $work, "commit", "-q", "-m", "Factory files from $SourceFactory")
    Invoke-Git @("-C", $work, "push", "https://github.com/$full.git", "master:master")
    Invoke-GhApi "repos/$full" -Method PATCH -Body @{ is_template = $true } | Out-Null
    Write-Host "Created the template $full."
}

# --- 5. A new factory repository -------------------------------------------

function Get-UnregisteredWorkflows([string]$FullName, [string]$Branch = "master") {
    # The workflow files on the default branch that GitHub Actions does not list as workflows.
    $files = @(Invoke-GhApi "repos/$FullName/contents/.github/workflows?ref=$Branch" |
            Where-Object { $_.type -eq "file" -and $_.name -match '\.ya?ml$' } | ForEach-Object path)
    $registered = @((Invoke-GhApi "repos/$FullName/actions/workflows?per_page=100").workflows.path)
    return @($files | Where-Object { $_ -notin $registered })
}

function Register-Workflows([string]$FullName, [string]$Branch = "master") {
    # GitHub does not register the workflows in a repository's first commit, and both a repository made from
    # a template and the skills repository get them in their first commit. A commit on the default branch that
    # changes them registers them (found 30 November on ai-bids-agentic-sdlc). It has to come before a ruleset
    # applies, which blocks pushes.
    $missing = Get-UnregisteredWorkflows $FullName $Branch
    if (-not $missing) { Write-Host "All workflows in $FullName are registered."; return }

    $factory = @(Invoke-GhApi "repos/$FullName/properties/values") | Where-Object property_name -EQ $PropertyName
    if ($factory.value -eq "true") {
        Write-Warning "$FullName has workflows GitHub has not registered: $($missing -join ', '). The ruleset blocks a push to $Branch, so open a pull request that adds a trailing blank line to each, and check gh workflow list once it merges."
        return
    }
    if (-not $Cmdlet.ShouldProcess($FullName, "push a commit to $Branch that adds a trailing blank line to $($missing.Count) unregistered workflows")) { return }

    $work = New-WorkFolder "$($FullName.Split('/')[1])-workflows"
    Invoke-Gh @("repo", "clone", $FullName, $work, "--", "--branch", $Branch, "--depth", "1") | Out-Null
    foreach ($path in $missing) { [IO.File]::AppendAllText((Join-Path $work $path), "`n") }
    Invoke-Git (@("-C", $work, "add", "--") + $missing)
    Invoke-Git @("-C", $work, "commit", "-q", "-m", "Register the workflows`n`nGitHub does not register workflows that arrive in a repository's first commit; changing them on the default branch does.")
    Invoke-Git @("-C", $work, "push", "https://github.com/$FullName.git", "${Branch}:$Branch")

    foreach ($try in 1..24) {
        $missing = Get-UnregisteredWorkflows $FullName $Branch
        if (-not $missing) { Write-Host "Registered the workflows in $FullName."; return }
        Start-Sleep -Seconds 5
    }
    Write-Warning "$FullName still has unregistered workflows after two minutes: $($missing -join ', '). Check gh workflow list."
}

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

    if (-not $Cmdlet.ShouldProcess($full, "set $PropertyName, labels, security settings, secret and variable access, Project link")) { return }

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

    if ($ProjectNumber) {
        # Needs gh signed in with the project scope: gh auth refresh -s project
        Invoke-Gh @("project", "link", "$ProjectNumber", "--owner", $Org, "--repo", $full) | Out-Null
    }
    Write-Host "Set up $full."
}

# --- Run -------------------------------------------------------------------

Test-PersonSteps
Set-FactoryProperty
Set-OrgRuleset
New-SkillsRepo
Set-SkillsProtection
New-TemplateRepo
if ($Repo) { New-FactoryRepo }

Write-Host ""
Write-Host "Done. A person still checks, in the web page:"
Write-Host " - both Apps are installed on the new repositories (if they are installed on selected repositories only);"
Write-Host " - the Copilot cloud agent is allowed in them (if the Copilot policy names repositories)."
if ($Repo) {
    Write-Host "Then run ./scripts/check-setup.ps1 -Repo $Org/${Repo}: nothing may fail."
    Write-Host "Then check it works: gh workflow run skills-sync.yml --repo $Org/$Repo, and watch the merge gate merge"
    Write-Host "the sync pull request after the hold; then file one risk:low, route:agent ticket and watch it merge."
}
