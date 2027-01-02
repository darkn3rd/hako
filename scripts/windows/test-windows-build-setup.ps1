# Tests windows-build-setup.ps1 without changing the machine: everything it
# writes goes to a temporary directory. Needs neither elevation nor a network.
#
#   powershell -ExecutionPolicy Bypass -File test-windows-build-setup.ps1
#
# With MSYS2 or Cygwin installed, it also checks the PATH script in them.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'windows-build-setup.ps1')

$script:Failures = 0
function Assert-Equal($Actual, $Expected, [string]$What) {
  if ("$Actual" -ceq "$Expected") { Write-Host "ok    $What"; return }
  $script:Failures++
  Write-Host "FAIL  $What`n  expected: $Expected`n  actual:   $Actual" `
    -ForegroundColor Red
}
function Assert-Throws([scriptblock]$Code, [string]$Like, [string]$What) {
  try { [void](& $Code); $message = 'no error' }
  catch { $message = $_.Exception.Message }
  Assert-Equal ($message -like $Like) $true "$What ($message)"
}
function Get-LastStatus { $script:Results[-1].Status }
function Read-Yaml([string]$Text) {
  ConvertFrom-SimpleYaml ($Text -split "`r?`n")
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) "hako test $PID"
[void](New-Item -ItemType Directory $tmp)
$realProfile = $env:USERPROFILE
try {
  Write-Host '== YAML'
  $y = Read-Yaml @'
# comment
a:
  b: yes      # comment
  c: 'it''s # not a comment'
  d: "x \"y\" \\z"
  e: C:\dir\file
  f: git@github.com:a/b.git
  on: true
list:
- one
- two words
inline: [a, b]
none: []
empty:
last: don't
'@
  Assert-Equal $y.a.b 'yes' 'yes stays text'
  Assert-Equal $y.a.c "it's # not a comment" 'single quotes'
  Assert-Equal $y.a.d 'x "y" \z' 'double quotes'
  Assert-Equal $y.a.e 'C:\dir\file' 'backslashes and a colon'
  Assert-Equal $y.a.f 'git@github.com:a/b.git' 'colon inside a value'
  Assert-Equal ($y.a.on -is [bool]) $true 'true is a boolean'
  Assert-Equal ($y.list -join '|') 'one|two words' 'list at the key''s indent'
  Assert-Equal ($y.inline -join '|') 'a|b' 'inline list'
  Assert-Equal ($y.none -is [array] -and -not $y.none.Count) $true 'empty list'
  Assert-Equal ($null -eq $y.empty) $true 'empty value'
  Assert-Equal $y.last "don't" 'apostrophe'
  Assert-Throws { Read-Yaml 'a: {{ home }}\x' } '*needs quotes*' 'template'
  Assert-Throws { Read-Yaml "a: 1`na: 2" } '*twice*' 'duplicate key'
  Assert-Throws { Read-Yaml "a:`n  b: 1`n c: 2" } '*indentation*' 'bad indent'
  Assert-Throws { Read-Yaml "a:`n`tb: 1" } '*tabs*' 'tab'
  Assert-Throws { Read-Yaml "a:`n  - b: 1" } '*plain values*' 'map in a list'
  Assert-Throws { Read-Yaml 'a: |' } "*isn't supported*" 'block text'

  Write-Host '== Configuration'
  $keys = "$tmp\authorized_keys.txt"
  [IO.File]::WriteAllText($keys, "# c`nssh-ed25519 AAAA one`n`nssh-rsa BBBB`n")
  Copy-Item "$PSScriptRoot\windows-build-setup.example.yaml" "$tmp\c.yaml"
  $c = Read-Config "$tmp\c.yaml"
  Assert-Equal ($c.accounts -join ',') 'builder' 'example: accounts'
  Assert-Equal $c.posix_env.cygwin.root 'C:\tools\cygwin' 'default is kept'
  Assert-Equal ($c.sshd.authorized_keys -join '|') `
    'ssh-ed25519 AAAA one|ssh-rsa BBBB' 'keys from a file'
  Assert-Equal ((Get-FlatSettings $c.git.config '').Name -join ',') `
    'user.name,user.email' 'git settings'
  [IO.File]::WriteAllText("$tmp\c.json", (Get-ConfigJson $c))
  Assert-Equal (Get-ConfigHash (Read-Config "$tmp\c.json")) `
    (Get-ConfigHash $c) 'the saved copy is the same'
  [IO.File]::WriteAllLines("$tmp\vars.yaml", [string[]]@(
      'ssh_key:'
      "  comment: '{{ user_name }}@{{computer_name}}'"
      'git:'
      '  config:'
      '    user:'
      "      name: '{{ user_name }}'"
      'repo:'
      '  url: https://example.com/{{ user_name }}/hako.git'))
  $v = Read-Config "$tmp\vars.yaml"
  Assert-Equal $v.ssh_key.comment '{{ user_name }}@{{computer_name}}' `
    'variables of the account are kept for later'
  $v = Expand-Value $v
  Assert-Equal $v.ssh_key.comment `
    "$env:USERNAME@$env:COMPUTERNAME" 'variables are filled in'
  $git = Find-Git $v
  if ($git) {
    # Only the .gitconfig of a temporary profile, not those of MSYS2 and Cygwin
    function Find-Git { $git }
    $v.posix_env.msys2.enabled = $false
    $v.posix_env.cygwin.enabled = $false
    $env:USERPROFILE = "$tmp\vars"
    [void](New-Item -ItemType Directory "$tmp\vars")
    Set-GitConfig $v
    $env:USERPROFILE = $realProfile
    Assert-Equal ([IO.File]::ReadAllText("$tmp\vars\.gitconfig").Contains(
        "name = $env:USERNAME")) $true 'variables in git.config'

    $v.git.config = [ordered]@{ hako = [ordered]@{
        star = '*'; editor = '"C:\a b\ed.exe" --wait'; path = 'C:\a\\b\'
        quote = "it's `$HOME"; name = "Jos$([char]0xe9)" } }
    $env:USERPROFILE = "$tmp\vars"
    $script:Results = @()
    Set-GitConfig $v
    Assert-Equal (Get-LastStatus) 'changed' 'odd values in git.config'
    Set-GitConfig $v
    Assert-Equal (Get-LastStatus) 'ok' 'and they read back the same'

    Write-Host '== Clone'
    $from = "$tmp\from"
    # Outside its shell, git finds the DLLs of its helpers in PATH
    $realPath = $env:Path
    $env:Path = "$(Split-Path $git);$env:Path"
    [void](Get-NativeOutput { & $git init -q $from })
    [void](Get-NativeOutput { & $git -C $from -c user.name=t -c user.email=t@t `
          commit -q --allow-empty -m t })
    # A bundle, because Cygwin's git fails to hard-link a local clone
    [void](Get-NativeOutput { & $git -C $from bundle create t.bundle --all })
    $env:Path = $realPath
    $v.repo.url = "$from\t.bundle".Replace('\', '/')
    $v.repo.path = "$tmp\to"
    # The git of MSYS2 or Cygwin only clones in its own shell
    foreach ($name in 'msys2', 'cygwin') {
      $root = $v.posix_env[$name].root
      $v.posix_env[$name].enabled = $git.StartsWith("$root\")
    }
    [void](New-Item -ItemType Directory "$tmp\to\.git")
    Copy-Repo $v
    Assert-Equal (Get-LastStatus) 'failed' 'half a repository is not ok'
    [IO.Directory]::Delete("$tmp\to\.git")
    [void](New-Item -ItemType Directory "$tmp\to.hako-partial\.git")
    Copy-Repo $v
    Assert-Equal (Get-LastStatus) 'changed' 'starts an interrupted clone again'
    Assert-Equal (Test-Path "$tmp\to.hako-partial") $false 'and cleans up'
    Copy-Repo $v
    Assert-Equal (Get-LastStatus) 'ok' 'a second time changes nothing'
    $env:USERPROFILE = $realProfile
  } else { Write-Host 'skip  git.config and clone: no git' }
  $k = Expand-Value (Get-DefaultConfig)
  Assert-Equal (Get-SshCommand $k) '' 'ssh finds a key with the usual name'
  $k.ssh_key.path = "$env:USERPROFILE\.ssh\id_ed25519"
  Assert-Equal (Get-SshCommand $k) '' 'also if the configuration names it'
  $k.ssh_key.path = 'C:\a b\key'
  Assert-Equal (Get-SshCommand $k) "ssh -i 'C:/a b/key'" 'any other is named'
  $bad = [ordered]@{
    "accounts:`n  - '{{ nobody }}'" = "*'accounts': unknown variable*"
    "sshd:`n  config:`n    Banner: x{{ hom }}" = "*'sshd.config.Banner': unkn*"
    "repo:`n  path: '{{ hom }}\x'" = "*unknown variable 'hom'*"
    "github:`n  title: x-{{ user-name }}" = "*can't read the variable*"
    "packages:`n  winget: [a]" = "*unknown setting 'packages.winget'*"
    "sshd: yes" = '*needs settings below it*'
    "virtualization:`n  hyperv: maybe" = '*true or false*'
    "accounts: ['a b']" = '*one ''- value'' per line*'
    "accounts:`n  - a/b" = '*bad account name*'
    "posix_env:`n  msys2:`n    share:`n      paths: [..\x]" = '*below home*'
    "sshd:`n  enabled: true`n  authorized_keys: nope.txt" = '*no such file*'
    "sshd:`n  enabled: true`n  firewall_profiles: []" = '*at least one*'
    "sshd:`n  config:`n    Port: 70000" = '*one port number*'
  }
  foreach ($text in $bad.Keys) {
    [IO.File]::WriteAllText("$tmp\bad.yaml", $text)
    Assert-Throws { Read-Config "$tmp\bad.yaml" } $bad[$text] 'rejected'
  }

  [IO.File]::WriteAllText("$tmp\off.yaml",
    "sshd:`n  enabled: false`n  authorized_keys: nope.txt")
  Assert-Equal (Read-Config "$tmp\off.yaml").sshd.authorized_keys.Count 0 `
    'without sshd, a missing file of keys is fine'

  [IO.File]::WriteAllLines("$tmp\vars.yaml", [string[]]@(
      'accounts:'
      "  - '{{ user_name }}'"
      'posix_env:'
      '  msys2:'
      "    root: '{{ home }}\m'"
      '    extra_path:'
      "      - '{{ home }}\bin'"))
  $v = Read-Config "$tmp\vars.yaml"
  [IO.File]::WriteAllText("$tmp\vars.json", (Get-ConfigJson $v))
  [IO.File]::WriteAllText("$tmp\hand.json", (Get-ConfigJson $script:HandOver))
  $realUser = $env:USERNAME
  $env:USERNAME = 'other'
  $env:USERPROFILE = 'C:\Users\other'
  $later = Expand-Value (Read-Config "$tmp\vars.json")
  $hand = Read-Config "$tmp\hand.json"
  $env:USERNAME = $realUser
  $env:USERPROFILE = $realProfile
  Assert-Equal ($later.accounts -join ',') $realUser `
    'machine settings stay the same for the next account'
  Assert-Equal $later.posix_env.msys2.root "$realProfile\m" 'also below'
  Assert-Equal ($later.posix_env.msys2.extra_path -join ',') `
    "$realProfile\bin" 'also in lists'
  Assert-Equal $later.repo.path 'C:\Users\other\repos\hako' `
    'account settings are the next account''s'

  Assert-Equal $hand.posix_env.msys2.root 'C:\Users\other\m' `
    'an account that starts the setup itself gets its own'
  Assert-Equal ($hand.accounts -join ',') $realUser 'but the same accounts'

  Write-Host '== Steps'
  $script:Results = @()
  $script:RebootNeeded = $true
  Invoke-Step 'waits for a restart too' { $false } {
    $script:RebootNeeded = $true
  }
  Assert-Equal (Get-LastStatus) 'changed' 'a second step may ask for a restart'
  Invoke-Step 'did nothing' { $false } { }
  Assert-Equal (Get-LastStatus) 'failed' 'one that did not ask is still tested'
  Assert-Equal $script:RebootNeeded $true 'the restart is not forgotten'
  $script:RebootNeeded = $false

  Write-Host '== Permissions and accounts'
  $lock = "$tmp\lock"
  [void](New-Item -ItemType Directory $lock)
  icacls.exe $lock /grant '*S-1-5-32-545:(OI)(CI)F' /Q | Out-Null
  Assert-Equal (Test-AdminsOnly $lock) $false 'open to users'
  Set-AdminsOnly $lock
  $sids = (Get-Acl -LiteralPath $lock).GetAccessRules($true, $true,
    [Security.Principal.SecurityIdentifier]).IdentityReference.Value |
    Sort-Object
  Assert-Equal ($sids -join ',') 'S-1-5-18,S-1-5-32-544' 'closed, and no more'
  icacls.exe $lock /reset /Q | Out-Null
  $sids = @(Get-AdminSids | Where-Object { $_ -match '^S-1-' })
  Assert-Equal ($sids.Count -gt 0) $true 'finds the administrators'

  # Only what it would close: closed for real, these tests couldn't get in
  $realState = $StateDir
  $realLock = ${function:Set-AdminsOnly}
  $script:Closed = @()
  function icacls.exe { $global:LASTEXITCODE = 0 }
  function Set-AdminsOnly([string]$Path) { $script:Closed += $Path }
  $StateDir = "$tmp\state\setup"
  Initialize-StateDir
  Assert-Equal ($script:Closed -join ',') "$tmp\state,$tmp\state\setup" `
    'closes the parent as well'
  [IO.Directory]::Delete($StateDir)
  [void](New-Item -ItemType Junction -Path $StateDir -Target $lock)
  Assert-Throws { Initialize-StateDir } "*wasn't made by an admin*" 'a link'
  Remove-Item Function:icacls.exe
  ${function:Set-AdminsOnly} = $realLock
  $StateDir = $realState

  Assert-Equal (Get-ChocoListOptions '1.4.0') '--local-only' 'Chocolatey 1'
  Assert-Equal (Get-ChocoListOptions '2.6.0') '' 'Chocolatey 2'

  Write-Host '== MSYS2 and Cygwin in another directory'
  $script:ChocoArgs = $null
  function Get-Choco { 'Invoke-FakeChoco' }
  function Get-ChocoInstalled { $script:FakeInstalled }
  function Update-ProcessPath { }
  function Invoke-FakeChoco {
    $script:ChocoArgs = "$args"
    [void](New-Item -ItemType Directory -Force "$script:FakeRoot\usr\bin")
    [IO.File]::WriteAllText("$script:FakeRoot\usr\bin\bash.exe", '')
  }
  $script:FakeRoot = "$tmp\env"
  $script:FakeInstalled = @()
  $e = @{ root = $script:FakeRoot }
  Install-PosixBase 'msys2' $e
  Assert-Equal ($script:Results[-1].Note -like '*without spaces*') $true `
    'a path with spaces is refused'
  $script:FakeInstalled = @('msys2')
  Install-PosixBase 'msys2' $e
  Assert-Equal ($script:Results[-1].Note -like '*not in*') $true `
    'installed somewhere else'
  $script:FakeInstalled = @()
  $script:FakeRoot = Join-Path ([IO.Path]::GetTempPath()) "hako-env-$PID"
  if ($script:FakeRoot -notmatch '\s') {
    $e.root = $script:FakeRoot
    try {
      Install-PosixBase 'msys2' $e
      Assert-Equal (Get-LastStatus) 'changed' 'installs it'
      Assert-Equal ($script:ChocoArgs -like
        "*--params /InstallDir:$($script:FakeRoot)") $true 'in that directory'
      $script:ChocoArgs = $null
      Install-PosixBase 'msys2' $e
      Assert-Equal "$(Get-LastStatus)$script:ChocoArgs" 'ok' 'and only once'
    } finally { Remove-Item $script:FakeRoot -Recurse -Force }
  }

  Write-Host '== Cygwin with programs of MSYS2'
  $m = Get-DefaultConfig
  $m.posix_env.msys2.enabled = $false
  $m.posix_env.cygwin.extra_path = @('C:\tools\msys64\ucrt64\bin',
    'c:/Tools/msys64/usr/bin', '/cygdrive/c/tools/msys64/usr/bin',
    'C:\tools\msys64-old\bin', 'D:\other')
  Assert-Equal (@(Get-Msys2Dirs $m) -join ',') (
    'C:\tools\msys64\ucrt64\bin,c:/Tools/msys64/usr/bin,' +
    '/cygdrive/c/tools/msys64/usr/bin') 'finds them however written'
  $script:Results = @()
  Test-Msys2Needed $m
  Assert-Equal (Get-LastStatus) 'warning' 'warns when MSYS2 is off'
  Assert-Equal (Get-FailedCount) 0 'which is not a failure'
  $script:Results = @()
  $m.posix_env.msys2.enabled = $true
  Test-Msys2Needed $m
  $m.posix_env.msys2.enabled = $false
  $m.posix_env.cygwin.extra_path = @('D:\other')
  Test-Msys2Needed $m
  $m.posix_env.cygwin.extra_path = @('C:\tools\msys64\usr\bin')
  $m.posix_env.cygwin.enabled = $false
  Test-Msys2Needed $m
  Assert-Equal $script:Results.Count 0 'and not otherwise'

  Write-Host '== Commands'
  Assert-Command 'all' 'setup' ''
  Assert-Command 'virtualization' 'enable' 'wsl2'
  Assert-Command 'git' 'ssh_key' 'remove'
  Assert-Throws { Assert-Command 'repo' 'enable' '' } "*has no 'enable'*" 'action'
  Assert-Throws { Assert-Command 'virtualization' 'enable' '' } `
    '*hyperv, wsl2, virtualbox*' 'enable what'
  Assert-Throws { Assert-Command 'git' 'ssh_key' 'x' } '*add, remove*' 'ssh_key'
  Assert-Throws { Assert-Command 'virtualization' 'setup' 'wsl2' } `
    '*nothing after it*' 'too much'

  $n = Get-DefaultConfig
  Assert-Equal ((Get-NextCommands $n) -join '|') (
    "cd $StateDir|Set-ExecutionPolicy Bypass -Scope Process|" +
    '.\windows-build-setup.ps1') 'next commands without GitHub'
  $n.github.add_ssh_key = $true
  Assert-Equal (@(Get-NextCommands $n)[2, 3, 4] -join '|') (
    '.\windows-build-setup.ps1 packages setup|gh auth login --hostname ' +
    'github.com --git-protocol ssh --scopes admin:public_key ' +
    '--skip-ssh-key|.\windows-build-setup.ps1') 'and with it, gh first'

  Write-Host '== GitHub, with a stand-in for gh'
  $fake = "$tmp\gh"
  [void](New-Item -ItemType Directory $fake)
  [IO.File]::WriteAllText("$fake\gh.cmd", (@'
@echo off
cd /d "%~dp0"
if "%1 %2"=="api user" (
  if exist signed-in (echo tester& exit /b 0)
  echo not signed in 1>&2
  exit /b 1
)
if "%1"=="api" (type keys.tsv & exit /b 0)
if "%1 %2"=="ssh-key add" goto add
if "%1 %2 %3"=="ssh-key delete 42" (type nul > keys.tsv & exit /b 0)
exit /b 9
:add
if exist no-scope goto refuse
type new.tsv >> keys.tsv
exit /b 0
:refuse
echo needs the admin:public_key scope 1>&2
exit /b 1
'@.Replace("`r`n", "`n").Replace("`n", "`r`n")))
  [IO.File]::WriteAllText("$fake\keys.tsv", '')
  [IO.File]::WriteAllText("$fake\new.tsv", "42`tssh-ed25519 AAAA`n")
  [IO.File]::WriteAllText("$fake\id.pub", "ssh-ed25519 AAAA me@here`n")
  function Find-WindowsCommand([string]$Name) { "$fake\$Name.cmd" }
  $g = Expand-Value (Get-DefaultConfig)
  $g.ssh_key.path = "$fake\id"
  $g.repo.url = 'git@github.com:a/b.git'
  $g.repo.path = "$tmp\clone"
  $script:Results = @()
  Add-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'skipped' 'not signed in: skipped'
  Assert-Equal ($script:Results[-1].Note -like '*gh auth login*') $true `
    'and says how to sign in'
  Copy-Repo $g
  Assert-Equal (Get-LastStatus) 'skipped' 'then the clone over SSH waits too'
  Assert-Equal (Get-FailedCount) 0 'and nothing counts as failed'
  [IO.File]::WriteAllText("$fake\signed-in", '')
  [IO.File]::WriteAllText("$fake\no-scope", '')
  Add-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'skipped' 'no permission: skipped'
  Assert-Equal ($script:Results[-1].Note -like '*gh auth refresh*') $true `
    'and says how to allow it'
  [IO.File]::Delete("$fake\no-scope")
  Add-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'changed' 'adds the key'
  Assert-Equal $script:GitHubKeyMissing $false 'the clone may go on'
  Add-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'ok' 'a second time changes nothing'
  Remove-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'changed' 'removes the key'
  Remove-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'ok' 'a second time changes nothing'
  Assert-Equal (Test-Path "$fake\id.pub") $true 'the local key stays'
  [IO.File]::Delete("$fake\id.pub")
  Remove-GitHubKey $g
  Assert-Equal (Get-LastStatus) 'failed' "without the public key it can't tell"

  Write-Host '== sshd_config'
  $in = '#PasswordAuthentication yes', 'PubkeyAuthentication no',
    'Match Group administrators', '  PasswordAuthentication yes'
  $want = [ordered]@{
    PasswordAuthentication = $false; PubkeyAuthentication = 'yes'
    MaxAuthTries = '3'
  }
  $out = Set-SshdOptions $in $want
  Assert-Equal ($out -join '|') ('PasswordAuthentication no|' +
    'PubkeyAuthentication yes|MaxAuthTries 3|Match Group administrators|' +
    '  PasswordAuthentication yes') 'settings go above Match'
  Assert-Equal ((Set-SshdOptions $out $want) -join '|') ($out -join '|') `
    'a second time changes nothing'
  Assert-Equal (Get-SshdPort $in @{}) '22' 'default port'
  Assert-Equal (Get-SshdPort @('Port 2200', 'Match x') @{}) '2200' `
    'the port sshd_config has'
  Assert-Equal (Get-SshdPort @('Port 2200') @{ Port = '2222' }) '2222' `
    'the port of the configuration'
  Assert-Equal (Test-SameProfiles 'Any' @('Domain', 'Private')) $false `
    'a rule for any network is too wide'
  Assert-Equal (Test-SameProfiles 'Domain, Private, Public' @('Private')) `
    $false 'also one with more profiles'
  Assert-Equal (Test-SameProfiles 'Private' @('Domain', 'Private')) $false `
    'too narrow'
  Assert-Equal (Test-SameProfiles 'Domain, Private' @('Private', 'Domain')) `
    $true 'the same'
  Assert-Equal (Test-SameProfiles 'Any' @('Domain', 'Private', 'Public')) `
    $true 'all of them'

  Write-Host '== Sharing directories'
  $env:USERPROFILE = "$tmp\profile"
  [void](New-Item -ItemType Directory "$tmp\profile\.ssh")
  [IO.File]::WriteAllText("$tmp\profile\.ssh\key", 'secret')
  foreach ($method in 'junction', 'fstab') {
    $root = "$tmp\$method"
    $h = "$root\home\$env:USERNAME"
    [void](New-Item -ItemType Directory $h)
    $e = [ordered]@{
      root = $root
      share = [ordered]@{ method = $method; paths = @('.ssh', 'repos') }
    }
    $script:Results = @()
    Set-Share 'test' $e
    Assert-Equal (@($script:Results.Status) -contains 'failed') $false `
      "${method}: works"
    $script:Results = @()
    Set-Share 'test' $e
    Assert-Equal (@($script:Results.Status | Select-Object -Unique) -join ',') `
      'ok' "${method}: a second time changes nothing"
  }
  Assert-Equal ([IO.File]::ReadAllText(
      "$tmp\junction\home\$env:USERNAME\.ssh\key")) 'secret' 'junction leads there'

  # Change the junctions to fstab and back
  $e.root = "$tmp\junction"
  Set-Share 'test' $e
  Assert-Equal (Get-LastStatus) 'changed' 'junction to fstab'
  $e.share.method = 'junction'
  Set-Share 'test' $e
  Assert-Equal ([IO.File]::ReadAllText(
      "$tmp\junction\etc\fstab.d\$env:USERNAME")) '' 'fstab to junction'
  Assert-Equal ([IO.File]::ReadAllText("$tmp\profile\.ssh\key")) 'secret' `
    'the real files are still there'

  $h = "$tmp\full\home\$env:USERNAME"
  [void](New-Item -ItemType Directory "$h\.ssh")
  [IO.File]::WriteAllText("$h\.ssh\mine", 'mine')
  $e.root = "$tmp\full"
  $e.share.paths = @('.ssh')
  Set-Share 'test' $e
  Assert-Equal (Get-LastStatus) 'failed' 'stops at a directory with files'
  Assert-Equal (Test-Path "$h\.ssh\mine") $true 'and leaves them alone'
  Assert-Equal (Set-FstabBlock "mine`n" @('x')).StartsWith("mine`n#") $true `
    'other fstab lines are kept'
  $env:USERPROFILE = $realProfile

  Write-Host '== PATH in a login shell'
  $defaults = (Get-DefaultConfig).posix_env
  foreach ($name in 'msys2', 'cygwin') {
    $e = $defaults[$name]
    $bash = Get-Bash $e.root
    if (-not $bash) { Write-Host "skip  $name isn't installed"; continue }
    $e.extra_path = @("$tmp")
    $e.unset_env = @('HAKO_TEST_VAR')
    Write-UnixFile "$tmp\profile.sh" (Get-ProfileText $e)
    Write-UnixFile "$tmp\test.sh" @'
PATH=/usr/local/bin:/usr/bin
PATH=$PATH:$(cygpath -u 'C:\ProgramData\chocolatey\bin'):$(cygpath -u 'C:\Program Files\x y')
. "$(cygpath -u "$1")/profile.sh"
echo "$PATH" | grep -ci chocolatey
echo "$PATH" | grep -c 'x y'
echo "${PATH%%:/[!u]*}"
command -v powershell.exe >/dev/null && echo powershell
echo "$PATH" | grep -c 'hako test'
echo "[$HAKO_TEST_VAR]"
'@
    $env:HAKO_TEST_VAR = 'set'
    $out = Get-NativeOutput {
      & $bash "$tmp\test.sh".Replace('\', '/') $tmp.Replace('\', '/')
    }
    Assert-Equal ($out -join '|') `
      '0|0|/usr/local/bin:/usr/bin|powershell|1|[]' "${name}: PATH and variables"
  }
} finally {
  $env:USERPROFILE = $realProfile
  # Junctions first, so that nothing is deleted through them
  Get-ChildItem $tmp -Recurse -Force -Directory |
    Where-Object { $_.LinkType } |
    ForEach-Object { [IO.Directory]::Delete($_.FullName, $false) }
  Remove-Item $tmp -Recurse -Force
}
if ($script:Failures) { Write-Host "$script:Failures failed"; exit 1 }
Write-Host 'All passed.'
