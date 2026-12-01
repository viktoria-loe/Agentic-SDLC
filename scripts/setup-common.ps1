# Dot-sourced by setup-org.ps1. Reference-only:
# the factory repositories those scripts make do not get it.
#
# The functions read these from the script that loads them: $gh, $Cmdlet (that script's
# $PSCmdlet, for -WhatIf), $ReferenceOnlyFiles, $SourceFactory, $PropertyName, $RulesetName,
# $GitHubActionsAppId and $NoSecurityAddOns.
# Temporary files carry -WhatIf:$false, so a -WhatIf run can still read from the API.

function Test-Interactive {
    # A person at a console can be asked; an agent (input redirected, or pwsh -NonInteractive) cannot.
    if ([Console]::IsInputRedirected) { return $false }
    if ([Environment]::GetCommandLineArgs() -match '^-noni') { return $false }
    return [Environment]::UserInteractive
}

function Read-SetupValue {
    # A value passed as a parameter wins. Otherwise a person is asked, with the default offered;
    # an agent gets the default or, with none, a stop that names the parameter to pass.
    param([string]$Name, [string]$Value, [string]$Default, [string]$Question, [bool]$Interactive)
    if ($Value) { return $Value }
    if ($Interactive) {
        $prompt = if ($Default) { "$Question [$Default]" } else { $Question }
        $answer = "$(Read-Host $prompt)".Trim()
        if ($answer) { return $answer }
        if ($Default) { return $Default }
        throw "No answer for $Name."
    }
    if ($Default) { return $Default }
    throw "Pass -$($Name): $Question"
}

function Invoke-Gh([string[]]$GhArgs) {
    $WhatIfPreference = $false  # it reads or runs as told; the callers decide with ShouldProcess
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
    $WhatIfPreference = $false  # it reads or runs as told; the callers decide with ShouldProcess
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
    $WhatIfPreference = $false  # it reads or runs as told; the callers decide with ShouldProcess
    # Runs git with gh as the only credential helper, so a push never stops at a sign-in prompt.
    $helper = "!`"$($gh -replace '\\', '/')`" auth git-credential"
    & git -c credential.helper= -c "credential.helper=$helper" @GitArgs
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed" }
}

function New-WorkFolder([string]$Name) {
    $WhatIfPreference = $false  # it reads or runs as told; the callers decide with ShouldProcess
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

function Get-RulesetBody([switch]$Organisation) {
    # The default branch's rules, the same in both setups. In an organisation the ruleset belongs to the
    # organisation and applies where the custom property is true; on a personal account it is the repository's own.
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

    $conditions = @{ ref_name = @{ include = @("~DEFAULT_BRANCH"); exclude = @() } }
    if ($Organisation) {
        $conditions.repository_property = @{
            include = @(@{ name = $PropertyName; property_values = @("true"); source = "custom" })
            exclude = @()
        }
    }

    return @{
        name          = $RulesetName
        target        = "branch"
        enforcement   = "active"
        # Repository admins may merge a pull request without the checks (the one-maintainer escape hatch).
        bypass_actors = @(@{ actor_id = 5; actor_type = "RepositoryRole"; bypass_mode = "pull_request" })
        conditions    = $conditions
        rules         = $rules
    }
}

function Remove-ReferenceOnlyFiles([string]$Dir) {
    # The setup guide, the quirks register, the setup scripts and their tests stay in the reference repository: a copy goes
    # stale as soon as the reference changes, so the factory README links the reference's.
    foreach ($file in $ReferenceOnlyFiles) {
        $path = Join-Path $Dir $file
        if (Test-Path $path) { Remove-Item -Force $path }
    }
    $readme = Join-Path $Dir "docs/factory/README.md"
    $text = Get-Content -Raw $readme
    if (-not $text.Contains("](SETUP.md)")) { throw "docs/factory/README.md no longer links SETUP.md; update Remove-ReferenceOnlyFiles." }
    foreach ($file in $ReferenceOnlyFiles | Where-Object { $_ -like "docs/factory/*" }) {
        $name = Split-Path -Leaf $file
        $text = $text.Replace("]($name)", "](https://github.com/$SourceFactory/blob/master/$file)")
    }
    Set-Content -Path $readme -Value $text -NoNewline -Encoding utf8NoBOM
}

function Get-UnregisteredWorkflows([string]$FullName, [string]$Branch = "master") {
    $WhatIfPreference = $false  # reads only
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
