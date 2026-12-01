#Requires -Version 7
<#
.SYNOPSIS
Sets up a new factory repository on a personal account: the agent's half of
docs/factory/SETUP.md, version A.

.DESCRIPTION
A person runs it from a clone of the reference repository and is asked for
anything not passed, with a default offered: press Enter to reuse the
reference's Apps, Project and skills, as ai-bids-agentic-sdlc did. An agent
passes every value as a parameter; it is never asked, and if a value has no
default it stops and names the parameter to pass.

The person steps (App keys, tokens, secrets) stay with the person: the script
creates the empty repository, then checks the four secrets and, if any is
missing, lists exactly what to do. A person can do it and press Enter; an
agent's run stops (exit 2) and is run again once the person has.

Then, skipping anything already done: the Project copied and linked, the
factory files pushed with the owner's names, the commit that registers the
workflows, labels, variables, security settings and the master ruleset. It
ends by running check-setup.ps1, whose result is the script's.

Run it with -WhatIf first: it reads everything and changes nothing.

Its tests are in scripts/tests/setup-personal.tests.ps1.

.EXAMPLE
./scripts/setup-personal.ps1
A person: asked for the repository's name, and the rest with defaults.

.EXAMPLE
./scripts/setup-personal.ps1 -Repo next-product -Visibility public -WhatIf
An agent: everything else defaults from the reference repository.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    # The new repository's name, without the owner.
    [string]$Repo,
    # Public or private. A private repository on a personal account needs GitHub Pro for the ruleset,
    # and has no dependency review or CodeQL: -NoSecurityAddOns is then set for you.
    [string]$Visibility,
    # The shared skills repository, owner/name. Defaults to the reference's.
    [string]$SkillsRepo,
    # The factory Project to copy, owner/number. Defaults to the one the reference's README links.
    [string]$CopyProjectFrom,
    # The two Apps' client IDs and the reviewer App's slug. Default to the reference's, so the Apps are reused.
    [string]$FactoryAppClientId,
    [string]$ReviewerAppClientId,
    [string]$ReviewerAppSlug,
    # Where the factory's files come from.
    [string]$SourceFactory = "viktoria-loe/Agentic-SDLC",
    [switch]$NoSecurityAddOns
)

$ErrorActionPreference = "Stop"
$script:Cmdlet = $PSCmdlet
$gh = (Get-Command gh -ErrorAction SilentlyContinue)?.Source ?? "C:\Program Files\GitHub CLI\gh.exe"
$SourceOwner = $SourceFactory.Split("/")[0]
$RulesetName = "master"
$PropertyName = "factory"
$GitHubActionsAppId = 15368
$Secrets = "FACTORY_APP_PRIVATE_KEY", "REVIEWER_APP_PRIVATE_KEY", "COPILOT_ASSIGN_TOKEN", "COPILOT_REVIEW_TOKEN"

. (Join-Path $PSScriptRoot "setup-common.ps1")
# The same list setup-org.ps1 keeps; read from it so there is one.
$ReferenceOnlyFiles = @([regex]::Matches((Get-Content -Raw (Join-Path $PSScriptRoot "setup-org.ps1") | Select-String '(?m)^\$ReferenceOnlyFiles\s*=.*$').Matches[0].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })

# --- Decisions (tested in scripts/tests/setup-personal.tests.ps1) -------------

function Get-ProjectFromReadme([string]$Text) {
    if ($Text -match 'https://github\.com/users/([^/\s)]+)/projects/(\d+)') { return [pscustomobject]@{ Owner = $Matches[1]; Number = [int]$Matches[2] } }
    return $null
}

