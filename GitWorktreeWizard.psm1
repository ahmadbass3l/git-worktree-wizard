function Invoke-WizardGit {
    param([string]$WorkingDirectory, [string[]]$Arguments)
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'Git was not found in PATH.' }
    $WorkingDirectory = Resolve-WizardPath $WorkingDirectory
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $output = @(& git -C $WorkingDirectory @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
    foreach ($line in $output) { Write-Output ([string]$line) }
    if ($exitCode -ne 0) { throw "Git operation failed (exit $exitCode): git $($Arguments -join ' ')" }
}

function Resolve-WizardPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or $Path -match '^[A-Za-z]:(?:$|[^\\/])' -or $Path -match '^\\(?!\\)') {
        throw "Path must be relative or fully qualified: $Path"
    }
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Assert-WizardName {
    param([string]$Value, [string]$Label)
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value.StartsWith('-')) {
        throw "Invalid $Label."
    }
}

function Get-WizardFolder {
    param([string]$ProjectPath, [string]$Folder)
    if ([string]::IsNullOrWhiteSpace($Folder)) { throw 'Worktree folder is required.' }
    if ([System.IO.Path]::IsPathRooted($Folder)) { return Resolve-WizardPath $Folder }
    return Resolve-WizardPath (Join-Path (Resolve-WizardPath $ProjectPath) $Folder)
}

function New-WizardProject {
    param([string]$ProjectPath, [string]$RepoUrl, [string]$BaseBranch, [string]$WorktreeFolder)
    $ProjectPath = Resolve-WizardPath $ProjectPath
    Assert-WizardName $BaseBranch 'base branch'
    Assert-WizardName $RepoUrl 'repository URL'
    if ($RepoUrl -match '^https?://[^/]*@') {
        throw 'HTTP URLs containing credentials or user information are not accepted; configure Git authentication separately.'
    }
    if (Test-Path -LiteralPath $ProjectPath) { throw "Project already exists: $ProjectPath" }
    New-Item -ItemType Directory -Path $ProjectPath -ErrorAction Stop | Out-Null
    Invoke-WizardGit $ProjectPath @('init', '--bare', '.bare')
    [System.IO.File]::WriteAllText((Join-Path $ProjectPath '.git'), 'gitdir: ./.bare', (New-Object System.Text.UTF8Encoding($false)))
    Invoke-WizardGit $ProjectPath @('remote', 'add', 'origin', $RepoUrl)
    Invoke-WizardGit $ProjectPath @('config', 'remote.origin.fetch', '+refs/heads/*:refs/remotes/origin/*')
    Invoke-WizardGit $ProjectPath @('fetch', '--prune', '--tags', 'origin')
    try { Invoke-WizardGit $ProjectPath @('remote', 'set-head', 'origin', '--auto') }
    catch { Write-Warning "Could not set origin's default branch: $($_.Exception.Message)" }
    Invoke-WizardGit $ProjectPath @('show-ref', '--verify', '--quiet', "refs/remotes/origin/$BaseBranch")
    $folder = Get-WizardFolder $ProjectPath $WorktreeFolder
    Invoke-WizardGit $ProjectPath @('worktree', 'add', '--track', '-b', $BaseBranch, $folder, "origin/$BaseBranch")
}

function Get-WizardState {
    param([string]$ProjectPath)
    Invoke-WizardGit $ProjectPath @('worktree', 'list')
    Invoke-WizardGit $ProjectPath @('branch', '-vv')
    Invoke-WizardGit $ProjectPath @('branch', '-r')
    Invoke-WizardGit $ProjectPath @('tag', '--list')
}

function Update-WizardRemote {
    param([string]$ProjectPath, [string]$Remote)
    Assert-WizardName $Remote 'remote'
    Invoke-WizardGit $ProjectPath @('fetch', '--prune', '--tags', $Remote)
}

function Update-WizardBase {
    param([string]$WorktreePath)
    Invoke-WizardGit $WorktreePath @('pull', '--ff-only')
}

function New-WizardWorktree {
    param([string]$ProjectPath, [string]$Folder, [string]$Branch, [string]$StartRef)
    Assert-WizardName $Branch 'branch'
    Assert-WizardName $StartRef 'starting reference'
    Invoke-WizardGit $ProjectPath @('check-ref-format', "refs/heads/$Branch")
    $path = Get-WizardFolder $ProjectPath $Folder
    Invoke-WizardGit $ProjectPath @('worktree', 'add', '--no-track', '-b', $Branch, $path, $StartRef)
}

