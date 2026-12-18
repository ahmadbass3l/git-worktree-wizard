$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\GitWorktreeWizard.psm1') -Force

function Assert($Condition, $Message) {
    if (-not $Condition) { throw $Message }
}

$root = Join-Path ([System.IO.Path]::GetTempPath()) ("wizard test " + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
try {
    $remote = Join-Path $root 'remote.git'
    $seed = Join-Path $root 'seed'
    $project = Join-Path $root 'project'
    git init --bare $remote | Out-Null
    git init -b development $seed | Out-Null
    git -C $seed config user.name 'Wizard Test'
    git -C $seed config user.email 'wizard@example.invalid'
    Set-Content -LiteralPath (Join-Path $seed 'file.txt') -Value 'test'
    git -C $seed add file.txt
    git -C $seed commit -m initial | Out-Null
    git -C $seed remote add origin $remote
    git -C $seed push -u origin development 2>&1 | Out-Null
    git --git-dir $remote symbolic-ref HEAD refs/heads/development
    Push-Location $root
    try { New-WizardProject -ProjectPath 'relative project' -RepoUrl $remote -BaseBranch development -WorktreeFolder 'base' }
    finally { Pop-Location }
    Assert (Test-Path -LiteralPath (Join-Path $root 'relative project\.git')) 'Relative project path was resolved incorrectly'
    New-WizardProject -ProjectPath $project -RepoUrl $remote -BaseBranch development -WorktreeFolder 'development-current'
    $base = Join-Path $project 'development-current'
    $gitOutput = @(Invoke-WizardGit -WorkingDirectory $project -Arguments @('rev-parse', '--is-bare-repository'))
    Assert ($gitOutput.Count -eq 1 -and $gitOutput[0] -eq 'true') 'Git output was not sent to the PowerShell success stream'
    $gitErrorOutput = [System.Collections.Generic.List[string]]::new()
    $gitFailed = $false
    try {
        Invoke-WizardGit -WorkingDirectory $project -Arguments @('rev-parse', '--verify', 'refs/heads/nonexistent') |
            ForEach-Object { $gitErrorOutput.Add($_) }
    } catch { $gitFailed = $true }
    Assert ($gitFailed -and $gitErrorOutput.Count -gt 0) 'Git diagnostics or failure status were lost'
    Assert (Test-Path -LiteralPath (Join-Path $project '.bare')) 'Bare repository missing'
    Assert ((git -C $base rev-parse --abbrev-ref '@{upstream}') -eq 'origin/development') 'Base upstream incorrect'
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $project '.git'))
    Assert ($bytes[0] -eq 103) '.git pointer has a BOM'
    New-WizardWorktree -ProjectPath $project -Folder 'work tree' -Branch 'feature/test' -StartRef development
    $worktree = Join-Path $project 'work tree'
    Assert ((git -C $worktree branch --show-current) -eq 'feature/test') 'Incorrect branch'
    git -C $worktree rev-parse --abbrev-ref '@{upstream}' 2>&1 | Out-Null
    Assert ($LASTEXITCODE -ne 0) 'New branch unexpectedly has an upstream'
    $failure = $false
    try { New-WizardWorktree -ProjectPath $project -Folder 'work tree' -Branch 'feature/other' -StartRef development } catch { $failure = $true }
    Assert $failure 'Existing worktree was not refused'
    Publish-WizardBranch -WorktreePath $worktree -Remote origin -Branch 'feature/test'
    Assert ((git -C $worktree rev-parse --abbrev-ref '@{upstream}') -eq 'origin/feature/test') 'Published upstream incorrect'
    Remove-WizardWorktree -ProjectPath $project -Folder 'work tree' -Force $false
    Remove-WizardBranch -ProjectPath $project -Branch 'feature/test' -Force $false
    Open-WizardBranch -ProjectPath $project -Folder 'remote branch' -Branch 'feature/test' -Remote origin
    $opened = Join-Path $project 'remote branch'
    Assert ((git -C $opened rev-parse --abbrev-ref '@{upstream}') -eq 'origin/feature/test') 'Remote upstream incorrect'
    git -C $base tag v1
    Open-WizardTag -ProjectPath $project -Folder 'tag checkout' -Tag v1
    git -C (Join-Path $project 'tag checkout') symbolic-ref -q HEAD 2>&1 | Out-Null
    Assert ($LASTEXITCODE -ne 0) 'Tag is not detached'

    Set-Content -LiteralPath (Join-Path $opened 'file.txt') -Value 'uncommitted'
    $failure = $false
    try { Remove-WizardWorktree -ProjectPath $project -Folder 'remote branch' -Force $false } catch { $failure = $true }
    Assert $failure 'Dirty worktree was removed without force'
    Assert (Test-Path -LiteralPath (Join-Path $opened 'file.txt')) 'Dirty worktree disappeared'

    $app = Join-Path $PSScriptRoot '..\git-worktree-wizard.ps1'
    $shell = (Get-Process -Id $PID).Path
    $compactOutput = @('2', $project, '2', $project, '0') | & $shell -NoProfile -File $app | Out-String
    Assert ([regex]::Matches($compactOutput, 'Git worktree wizard').Count -eq 1) 'The menu repeated after an action'
    Assert ([regex]::Matches($compactOutput, 'End of action 2').Count -eq 2) 'Action results were not clearly separated'
    $actionStart = $compactOutput.IndexOf('--- Action 2 ---')
    $resultPosition = $compactOutput.IndexOf('development-current', $actionStart)
    $actionEnd = $compactOutput.IndexOf('--- End of action 2 ---', $actionStart)
    Assert ($resultPosition -gt $actionStart -and $resultPosition -lt $actionEnd) 'Git output was not inside the action markers'
    $expandedOutput = @('2', $project, 'm', '0') | & $shell -NoProfile -File $app | Out-String
    Assert ([regex]::Matches($expandedOutput, 'Git worktree wizard').Count -eq 2) 'The menu did not expand on request'
    $unicodeFolder = 'worktree ' + [char]0x00E4
    New-WizardWorktree -ProjectPath $project -Folder $unicodeFolder -Branch 'feature/unicode' -StartRef development
    $unicodePath = Join-Path $project $unicodeFolder
    New-WizardWorktree -ProjectPath $project -Folder 'missing worktree' -Branch 'feature/missing' -StartRef development
    Remove-Item -LiteralPath (Join-Path $project 'missing worktree') -Recurse -Force
    Push-Location $base
    try { $choicesOutput = @('4', '999', '1', 'n', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($choicesOutput.Contains('Select a worktree')) 'Worktree choices were not shown'
    Assert ($choicesOutput.Contains('Enter a valid selection')) 'Invalid selection was not rejected'
    Assert ($choicesOutput.Contains("Fast-forward pull in ${base}?")) 'Selection used the wrong worktree'
    Assert ($choicesOutput.Contains($unicodePath)) 'Worktree with a non-ASCII path was not listed'
    Assert (-not $choicesOutput.Contains('missing worktree')) 'Missing worktree was offered'
    Assert (-not $choicesOutput.Contains((Join-Path $project '.bare'))) 'Bare repository was offered'
    Push-Location $project
    try { $manualChoiceOutput = @('4', '5', $base, 'n', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($manualChoiceOutput.Contains("Fast-forward pull in ${base}?")) 'Manual choice did not use the entered path'
    Push-Location $root
    try { $manualOutput = @('4', $base, 'n', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($manualOutput.Contains("Fast-forward pull in ${base}?")) 'Manual fallback failed outside a Git project'
    Push-Location (Join-Path $root 'relative project\base')
    try { $removeOutput = @('13', $project, '1', 'n', 'n', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($removeOutput.Contains("Remove worktree $base")) 'Removal did not use the selected project'
    Assert (Test-Path -LiteralPath $base) 'Declined removal deleted a worktree'
    Push-Location $project
    try { $defaultProjectOutput = @('2', '', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($defaultProjectOutput -match 'development-current') 'Blank project path did not use the current directory'
    Assert ($defaultProjectOutput -notmatch 'ERROR:') 'Default project path failed'
    Assert ($defaultProjectOutput.Contains('Create a worktree from an existing local branch')) 'Local branch menu label is unclear'
    $fetchOutput = @('3', $project, 'origin', '', '0') | & $shell -NoProfile -File $app | Out-String
    Assert ($fetchOutput.Contains("Fetch, prune tracking refs and fetch tags from origin in ${project}?")) 'Fetch prompt omitted the project path'
    Assert ($fetchOutput -notmatch 'ERROR:') 'Fetch failed'
    Push-Location $root
    try { @('5', $project, 'feature/from-head', 'wizard-head', 'W', $base, '', '0') | & $shell -NoProfile -File $app | Out-Null }
    finally { Pop-Location }
    $fromHead = Join-Path $project 'wizard-head'
    Assert (Test-Path -LiteralPath $fromHead) 'Wizard did not create worktree from another HEAD'
    Assert ((git -C $fromHead rev-parse HEAD) -eq (git -C $base rev-parse HEAD)) 'Worktree uses the wrong starting commit'
    Push-Location $root
    try { @('12', $fromHead, '', 'feature/from-head', 'n', '0') | & $shell -NoProfile -File $app | Out-Null }
    finally { Pop-Location }
    git --git-dir $remote show-ref --verify --quiet refs/heads/feature/from-head
    Assert ($LASTEXITCODE -ne 0) 'Declined push modified the remote'
    Remove-WizardWorktree -ProjectPath $project -Folder 'wizard-head' -Force $false
    @('6', $project, 'feature/from-head', 'reopened', 'YES', '0') | & $shell -NoProfile -File $app | Out-Null
    $reopened = Join-Path $project 'reopened'
    Assert ((git -C $reopened branch --show-current) -eq 'feature/from-head') 'Wizard did not reopen local branch'
    git -C $reopened config user.name 'Wizard Test'
    git -C $reopened config user.email 'wizard@example.invalid'
    Set-Content -LiteralPath (Join-Path $reopened 'new.txt') -Value 'unmerged'
    git -C $reopened add new.txt
    git -C $reopened commit -m 'unmerged commit' | Out-Null
    Remove-WizardWorktree -ProjectPath $project -Folder 'reopened' -Force $false
    @('14', $project, 'feature/from-head', 'development', '', '0') | & $shell -NoProfile -File $app | Out-Null
    git -C $project show-ref --verify --quiet refs/heads/feature/from-head
    Assert ($LASTEXITCODE -eq 0) 'Unmerged branch was deleted without force'
    @('14', $project, 'feature/from-head', 'development', 'y', 'y', '0') | & $shell -NoProfile -File $app | Out-Null
    git -C $project show-ref --verify --quiet refs/heads/feature/from-head
    Assert ($LASTEXITCODE -ne 0) 'Confirmed forced branch deletion failed'
    $deleteOutput = @('15', $project, '', 'feature/test', '', '0') | & $shell -NoProfile -File $app | Out-String
    Assert ($deleteOutput.Contains("DELETE remote branch feature/test from remote origin in ${project}?")) 'Delete prompt omitted the target'
    git --git-dir $remote show-ref --verify --quiet refs/heads/feature/test
    Assert ($LASTEXITCODE -eq 0) 'Declined remote deletion still deleted the branch'
    @('15', $project, '', 'feature/test', 'invalid', 'Y', '0') | & $shell -NoProfile -File $app | Out-Null
    git --git-dir $remote show-ref --verify --quiet refs/heads/feature/test
    Assert ($LASTEXITCODE -ne 0) 'Confirmed remote deletion did not delete the branch'
    Assert (Test-Path -LiteralPath (Join-Path $opened 'file.txt')) 'Remote deletion changed the local worktree'

    New-WizardWorktree -ProjectPath $project -Folder 'stale' -Branch 'feature/stale' -StartRef development
    $stale = Join-Path $project 'stale'
    Remove-Item -LiteralPath $stale -Recurse -Force
    $before = @(git -C $project worktree list --porcelain)
    Get-WizardPrunePreview -ProjectPath $project
    $after = @(git -C $project worktree list --porcelain)
    Assert (($before -join "`n") -eq ($after -join "`n")) 'Prune preview changed worktree metadata'
    Invoke-WizardPrune -ProjectPath $project
    $after = @(git -C $project worktree list --porcelain)
    Assert (-not (($after -join "`n").Contains('feature/stale'))) 'Prune did not remove stale metadata'

    Remove-WizardWorktree -ProjectPath $project -Folder 'remote branch' -Force $true
    Assert (-not (Test-Path -LiteralPath $opened)) 'Forced removal failed'

    New-WizardWorktree -ProjectPath $project -Folder 'rename original' -Branch 'feature/rename' -StartRef development
    $renameSource = Join-Path $project 'rename original'
    $renameDestination = Join-Path $project 'renamed folder'
    Set-Content -LiteralPath (Join-Path $renameSource 'file.txt') -Value 'staged change'
    git -C $renameSource add file.txt
    Set-Content -LiteralPath (Join-Path $renameSource 'untracked.txt') -Value 'untracked change'
    $failure = $false
    try { Rename-WizardWorktree $renameSource 'development-current' } catch { $failure = $true }
    Assert ($failure -and (Test-Path -LiteralPath $renameSource)) 'Existing destination was not refused'
    $failure = $false
    try { Rename-WizardWorktree $renameSource '..\outside' } catch { $failure = $true }
    Assert ($failure -and (Test-Path -LiteralPath $renameSource)) 'A path was accepted as a folder name'
    Push-Location $project
    try { $selectedRename = @('17', '1', 'new base name', 'n', '0') | & $shell -NoProfile -File $app | Out-String }
    finally { Pop-Location }
    Assert ($selectedRename.Contains("Rename worktree folder $base to")) 'Rename did not use the selected worktree'
    Assert (Test-Path -LiteralPath $base) 'Declined selected rename moved the worktree'
    Push-Location $root
    try {
        $declinedRename = @('17', $renameSource, 'renamed folder', 'n', '0') | & $shell -NoProfile -File $app | Out-String
        Assert ($declinedRename.Contains("Rename worktree folder $renameSource to ${renameDestination}?")) 'Rename prompt omitted its paths'
        Assert (Test-Path -LiteralPath $renameSource) 'Declined rename moved the worktree'
        $renameOutput = @('17', $renameSource, 'renamed folder', '', '0') | & $shell -NoProfile -File $app | Out-String
    } finally { Pop-Location }
    Assert ($renameOutput -notmatch 'ERROR:') "Wizard rename failed: $renameOutput"
    Assert ((Test-Path -LiteralPath $renameDestination) -and -not (Test-Path -LiteralPath $renameSource)) 'Worktree folder was not renamed'
    Assert ((git -C $renameDestination branch --show-current) -eq 'feature/rename') 'Rename changed the branch'
    Assert (((git -C $renameDestination status --porcelain) -join "`n") -match 'M  file.txt') 'Rename lost staged changes'
    Assert (Test-Path -LiteralPath (Join-Path $renameDestination 'untracked.txt')) 'Rename lost untracked files'
    Assert (((git -C $project worktree list --porcelain) -join "`n").Contains(($renameDestination -replace '\\', '/'))) 'Git metadata did not record the renamed folder'

    $regularWorktree = Join-Path $root 'regular checkout'
    git -C $seed worktree add -b feature/regular $regularWorktree development 2>&1 | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'Failed to create regular-clone worktree fixture'
    Rename-WizardWorktree $regularWorktree 'regular renamed'
    Assert ((git -C (Join-Path $root 'regular renamed') branch --show-current) -eq 'feature/regular') 'Rename failed for a regular clone'

    $module = Join-Path $root 'submodule source'
    git init -b development $module | Out-Null
    git -C $module config user.name 'Wizard Test'
    git -C $module config user.email 'wizard@example.invalid'
    Set-Content -LiteralPath (Join-Path $module 'module.txt') -Value 'module'
    git -C $module add module.txt
    git -C $module commit -m initial | Out-Null
    git -C $seed -c protocol.file.allow=always submodule add $module dependency 2>&1 | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'Failed to create submodule fixture'
    git -C $seed commit -m 'add submodule' | Out-Null
    git -C $seed push origin development 2>&1 | Out-Null
    Assert ($LASTEXITCODE -eq 0) 'Failed to update local remote fixture'
    Update-WizardRemote -ProjectPath $project -Remote origin
    New-WizardWorktree -ProjectPath $project -Folder 'with submodule' -Branch 'feature/submodule' -StartRef 'origin/development'
    $subWorktree = Join-Path $project 'with submodule'
    $oldProtocol = $env:GIT_ALLOW_PROTOCOL
    try {
        $env:GIT_ALLOW_PROTOCOL = 'file'
        Update-WizardSubmodules -WorktreePath $subWorktree
    } finally { $env:GIT_ALLOW_PROTOCOL = $oldProtocol }
    Assert (Test-Path -LiteralPath (Join-Path $subWorktree 'dependency\module.txt')) 'Submodule was not initialized'
    $failure = $false
    try { Rename-WizardWorktree $subWorktree 'submodule renamed' } catch { $failure = $true }
    Assert ($failure -and (Test-Path -LiteralPath (Join-Path $subWorktree 'dependency\module.txt'))) 'Worktree containing a submodule was moved'
    Get-WizardSubmoduleStatus -WorktreePath $subWorktree
    Disable-WizardSubmodules -WorktreePath $subWorktree -Force $false
    Assert (-not (Test-Path -LiteralPath (Join-Path $subWorktree 'dependency\module.txt'))) 'Submodule was not deinitialized'
    Write-Host 'All tests passed.'
}
finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