function Edit-PersonalOwnerNames {
    # Writes the new owner, repository, skills repository and Project into the five places the reference names its own.
    param([string]$Dir, [string]$Owner, [string]$Repo, [string]$SkillsRepo, [int]$ProjectNumber)
    $edits = @(
        @{ File = ".github/CODEOWNERS"; From = "@$SourceOwner"; To = "@$Owner" }
        @{ File = ".github/merge-policy.yml"; From = $SourceSkills; To = $SkillsRepo }
        @{ File = ".github/merge-policy.yml"; From = "  - $SourceOwner"; To = "  - $Owner" }
        @{ File = ".github/workflows/skills-sync.yml"; From = $SourceSkills; To = $SkillsRepo }
        @{ File = "scripts/setup-labels.ps1"; From = $SourceFactory; To = "$Owner/$Repo" }
    )
    foreach ($edit in $edits) {
        $path = Join-Path $Dir $edit.File
        $text = Get-Content -Raw $path
        if (-not $text.Contains($edit.From)) { throw "$($edit.File) no longer contains '$($edit.From)'; update Edit-PersonalOwnerNames." }
        Set-Content -Path $path -Value $text.Replace($edit.From, $edit.To) -NoNewline -Encoding utf8NoBOM
    }
    $readme = Join-Path $Dir "README.md"
    $text = Get-Content -Raw $readme
    Set-Content -Path $readme -Value ($text -replace 'https://github\.com/users/[^/\s)]+/projects/\d+', "https://github.com/users/$Owner/projects/$ProjectNumber") -NoNewline -Encoding utf8NoBOM
}

function Get-PersonSteps([string[]]$Have, [string]$FullName) {
    # What the person still has to do, as steps they can follow; empty when the secrets are all there.
    $missing = @($Secrets | Where-Object { $_ -notin $Have })
    if (-not $missing) { return @() }
    $steps = @(
        "In GitHub, for $($FullName):"
        "  - add $FullName to both Apps' installations (factory App and reviewer App), and to the assign token's repository access"
        "  - Copilot: the cloud agent allowed for $FullName"
        "Then set these secrets yourself (never paste them into chat):"
    )
    foreach ($name in $missing) {
        if ($name -like "*PRIVATE_KEY") { $steps += "  Get-Content -Raw <the App's .pem> | gh secret set $name --repo $FullName" }
        else { $steps += "  gh secret set $name --repo $FullName" }
    }
    $steps += "A new App key: the App's settings, Credentials, Key pairs, New key. Reusing a token: add $FullName to its repository access; regenerating it turns the old value off everywhere."
    return $steps
}

# --- The steps ---------------------------------------------------------------------

function Get-Variable-FromReference([string]$Name) {
    $variable = Invoke-GhApi "repos/$SourceFactory/actions/variables/$Name" -AllowNotFound
    return $variable.value
}

