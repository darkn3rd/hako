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

The example turns on the SSH server. Put the public keys that may log in, one
per line, in `authorized_keys.txt` in this directory, or set `sshd.enabled` to
`false`.

```powershell
.\windows-build-setup.ps1 -DryRun     # show what would change
```

To set up the account you are signed in with, leave `accounts` empty and run
it. For a separate account, see [below](#setting-up-a-builder-account).

```powershell
.\windows-build-setup.ps1
```

Without a configuration file it uses the defaults [below](#configuration).
`-Config <file>` uses another file.

## Setting up a builder account

Create the account as an administrator, then do everything else as that
account. It is an administrator too, so it can set up the machine itself.

**1. As an administrator,** put `builder` under `accounts` in the
configuration. If others connect over SSH, put their public keys in the file
that `sshd.authorized_keys` names. Then:

```powershell
.\windows-build-setup.ps1 accounts setup
```

This creates the account and saves the script and the configuration, with the
public keys, in `C:\ProgramData\hako\windows-build-setup`, where only
administrators can open or change them. If you change the configuration, run
it again. The account has no password, so it can only sign in at the machine
itself. For Remote Desktop, give it one:

```powershell
Set-LocalUser builder -Password (Read-Host -AsSecureString)
```

**2. Sign in as `builder`,** open PowerShell as Administrator, and run what
the first step printed. The packages come first, because `gh` has to be signed
in before the script can add the SSH key to GitHub:

```powershell
cd C:\ProgramData\hako\windows-build-setup
Set-ExecutionPolicy Bypass -Scope Process
.\windows-build-setup.ps1 packages setup
```

```powershell
gh auth login --hostname github.com --git-protocol ssh `
  --scopes admin:public_key --skip-ssh-key
```

```powershell
.\windows-build-setup.ps1
```

- **The last command sets up the machine and then the account.** It asks for a
  passphrase for the new SSH key.
- **If a Windows feature needs a restart,** Windows restarts after a warning
  (`shutdown.exe /a` stops it, `-NoRestart` leaves it to you). Sign in as
  `builder` again, and a window opens and finishes the rest.
- **Without `github.add_ssh_key`,** the first step leaves out the packages and
  `gh`: the last command installs the packages too.
- **Each account has its own `gh` sign-in,** so the administrator's doesn't
  count. The scope lets `gh` add keys, and `--skip-ssh-key` keeps it from
  offering to make one of its own.

**Signing in with a password manager:** do your own sign-ins between
`packages setup` and `gh auth login`. A browser, `op` (the 1Password command
line) and `1password` (its desktop app) are optional; list the ones you want
under `packages.choco`. Then, as `builder`:

1. Open the browser, and sign in to your password manager.
2. Run `gh auth login`, and take the GitHub password from there.

`gh` opens the default browser, which is Edge on a new machine. Change the
default, or choose one for this window first:

```powershell
$env:GH_BROWSER = 'C:\Program Files\Mozilla Firefox\firefox.exe'
```

The script only installs these programs. It never asks for or stores the
passwords.

If you signed in to `gh` later, or the key was skipped for another reason:

```powershell
.\windows-build-setup.ps1 git ssh_key add
.\windows-build-setup.ps1 repo setup      # if the clone waited for the key
```
| For the whole machine | For each account |
|---|---|
| Windows features, packages, the SSH server | SSH key, git settings, `gh` sign-in |
| MSYS2 and Cygwin, with their `PATH` | shared `.ssh` and `repos`, the clone |

**Other ways:**

- To set up only your own account, leave `accounts` empty and run the script.
- An administrator can also run the whole script. It sets up the machine, and
  each account in `accounts` continues when it signs in.
**What isn't ready is skipped, not failed.** If `gh` isn't installed, isn't
signed in, or may not change your keys, the script says so with the commands
to run, and goes on. A clone over SSH then waits too.

## Commands

```text
windows-build-setup.ps1 [section] [action] [-Config file] [-DryRun]
```

| Command | What it does |
|---|---|
| (nothing), `all setup` | everything, and the restart |
| `virtualization setup` | what the configuration turns on |
| `virtualization enable`, `disable` + `hyperv`, `wsl2` or `virtualbox` | only that one, whatever the configuration says |
| `accounts setup` | creates the accounts, and saves the script for them |
| `packages setup` (or `package_system setup`) | Chocolatey and its packages |
| `posix_env setup` | MSYS2 and Cygwin, and your shared directories |
| `sshd setup`, `enable`, `disable` | the SSH server |
| `git setup` | SSH key, git settings and, if configured, the key at GitHub |
| `git ssh_key add`, `git ssh_key remove` | your key at GitHub; the local key stays |
| `repo setup` | the clone |
| any section + `list` | what is there and what is missing; changes nothing |

- `enable` and `disable` don't edit the configuration. If it says otherwise,
  the script tells you, because the next `setup` goes by the configuration.
- Only `all setup` restarts Windows and continues for other accounts.
- `disable` keeps virtual machines and WSL distributions on the disk, but
  they don't start without the feature. `sshd disable` refuses to run over
  SSH.
- `git` and `repo` don't need an elevated window.

The marks are those of `scripts/doctor`: a check mark for done, `x` for
failed, `!` for skipped, missing or a warning, and `+` for what a dry run would
change. `NO_COLOR` turns off the colours.

## Running it again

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

`posix_env.<env>.root` is where MSYS2 or Cygwin is, or where it gets
installed. The path can't have spaces if the script has to install it. If you
installed Cygwin without Chocolatey, keep its `setup-x86_64.exe` there.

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
| `sshd.authorized_keys`, `sshd.config` | none (`sshd.config.Port` also sets the port in the firewall) |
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
| `{{ home }}` | the Windows profile of the account |
| `{{ user_name }}` | its name |
| `{{ computer_name }}` | the name of the machine |

They work in every value. In `ssh_key`, `git`, `github` and `repo` they stand
for the account being set up. Everywhere else they stand for the account that
starts the setup, also when `builder` continues it: those settings are about
the machine, and have to stay the same. An unknown name is an error.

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

### xorriso and qemu-img in Cygwin

Building boxes needs both, and Cygwin has neither. MSYS2 has them as signed
packages, so the example installs them there and adds MSYS2's directories to
the **end** of Cygwin's `PATH`:

```yaml
posix_env:
  cygwin:
    extra_path:
      - C:\tools\msys64\ucrt64\bin   # qemu-img
      - C:\tools\msys64\usr\bin      # xorriso
```

Whole directories, because the other ways don't work:

- **Copies** don't start without the DLLs beside the originals, and would miss
  updates.
- **`windows_commands`** makes shell scripts. Packer is a Windows program and
  can't start those.

Keep in mind:

- Cygwin's own programs still come first, but what it doesn't have now comes
  from MSYS2 without a message, `gcc` for example. If you need such a program,
  install Cygwin's.
- Give both tools relative paths. They don't know `/cygdrive/c/...`.
- Cygwin then depends on MSYS2. The script warns if `posix_env.msys2` is
  turned off while Cygwin uses its directories.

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
- `PasswordAuthentication: no` is refused while there are no keys, or while
  others than administrators have access to the file (`sshd` then ignores it),
  so that you can't lock yourself out.
- **The firewall opens SSH for exactly the profiles in**
  `sshd.firewall_profiles`. Taking one out closes it at the next run.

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