function Open-WizardBranch {
    param([string]$ProjectPath, [string]$Folder, [string]$Branch, [string]$Remote)
    Assert-WizardName $Branch 'branch'
    $path = Get-WizardFolder $ProjectPath $Folder
    if ([string]::IsNullOrWhiteSpace($Remote)) {
        Invoke-WizardGit $ProjectPath @('worktree', 'add', $path, $Branch)
    } else {
        Assert-WizardName $Remote 'remote'
        Invoke-WizardGit $ProjectPath @('worktree', 'add', '--track', '-b', $Branch, $path, "$Remote/$Branch")
    }
}

function Open-WizardTag {
    param([string]$ProjectPath, [string]$Folder, [string]$Tag)
    Assert-WizardName $Tag 'tag'
    $path = Get-WizardFolder $ProjectPath $Folder
    Invoke-WizardGit $ProjectPath @('worktree', 'add', '--detach', $path, "refs/tags/$Tag")
}

function Update-WizardSubmodules {
    param([string]$WorktreePath)
    Invoke-WizardGit $WorktreePath @('submodule', 'update', '--init', '--recursive')
}

function Get-WizardSubmoduleStatus {
    param([string]$WorktreePath)
    Invoke-WizardGit $WorktreePath @('submodule', 'status', '--recursive')
}

function Publish-WizardBranch {
    param([string]$WorktreePath, [string]$Remote, [string]$Branch)
    Assert-WizardName $Remote 'remote'
    Assert-WizardName $Branch 'branch'
    Invoke-WizardGit $WorktreePath @('check-ref-format', "refs/heads/$Branch")
    Invoke-WizardGit $WorktreePath @('push', '-u', $Remote, "refs/heads/${Branch}:refs/heads/$Branch")
}

function Get-WizardRenameDestination {
    param([string]$WorktreePath, [string]$NewName)
    if ([string]::IsNullOrWhiteSpace($NewName) -or $NewName -in '.', '..' -or
        $NewName.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
        $NewName.Contains('/') -or $NewName.Contains('\')) {
        throw 'Enter a folder name, not a path.'
    }
    $path = Resolve-WizardPath $WorktreePath
    $parent = Split-Path -Parent $path
    if ([string]::IsNullOrWhiteSpace($parent)) { throw "Cannot rename a root directory: $path" }
    return Join-Path $parent $NewName
}

function Rename-WizardWorktree {
    param([string]$WorktreePath, [string]$NewName)
    $path = Resolve-WizardPath $WorktreePath
    $destination = Get-WizardRenameDestination $path $NewName
    if (Test-Path -LiteralPath $destination) { throw "Destination already exists: $destination" }
    $commonDir = @(Invoke-WizardGit $path @('rev-parse', '--git-common-dir'))
    if ($commonDir.Count -ne 1) { throw 'Cannot determine the common Git directory.' }
    $gitDir = if ([System.IO.Path]::IsPathRooted($commonDir[0])) {
        Resolve-WizardPath $commonDir[0]
    } else {
        Resolve-WizardPath (Join-Path $path $commonDir[0])
    }
    Invoke-WizardGit (Split-Path -Parent $path) @('--git-dir', $gitDir, 'worktree', 'move', '--', $path, $destination)
}

function Remove-WizardWorktree {
    param([string]$ProjectPath, [string]$Folder, [bool]$Force)
    $args = @('worktree', 'remove')
    if ($Force) { $args += '--force' }
    Invoke-WizardGit $ProjectPath ($args + @('--', $Folder))
}

function Remove-WizardBranch {
    param([string]$ProjectPath, [string]$Branch, [bool]$Force)
    Assert-WizardName $Branch 'branch'
    $flag = if ($Force) { '-D' } else { '-d' }
    Invoke-WizardGit $ProjectPath @('branch', $flag, '--', $Branch)
}

function Remove-WizardRemoteBranch {
    param([string]$ProjectPath, [string]$Remote, [string]$Branch)
    Assert-WizardName $Remote 'remote'
    Assert-WizardName $Branch 'branch'
    Invoke-WizardGit $ProjectPath @('check-ref-format', "refs/heads/$Branch")
    Invoke-WizardGit $ProjectPath @('push', $Remote, '--delete', "refs/heads/$Branch")
}

function Get-WizardPrunePreview {
    param([string]$ProjectPath)
    Invoke-WizardGit $ProjectPath @('worktree', 'prune', '--dry-run', '--verbose')
}

function Invoke-WizardPrune {
    param([string]$ProjectPath)
    Invoke-WizardGit $ProjectPath @('worktree', 'prune', '--verbose')
}

function Disable-WizardSubmodules {
    param([string]$WorktreePath, [bool]$Force)
    $args = @('submodule', 'deinit')
    if ($Force) { $args += '--force' }
    Invoke-WizardGit $WorktreePath ($args + @('--all'))
}
