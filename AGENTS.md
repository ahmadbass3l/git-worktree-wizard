# Agent instructions

## Project

This project is an interactive Windows PowerShell wizard for Git worktrees.

- `git-worktree-wizard.ps1` contains the menus, prompts, and confirmations.
- `GitWorktreeWizard.psm1` contains Git operations.
- `tests\Run-Tests.ps1` runs integration tests against temporary local repositories.

## Changes

- Keep the tool compatible with PowerShell 5.1 and PowerShell 7. PowerShell 5.1 is not yet verified.
- Require only Git and PowerShell. Pass Git arguments as separate values, not shell command strings.
- Preserve the bare-project layout and the independence of branch and folder names.
- Preserve upstream tracking for existing branches. Set a new branch's upstream when the user requests a push.
- Keep destructive operations opt-in. Show the target and require confirmation before deleting or forcing an operation.
- Keep Git output available on the PowerShell success stream. Report failed Git commands.
- Do not add credentials, personal filesystem paths, or private repository data.
- Update the README and focused tests when behavior changes.

## Validation

Run `pwsh -NoProfile -File .\tests\Run-Tests.ps1` from the repository root. Tests must use temporary local repositories, not real remotes.
