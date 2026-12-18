# Git Worktree Wizard

An interactive PowerShell tool for managing Git worktrees. It provides menus for creating, inspecting, and removing worktrees without remembering every Git command.

![Demo of creating a branch and worktree](assets/demo.gif)

The demo uses a disposable repository and sample paths.

## Why use a bare project?

A bare project keeps the shared Git repository separate from the worktree folders:

```text
my-project\
|-- .bare\             Git history and shared configuration
|-- .git               Pointer to .bare
|-- development\       Worktree for development
`-- feature-login\     Worktree for a feature branch
```

Each worktree has its own files and Git index. You can work on multiple branches at the same time without switching branches in one folder. The worktrees share Git history and remotes, so they use less space and need fewer fetches than separate clones.

The bare layout keeps all worktrees as sibling folders. None is the main working checkout, so you can remove one without removing the project repository.

You can also use worktrees with a regular clone. The shared history and simultaneous checkouts are Git worktree benefits, not exclusive to bare repositories. A bare project needs extra setup, and some tools work best when opened in an individual worktree.

## Requirements

- Windows and Git in `PATH`.
- PowerShell 7. Windows PowerShell 5.1 is supported in principle but has not been verified.

## Get started

Clone the repository and start the wizard:

```powershell
git clone https://github.com/ahmadbass3l/git-worktree-wizard.git
Set-Location .\git-worktree-wizard
.\git-worktree-wizard.ps1
```

The wizard displays the full menu at startup. Enter `m` to display it again. Enter `0` to exit.

### Optional shortcut

Add a function to your PowerShell profile. Replace the example path with the path to your clone:

```powershell
function gw {
    & 'C:\path\to\git-worktree-wizard\git-worktree-wizard.ps1'
}
```

Reload the profile with `. $PROFILE`. Run `gw` from a project folder or worktree.

## What it does

- Create a bare project with an initial tracking worktree.
- List worktrees, branches, and tags. Fetch remote branches and tags. Pull with fast-forward only.
- Create a branch and worktree from a branch, commit, tag, or another worktree's current commit.
- Create a worktree for an existing local or remote branch. The remote action creates a local tracking branch.
- Open a tag in a detached worktree.
- Inspect, initialize, or deinitialize submodules.
- Push a branch and configure its upstream.
- Rename a worktree folder without changing its branch.
- Remove worktrees and branches. Prune stale worktree metadata.

The branch name and worktree folder name can differ. A local branch cannot normally be checked out in more than one worktree at a time. A new branch has no upstream until you push it.

The wizard lists available worktrees from the current Git project. It excludes bare and unavailable worktrees. For removal, it lists worktrees from the selected project. You can also enter a path manually.

To rename a worktree folder, run the wizard outside that worktree, select **Rename a worktree folder**, and enter a new folder name. Close applications using the worktree first. Git cannot move a worktree containing submodules with this command. It also cannot move the main worktree or a locked worktree.

For a new bare project, the default base branch is `development`. The default initial worktree folder matches that branch. The default remote name is `origin`.

## Safety

The wizard shows an action before it runs. Routine confirmations default to Yes (`[Y/n]`). Deletion, removal, pruning, and forced cleanup default to No (`[y/N]`). Push and remote deletion are separate actions.

Review the displayed paths, names, and status before confirming. Forced cleanup can destroy uncommitted changes. Pruning can remove metadata for temporarily unavailable worktrees, including their index. Git manages authentication. The wizard rejects HTTP repository URLs that contain user information.

## Run the tests

From the repository directory:

```powershell
pwsh -NoProfile -File .\tests\Run-Tests.ps1
```

The tests use temporary local Git repositories and do not require a remote server. To try Windows PowerShell 5.1, replace `pwsh` with `powershell.exe`.

## Inspiration

This tool builds on the bare-repository workflow described in [Git worktree like a boss](https://dev.to/metal3d/git-worktree-like-a-boss-2j1b) by Patrice Ferlet. It extends that workflow with an interactive PowerShell tool for managing worktrees, branches, and submodules on Windows.

## License

[MIT](LICENSE)
