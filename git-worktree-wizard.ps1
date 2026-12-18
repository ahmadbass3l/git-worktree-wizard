$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'GitWorktreeWizard.psm1') -Force

function Confirm-WizardAction {
    param([string]$Description, [bool]$Destructive = $false)
    Write-Host "`n$Description"
    if ($Destructive) { Write-Warning 'This action can permanently delete files or Git references.' }
    return Read-YesNo 'Continue?' (-not $Destructive)
}

function Read-YesNo {
    param([string]$Prompt, [bool]$DefaultYes)
    $hint = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = Read-Host "$Prompt $hint"
        if ($null -eq $answer) { return $false }
        switch ($answer.Trim().ToLowerInvariant()) {
            '' { return $DefaultYes }
            { $_ -in 'y', 'yes' } { return $true }
            { $_ -in 'n', 'no' } { return $false }
            default { Write-Host 'Enter y or n.' }
        }
    }
}

function Read-WithDefault {
    param([string]$Prompt, [string]$Default)
    $value = Read-Host "$Prompt [$Default]"
    if ($null -eq $value) { throw 'Input ended. The action was cancelled.' }
    if ([string]::IsNullOrWhiteSpace($value)) { return $Default }
    return $value
}

function Read-Required {
    param([string]$Prompt)
    $value = Read-Host $Prompt
    if ([string]::IsNullOrWhiteSpace($value)) { throw 'Enter a value. The action was cancelled.' }
    return $value
}

function Get-Project {
    $path = Read-WithDefault 'Bare project root path' '.'
    $path = Resolve-WizardPath $path
    if (-not (Test-Path -LiteralPath (Join-Path $path '.bare'))) { throw "The project folder does not contain a .bare directory: $path" }
    return $path
}

function Read-ExistingWorktree {
    param([string]$DiscoveryPath, [string]$Prompt)
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git was not found in PATH.' }
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $output = @(& git -C $DiscoveryPath worktree list --porcelain -z 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        Write-Host "Cannot list worktrees in $DiscoveryPath. Enter a path instead."
        foreach ($line in $output) { Write-Host ([string]$line) }
        return Read-Required $Prompt
    }

    $worktrees = [System.Collections.Generic.List[object]]::new()
    $path = $null
    $branch = ''
    $bare = $false
    $prunable = $false
    foreach ($field in (($output -join "`n").Split([char]0))) {
        if ($field -eq '') {
            if ($path -and -not $bare -and -not $prunable -and (Test-Path -LiteralPath $path -PathType Container)) {
                $worktrees.Add([pscustomobject]@{ Path = $path; Branch = $branch })
            }
            $path = $null
            $branch = ''
            $bare = $false
            $prunable = $false
        } elseif ($field.StartsWith('worktree ')) {
            $path = Resolve-WizardPath $field.Substring(9)
        } elseif ($field -eq 'bare') {
            $bare = $true
        } elseif ($field -eq 'detached') {
            $branch = 'detached HEAD'
        } elseif ($field.StartsWith('branch refs/heads/')) {
            $branch = $field.Substring('branch refs/heads/'.Length)
        } elseif ($field -eq 'prunable' -or $field.StartsWith('prunable ')) {
            $prunable = $true
        }
    }
    if ($worktrees.Count -eq 0) {
        Write-Host 'No available worktrees found. Enter a path instead.'
        return Read-Required $Prompt
    }

    Write-Host 'Select a worktree:'
    for ($i = 0; $i -lt $worktrees.Count; $i++) {
        $item = $worktrees[$i]
        Write-Host (" {0}. {1} [{2}]" -f ($i + 1), $item.Path, $item.Branch)
    }
    $manual = $worktrees.Count + 1
    Write-Host " $manual. Enter a path"
    while ($true) {
        $answer = Read-Host 'Selection'
        if ($null -eq $answer) { throw 'Input ended. The action was cancelled.' }
        $number = 0
        if ([int]::TryParse($answer.Trim(), [ref]$number)) {
            if ($number -eq $manual) { return Read-Required $Prompt }
            if ($number -ge 1 -and $number -le $worktrees.Count) {
                return $worktrees[$number - 1].Path
            }
        }
        Write-Host 'Enter a valid selection.'
    }
}

function Read-Force {
    return Read-YesNo 'Use force? Git can delete uncommitted changes.' $false
}