function Invoke-Setup {
    $interactive = Test-Interactive
    $owner = (Invoke-GhApi "user").login
    $reference = Invoke-GhApi "repos/$SourceFactory"
    $script:SourceSkills = ((Get-Content -Raw (Join-Path $PSScriptRoot "../.github/merge-policy.yml")) -split "`n" | Where-Object { $_ -match '^skills_repository:' } | Select-Object -First 1) -replace '^skills_repository:\s*', '' -replace '\s+#.*$', ''
    $script:SourceSkills = $SourceSkills.Trim()
    $sourceProject = Get-ProjectFromReadme (Get-Content -Raw (Join-Path $PSScriptRoot "../README.md"))

    $name = Read-SetupValue -Name Repo -Value $Repo -Question "Name of the new repository (under $owner)?" -Interactive $interactive
    $full = "$owner/$name"
    $visibility = Read-SetupValue -Name Visibility -Value $Visibility -Default "public" -Question "public or private?" -Interactive $interactive
    if ($visibility -notin "public", "private") { throw "Visibility is public or private, not $visibility." }
    $script:NoSecurityAddOns = $NoSecurityAddOns -or $visibility -eq "private"
    $skills = Read-SetupValue -Name SkillsRepo -Value $SkillsRepo -Default $SourceSkills -Question "Shared skills repository?" -Interactive $interactive
    $projectFrom = Read-SetupValue -Name CopyProjectFrom -Value $CopyProjectFrom -Default $(if ($sourceProject) { "$($sourceProject.Owner)/$($sourceProject.Number)" }) -Question "Factory Project to copy (owner/number)?" -Interactive $interactive
    $variables = [ordered]@{
        FACTORY_APP_CLIENT_ID  = Read-SetupValue -Name FactoryAppClientId -Value $FactoryAppClientId -Default (Get-Variable-FromReference FACTORY_APP_CLIENT_ID) -Question "Factory App client ID?" -Interactive $interactive
        REVIEWER_APP_CLIENT_ID = Read-SetupValue -Name ReviewerAppClientId -Value $ReviewerAppClientId -Default (Get-Variable-FromReference REVIEWER_APP_CLIENT_ID) -Question "Reviewer App client ID?" -Interactive $interactive
        REVIEWER_APP_SLUG      = Read-SetupValue -Name ReviewerAppSlug -Value $ReviewerAppSlug -Default (Get-Variable-FromReference REVIEWER_APP_SLUG) -Question "Reviewer App slug?" -Interactive $interactive
    }
    Write-Host "Setting up $full ($visibility) from $SourceFactory, skills from $skills, Project copied from $projectFrom."

    # Before anything is created: what this account and gh can do.
    if ((Invoke-GhApi "user").type -ne "User") { throw "Signed in as an organisation account; use setup-org.ps1." }
    if (-not (Invoke-GhApi "repos/$skills" -AllowNotFound)) { throw "$skills does not exist. Set up the skills repository first (SETUP.md, version A, agent step 1)." }
    $scopes = "$(& $gh auth status 2>&1)"
    foreach ($scope in "repo", "workflow", "project") { if ($scopes -notmatch "'$scope'") { throw "gh needs the $scope scope: gh auth refresh -s $scope" } }

    # 1. The empty repository, so the person has something to install the Apps on.
    $repository = Invoke-GhApi "repos/$full" -AllowNotFound
    if (-not $repository) {
        if (-not $Cmdlet.ShouldProcess($full, "create it, $visibility and empty")) { Write-Host "The rest needs $full to exist."; return }
        Invoke-Gh @("repo", "create", $full, "--$visibility", "--description", "A factory repository") | Out-Null
        Write-Host "Created $full."
    }

    # 2. The person steps.
    while ($true) {
        $have = @((Invoke-GhApi "repos/$full/actions/secrets?per_page=100").secrets.name)
        $steps = Get-PersonSteps -Have $have -FullName $full
        if (-not $steps) { Write-Host "Person steps found: all $($Secrets.Count) secrets are set."; break }
        Write-Host ""; Write-Host "A person needs to do these first:"; $steps | ForEach-Object { Write-Host $_ }; Write-Host ""
        if (-not $interactive) { Write-Host "Run this again once they are done."; $script:Result = 2; return }
        Read-Host "Press Enter once they are done" | Out-Null
    }

    # 3. The Project: copied first, so the README can link it.
    $owned, $number = $projectFrom.Split("/")
    $linked = & $gh api graphql -f query="query{repository(owner:`"$owner`",name:`"$name`"){projectsV2(first:5){nodes{number}}}}" --jq '.data.repository.projectsV2.nodes[0].number'
    $projectNumber = [int]"0$linked"
    $alreadyLinked = [bool]$projectNumber
    if (-not $projectNumber -and $Cmdlet.ShouldProcess("Project $projectFrom", "copy it as '$name' for $owner")) {
        $projectNumber = [int](Invoke-Gh @("project", "copy", $number, "--source-owner", $owned, "--target-owner", $owner, "--title", $name, "--format", "json", "--jq", ".number"))
        Write-Host "Copied the Project as number $projectNumber."
    }

    # 4. The factory's files, with this owner's names, then the commit that registers the workflows.
    if (-not (Invoke-GhApi "repos/$full/branches/master" -AllowNotFound)) {
        if ($Cmdlet.ShouldProcess($full, "push $SourceFactory master's files to master, with $owner's names")) {
            $work = New-WorkFolder $name
            Invoke-Gh @("repo", "clone", $SourceFactory, $work, "--", "--branch", "master", "--depth", "1") | Out-Null
            Remove-Item -Recurse -Force (Join-Path $work ".git")
            Remove-ReferenceOnlyFiles $work
            Edit-PersonalOwnerNames -Dir $work -Owner $owner -Repo $name -SkillsRepo $skills -ProjectNumber $projectNumber
            Invoke-Git @("-C", $work, "init", "-q", "-b", "master")
            Invoke-Git @("-C", $work, "add", "-A")
            Invoke-Git @("-C", $work, "commit", "-q", "-m", "Factory files from $SourceFactory")
            Invoke-Git @("-C", $work, "push", "https://github.com/$full.git", "master:master")
            Write-Host "Pushed the factory files."
        }
    }
    if (Invoke-GhApi "repos/$full/branches/master" -AllowNotFound) { Register-Workflows $full "master" }

    if ($projectNumber -and -not $alreadyLinked -and $Cmdlet.ShouldProcess($full, "link Project $projectNumber")) {
        & $gh project link $projectNumber --owner $owner --repo $full 2>$null | Out-Null
    }

    # 5. Labels and variables.
    if ($Cmdlet.ShouldProcess($full, "create or update the factory labels")) { & (Join-Path $PSScriptRoot "setup-labels.ps1") -Repo $full | Out-Null }
    $haveVariables = @((Invoke-GhApi "repos/$full/actions/variables?per_page=30").variables.name)
    foreach ($key in $variables.Keys) {
        if ($key -in $haveVariables) { continue }
        if (-not $variables[$key]) { throw "No value for ${key}: pass it, or set it on $SourceFactory to reuse." }
        if ($Cmdlet.ShouldProcess($full, "set the variable $key")) { Invoke-Gh @("variable", "set", $key, "--repo", $full, "--body", $variables[$key]) | Out-Null }
    }

    # 6. Settings and the ruleset, last, because the ruleset blocks pushes to master.
    if ($Cmdlet.ShouldProcess($full, "set the security settings and the workflow token's default")) {
        Invoke-GhApi "repos/$full/actions/permissions/workflow" -Method PUT -Body @{ default_workflow_permissions = "read"; can_approve_pull_request_reviews = $false } | Out-Null
        Invoke-GhApi "repos/$full/vulnerability-alerts" -Method PUT | Out-Null
        Invoke-GhApi "repos/$full/automated-security-fixes" -Method PUT | Out-Null
        if (-not $NoSecurityAddOns) {
            Invoke-GhApi "repos/$full" -Method PATCH -Body @{ security_and_analysis = @{ secret_scanning = @{ status = "enabled" }; secret_scanning_push_protection = @{ status = "enabled" } } } | Out-Null
            Invoke-GhApi "repos/$full/code-scanning/default-setup" -Method PATCH -Body @{ state = "configured" } | Out-Null
        }
    }
    $rulesets = @(Invoke-GhApi "repos/$full/rulesets?per_page=100" -AllowNotFound)
    if (-not ($rulesets | Where-Object name -EQ $RulesetName) -and $Cmdlet.ShouldProcess($full, "create the master ruleset")) {
        Invoke-GhApi "repos/$full/rulesets" -Method POST -Body (Get-RulesetBody) | Out-Null
        Write-Host "Created the master ruleset."
    }

    # 7. Check it: the script's result is the check's. The check only reads, so it runs under -WhatIf too.
    $WhatIfPreference = $false
    Write-Host ""
    & (Join-Path $PSScriptRoot "check-setup.ps1") -Repo $full
    $result = $LASTEXITCODE
    Write-Host ""
    Write-Host "A person still turns on the Project's auto-add in the web page: Workflows, Auto-add to project, $full, filter is:issue,pr is:open."
    Write-Host "Then the real check: file a one-line risk:low, route:agent ticket, triage it to status:ready, and watch it merge."
    $script:Result = $result
}

# --- Run -----------------------------------------------------------------------

$script:Result = 0
Invoke-Setup
exit $script:Result
