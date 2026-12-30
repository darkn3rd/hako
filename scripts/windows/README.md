# Setting up a Windows build machine

`windows-build-setup.ps1` prepares Windows for building hako boxes: Hyper-V,
WSL2, VirtualBox, the tools, MSYS2, Cygwin, and one `.ssh` and `repos`
directory shared by all of them.

It works with the Windows PowerShell 5.1 that a new machine has. In a
PowerShell window opened as Administrator, in this directory:

```powershell
Set-ExecutionPolicy Bypass -Scope Process
Copy-Item windows-build-setup.example.yaml windows-build-setup.yaml
notepad windows-build-setup.yaml
```

```powershell
.\windows-build-setup.ps1 -DryRun     # show what would change
```

```powershell
.\windows-build-setup.ps1
```

Without a configuration file it uses the defaults [below](#configuration).
`-Config <file>` uses another file.

## What happens

1. **The machine:** Windows features, Chocolatey and its packages, accounts,
   OpenSSH, MSYS2 and Cygwin.
2. **A restart,** if a Windows feature needs one, after a warning.
   `shutdown.exe /a` stops it; `-NoRestart` leaves it to you.
3. **Each account:** the shared directories, SSH key, git settings, GitHub and
   the clone. For an account other than yours, or after a restart, this
   continues in a window that opens when that account signs in. It may ask for
   a passphrase for the new key, and for your GitHub sign-in.

**Run it as often as you like.** Each step looks at the machine and only
changes what is missing. If a step fails, the others still run: fix the cause
and start it again. It never deletes your files, and it stops instead of
merging two directories. Taking something out of the configuration doesn't
uninstall it.

The scheduled task that continues the setup is called
`hako-windows-build-setup-<account>`. It runs a copy of the script and the
configuration from `C:\ProgramData\hako\windows-build-setup`, which only
administrators can open, and removes itself when the account is done. To
stop it earlier:

```powershell
Unregister-ScheduledTask hako-windows-build-setup-builder
```

## Configuration

`windows-build-setup.example.yaml` shows every setting you are likely to
need. What you leave out keeps its default. A list replaces the default list.
Unknown settings are errors, so a typo doesn't go unnoticed.

| Setting | Default |
|---|---|
| `packages.choco` | `gh`, `mise`, `packer`, `vagrant`, `gsudo` |
| `virtualization.hyperv`, `.wsl2`, `.virtualbox` | `true` |
| `accounts` | none: sets up the account that runs the script |
| `posix_env.msys2.enabled`, `posix_env.cygwin.enabled` | `true` |
| `posix_env.<env>.root` | `C:\tools\msys64`, `C:\tools\cygwin` |
| `posix_env.<env>.packages` | `make`, `openssh`, `perl`, `jq`, `git` |
| `posix_env.<env>.windows_path` | `minimal` |
| `posix_env.<env>.windows_commands` | `vagrant`, `packer`, `gh`, `VBoxManage` |
| `posix_env.<env>.extra_path`, `.unset_env` | none |
| `posix_env.<env>.share.method` | `junction` for MSYS2, `fstab` for Cygwin |
| `posix_env.<env>.share.paths` | `.ssh`, `repos` |
| `posix_env.cygwin.tools` | `apt-cyg` |
| `posix_env.cygwin.mirror` | `https://mirrors.kernel.org/sourceware/cygwin/` |
| `posix_env.git_bash.enabled` | `false` |
| `sshd.enabled` | `false` |
| `sshd.firewall_profiles` | `Domain`, `Private` |
| `sshd.authorized_keys`, `sshd.config` | none |
| `ssh_key.enabled`, `.type` | `true`, `ed25519` |
| `ssh_key.path`, `.comment` | `~\.ssh\id_<type>`, `<account>@<computer>` |
| `git.config` | none |
| `github.add_ssh_key` | `false` |
| `github.title` | `{{ computer_name }}-{{ user_name }}` |
| `repo.url` | `https://github.com/darkn3rd/hako.git` (empty: no clone) |
| `repo.path` | `{{ home }}\repos\hako` |
| `restart.delay` | `60` seconds |

The file is YAML, but only the part of it that this needs: nested settings,
lists of plain values, quotes and comments. Windows has no YAML parser, and
this way nothing has to be downloaded to read the file.

### Variables

| Variable | Filled in with |
|---|---|
| `{{ home }}` | the Windows profile of the account being set up |
| `{{ user_name }}` | its name |
| `{{ computer_name }}` | the name of the machine |

They work in `ssh_key.path`, `ssh_key.comment`, `git.config`, `github.title`,
`repo.url` and `repo.path`. In `sshd.authorized_keys` they stand for the
account that runs the script, because the keys are read at the start. Anywhere
else they are an error, and so is an unknown name.

A value that starts with `{{` needs quotes, as in any YAML file. Use single
quotes, so that backslashes stay as they are: `'{{ home }}\repos\hako'`.

### The Windows PATH in MSYS2 and Cygwin

Cygwin puts the whole Windows `PATH` after its own, so a program that Cygwin
doesn't have comes from Windows without telling you. MSYS2 leaves out all but
the Windows system directories, and then can't find `vagrant` or `gh`.

With `windows_path: minimal`, both keep only the system directories (for
`powershell.exe` and `wsl.exe`), at the end. Each program in
`windows_commands` gets a small script of its own in `/usr/local/bin`, so
`vagrant` works without the rest of its directory, or Chocolatey's `make`,
coming along.

- `extra_path` adds a whole Windows directory at the end, if you need one.
- `unset_env` drops Windows environment variables, for example `JAVA_HOME`.
- `windows_path: inherit` keeps all of the Windows `PATH`.

`PATH` and `unset_env` are set in `/etc/profile.d/zz-hako.sh`, so they apply
to login shells, which is what the MSYS2 and Cygwin terminals open.

### Shared directories

The real `.ssh` and `repos` are in the Windows profile, so removing MSYS2 or
Cygwin doesn't take them along.

| `share.method` | Seen by Windows programs | Permissions of new files |
|---|---|---|
| `junction` | yes | MSYS2: as Windows sets them. Cygwin: its own |
| `fstab` | no, the directory looks empty | as Windows sets them |

Cygwin's own permissions are the reason for its default: the `ssh` of Windows
refuses to use a key that was made in Cygwin through a junction. The mounts go
in `/etc/fstab.d/<account>`. Close every program of the environment for a
change there to be read.

**Before you delete MSYS2 or Cygwin,** remove its junctions with
`cmd /c rmdir <junction>`, without `/s`: some programs delete through them.

### Accounts and remote access

- **Accounts are administrators without a password.** By default Windows lets
  them sign in only at the machine itself, not over Remote Desktop. To set a
  password: `Set-LocalUser builder -Password (Read-Host -AsSecureString)`.
- **`sshd.authorized_keys` can log in as any administrator** of the machine:
  Windows has one file for all of them. Entries are keys, or files with one
  key per line. Keys are added, never removed.
- `PasswordAuthentication: no` is refused while there are no keys, so that you
  can't lock yourself out.

## Tests

```powershell
powershell -ExecutionPolicy Bypass -File test-windows-build-setup.ps1
```

They write only to a temporary directory.

Status (2026-12-29, Windows Server 2025): the tests pass in Windows PowerShell
5.1 and PowerShell 7. Sharing, `PATH` and the command scripts also passed in
copies of MSYS2 and Cygwin. Not run yet: a new machine from start to finish,
which includes the installs, creating accounts, the restart and the scheduled
task.