$showMenu = $true
while ($true) {
    if ($showMenu) {
        Write-Host @'

Git worktree wizard
 1  Create a bare project and its first worktree
 2  Show worktrees, branches, and tags
 3  Fetch branches and tags. Prune remote-tracking references.
 4  Update a worktree with a fast-forward pull
 5  Create a branch and a worktree
 6  Create a worktree from an existing local branch
 7  Create a worktree from an existing remote branch
 8  Create a detached worktree for a tag
 9  Show submodule status
10  Initialize submodules in a worktree
11  Deinitialize submodules in a worktree
12  Push a branch and set its upstream
13  Remove a worktree
14  Delete a local branch
15  Delete a remote branch
16  Prune stale worktree metadata
17  Rename a worktree folder
 0  Exit
'@
        $showMenu = $false
    }
    $choice = Read-Host 'Choose an action (m: show menu, 0: exit)'
    if ($null -eq $choice -or $choice -eq '0') { break }
    if ($choice -ieq 'm') {
        $showMenu = $true
        continue
    }
    if ($choice -notmatch '^(?:[1-9]|1[0-7])$') {
        Write-Warning 'Choose an action number, or enter m to show the menu.'
        continue
    }
    Write-Host "`n--- Action $choice ---" -ForegroundColor Cyan
    try {
        switch ($choice) {
            '1' {
                $project = Resolve-WizardPath (Read-Required 'New project directory')
                $url = Read-Required 'Remote repository URL'
                if ($url -match '^https?://[^/]*@') {
                    throw 'HTTP URLs containing user information are not accepted; configure Git authentication separately.'
                }
                $base = Read-WithDefault 'Base branch' 'development'
                $folder = Read-WithDefault 'Base worktree folder' $base
                if (Confirm-WizardAction "Create $project, fetch $url and check out $base into ${folder}?") {
                    try { New-WizardProject $project $url $base $folder }
                    catch {
                        if (Test-Path -LiteralPath $project) { Write-Warning "Inspect the project directory before retrying: $project" }
                        throw
                    }
                }
            }
            '2' { Get-WizardState (Get-Project) }
            '3' {
                $project = Get-Project
                $remote = Read-WithDefault 'Remote name' 'origin'
                if (Confirm-WizardAction "Fetch, prune tracking refs and fetch tags from $remote in ${project}?") {
                    Update-WizardRemote $project $remote
                }
            }
            '4' {
                $path = Read-ExistingWorktree (Get-Location).Path 'Worktree path'
                if (Confirm-WizardAction "Fast-forward pull in ${path}?") { Update-WizardBase $path }
            }
            '5' {
                $project = Get-Project
                Get-WizardState $project
                $branch = Read-Required 'New branch name'
                $folder = Read-Required 'New worktree folder'
                $source = Read-Host 'Enter W to use the current commit in another worktree. Press Enter to select a branch, tag, or commit.'
                if ($source -ieq 'W') {
                    $other = Resolve-WizardPath (Read-ExistingWorktree (Get-Location).Path 'Existing worktree path')
                    $ref = @(& git -C $other rev-parse --verify 'HEAD^{commit}' 2>&1)
                } else {
                    $start = Read-Required 'Starting branch, tag reference, or commit'
                    if ($start.StartsWith('-')) { throw 'Starting reference cannot begin with a dash.' }
                    $ref = @(& git -C $project rev-parse --verify "$start^{commit}" 2>&1)
                }
                if ($LASTEXITCODE -ne 0) { throw "Cannot resolve starting commit: $($ref -join ' ')" }
                $sha = [string]$ref[-1]
                if (Confirm-WizardAction "Create branch $branch at $sha in worktree $folder under ${project}?") {
                    New-WizardWorktree $project $folder $branch $sha
                    Write-Host 'The new branch has no upstream. Select action 12 to push the branch and set its upstream.'
                }
            }
            '6' {
                $project = Get-Project
                Get-WizardState $project
                $branch = Read-Required 'Existing local branch'
                $folder = Read-Required 'Worktree folder'
                if (Confirm-WizardAction "Create a worktree in $folder for local branch $branch in ${project}?") {
                    Open-WizardBranch $project $folder $branch ''
                    Get-WizardState $project
                }
            }
            '7' {
                $project = Get-Project
                Get-WizardState $project
                $remote = Read-WithDefault 'Remote name' 'origin'
                $branch = Read-Required 'Branch name without remote prefix'
                $folder = Read-Required 'Worktree folder'
                if (Confirm-WizardAction "Create local $branch tracking $remote/$branch in $folder under ${project}?") {
                    Open-WizardBranch $project $folder $branch $remote
                    Get-WizardState $project
                }
            }
            '8' {
                $project = Get-Project
                Get-WizardState $project
                $tag = Read-Required 'Tag name'
                $folder = Read-Required 'Worktree folder'
                if (Confirm-WizardAction "Create a detached worktree in $folder for tag $tag in ${project}?") {
                    Open-WizardTag $project $folder $tag
                }
            }
            '9' { Get-WizardSubmoduleStatus (Read-ExistingWorktree (Get-Location).Path 'Worktree path') }
            '10' {
                $path = Read-ExistingWorktree (Get-Location).Path 'Worktree path'
                if (Confirm-WizardAction "Initialize submodules recursively in ${path}?") { Update-WizardSubmodules $path }
            }
            '11' {
                $path = Read-ExistingWorktree (Get-Location).Path 'Worktree path'
                Invoke-WizardGit $path @('status', '--short')
                Invoke-WizardGit $path @('submodule', 'foreach', '--recursive', 'git status --short')
                $force = Read-Force
                if (Confirm-WizardAction "Deinitialize all submodules in $path; force=${force}?" $true) {
                    Disable-WizardSubmodules $path $force
                }
            }
            '12' {
                $path = Read-ExistingWorktree (Get-Location).Path 'Worktree path'
                $remote = Read-WithDefault 'Remote name' 'origin'
                $branch = Read-Required 'Local branch name'
                if (Confirm-WizardAction "Push $branch to $remote from $path and set its upstream?") {
                    Publish-WizardBranch $path $remote $branch
                }
            }
            '13' {
                $project = Get-Project
                Get-WizardState $project
                $folder = Read-ExistingWorktree $project 'Worktree path or folder'
                $path = if ([System.IO.Path]::IsPathRooted($folder)) { $folder } else { Join-Path $project $folder }
                Invoke-WizardGit $path @('status', '--short')
                Invoke-WizardGit $path @('submodule', 'foreach', '--recursive', 'git status --short')
                $force = Read-Force
                if (Confirm-WizardAction "Remove worktree $path; force=${force}?" $true) {
                    Remove-WizardWorktree $project $folder $force
                }
            }
            '14' {
                $project = Get-Project
                Get-WizardState $project
                $branch = Read-Required 'Local branch'
                $base = Read-Required 'Comparison base (for checking unmerged branches)'
                if ($base.StartsWith('-') -or $branch.StartsWith('-')) { throw 'References cannot begin with a dash.' }
                Invoke-WizardGit $project @('check-ref-format', "refs/heads/$branch")
                $baseSha = @(& git -C $project rev-parse --verify "$base^{commit}" 2>&1)
                if ($LASTEXITCODE -ne 0) { throw "Cannot resolve comparison base: $($baseSha -join ' ')" }
                $branchSha = @(& git -C $project rev-parse --verify "refs/heads/$branch`^{commit}" 2>&1)
                if ($LASTEXITCODE -ne 0) { throw "Cannot resolve branch: $($branchSha -join ' ')" }
                $range = "$($baseSha[-1])..$($branchSha[-1])"
                $count = @(& git -C $project rev-list --count $range 2>&1)
                if ($LASTEXITCODE -ne 0 -or $count[-1] -notmatch '^\d+$') { throw "Cannot compare branch: $($count -join ' ')" }
                Write-Host "Commits on $branch not in ${base}: $($count[-1])"
                if ([int]$count[-1] -gt 0) { Invoke-WizardGit $project @('log', '--oneline', $range) }
                $force = Read-Force
                if ([int]$count[-1] -gt 0 -and -not $force) {
                    throw 'The branch has commits that are not in the selected base. Use force only if you want to delete the branch.'
                }
                if (Confirm-WizardAction "Delete local branch $branch in $project; force=${force}?" $true) {
                    Remove-WizardBranch $project $branch $force
                }
            }
            '15' {
                $project = Get-Project
                Get-WizardState $project
                $remote = Read-WithDefault 'Remote name' 'origin'
                $branch = Read-Required 'Remote branch name'
                if (Confirm-WizardAction "DELETE remote branch $branch from remote $remote in ${project}?" $true) {
                    Remove-WizardRemoteBranch $project $remote $branch
                }
            }
            '16' {
                $project = Get-Project
                Write-Warning 'Temporarily unavailable worktrees can appear stale. Pruning loses their staged index and breaks their worktree links. Lock intentionally offline worktrees first.'
                Get-WizardPrunePreview $project
                if (Confirm-WizardAction "Prune the stale worktree metadata shown above in ${project}?" $true) {
                    Invoke-WizardPrune $project
                }
            }
            '17' {
                $path = Resolve-WizardPath (Read-ExistingWorktree (Get-Location).Path 'Worktree path')
                $name = Read-Required 'New folder name'
                $destination = Get-WizardRenameDestination $path $name
                Write-Host 'Close terminals and applications using this worktree before renaming it.'
                if (Confirm-WizardAction "Rename worktree folder $path to ${destination}?") {
                    Rename-WizardWorktree $path $name
                    Write-Host "Worktree folder renamed to $destination. The branch name did not change."
                }
            }
        }
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    } finally {
        Write-Host "--- End of action $choice ---" -ForegroundColor Cyan
    }
}
