# Test results

Results and timings of `make build`, `make test` and `make fixtures-test`, for
each commit to `main` and each host they ran on. `scripts/test-results` writes
them and prints them as tables.

```
hosts/<host>.json            the hardware of each host
<date>-<commit>/<host>.json  one host's results for one main commit
logs/                        full output of each run (not committed)
```

The date is when the commit was made (UTC). Each host writes only its own
files, so results from several hosts never conflict in git.

## Name the host, once

```bash
scripts/test-results host macos-arm64-m1max-1
```

This writes `hosts/macos-arm64-m1max-1.json` with the CPU, cores, memory and
model, and remembers the ID in this clone (`git config hako.host`). The ID is
public, so don't use the machine's network name. A form that sorts well is
`<os>-<arch>-<model>`, with a number at the end when there are similar hosts:
`macos-arm64-m1max-1` and `macos-arm64-m1max-2`.

Values that are `null` in the file are filled in when the command runs on that
host. An ID can't be reused for a host with other hardware. Two identical hosts can't
be told apart that way, so give each its own number.

## Run and record

From a checkout of `main`, after `git fetch`:

```bash
scripts/test-results run rockylinux test
scripts/test-results run rockylinux build test fixtures-test PROVIDERS=virtualbox
scripts/test-results run debian test VERSION=2026.12.09 --note "3 VMs at once"
```

Settings such as `PROVIDERS=` and `MAX_BOOT=` go to `make`. Each provider and
each fixture gets its own result, and a failure doesn't stop the rest. Some
distros take today's date as `VERSION` even for tests, so name the box to test.
Nothing is recorded when there is no box.

Then commit the new or changed files in `test-results/`.

**Before a PR is merged,** run the same commands on its branch, with `--pr 40`.
The results are filed under the `main` commit that the branch is based on, and
`change` records the commit that was tested.

## Read

```bash
scripts/test-results show           # the last commit tested
scripts/test-results show b5be9ca   # another one
scripts/test-results check          # validate every file
```

`show` prints Markdown, with all hosts in one table, to paste into a PR.

## Format

JSON, because the box catalogs use it too, and `jq` is already needed for
`make test`. A results file holds:

| Key | Meaning |
|---|---|
| `schema` | version of this format, now 1 |
| `commit` | `sha` and `subject` of the `main` commit |
| `host` | the ID in `hosts/` |
| `runs[]` | one for each `scripts/test-results run` |

Each run holds what can change between runs on a host:

| Key | Meaning |
|---|---|
| `started`, `distro` | time (UTC) and distro directory |
| `os`, `tools` | versions of the OS, QEMU, VirtualBox, Vagrant and its plugins, and so on |
| `change` | only when the code was not exactly `commit`: `sha` that was tested, `dirty` (uncommitted changes) and `pr` |
| `note` | anything that affects the timings, such as other VMs running |
| `results[]` | the results |

Each result:

| Key | Meaning |
|---|---|
| `target`, `fixture` | `build`, `test` or `fixtures-test`, and which fixture |
| `box`, `box_version`, `arch` | the box |
| `provider` | the box's provider |
| `vagrant_provider` | the Vagrant provider that ran it: `qemu` or `libvirt` for a libvirt box |
| `result` | `pass`, `fail` or `interrupted` |
| `failure` | the first `FAIL:` line, or that `vagrant up` did not finish |
| `started`, `duration_s` | start (UTC) and length of the whole step |
| `vagrant_up_s` | `vagrant up`, including unpacking the box |
| `boot_s`, `max_boot_s` | boot time as the guest reports it, and its limit |
| `docker_test` | `0` when the Docker test was skipped |
| `kernel` | the guest's kernel |

A value that wasn't measured is left out.
