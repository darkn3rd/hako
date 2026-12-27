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

This writes `hosts/macos-arm64-m1max-1.json` with the machine's model, memory,
and exact processors with their features (see
[below](#processors-and-their-features)), and remembers the ID in this clone (`git config hako.host`). The ID is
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

## Processors and their features

A box can build or boot on one processor and fail on another, so each host's
file names its exact processors and the features that are enabled:

```bash
scripts/test-results hosts   # every host side by side
```

### What the features are

| Feature | What it does | Why it matters here |
|---|---|---|
| SSE4.2, POPCNT | 128-bit vector and bit-counting instructions | part of x86-64-v2 |
| AVX | 256-bit vector instructions (floating point) | part of x86-64-v3 |
| AVX2, FMA, BMI1, BMI2, F16C, MOVBE | 256-bit integer vectors, and other instructions that came with Haswell | part of x86-64-v3, which Rocky Linux 10 and the default AlmaLinux 10 image need |
| AVX-512 (`avx512f` and others) | 512-bit vectors, in separate parts: a processor can have some and not others | part of x86-64-v4. No box needs it, but a guest kernel uses it when it sees it |
| AVX-VNNI | AI instructions on 256-bit vectors | not needed. It isn't AVX-512, despite the similar name of `avx512vnni` |
| AES, PCLMULQDQ, SHA | encryption and checksums | speed only |
| `asimd` (NEON), `atomics`, `sve` and others | the arm64 counterparts; Arm has no AVX | not known to have affected a box |

`level` sums up the x86 features. Each level includes the ones before it:

| Level | Adds | Typical processors |
|---|---|---|
| x86-64-v2 | SSE4.2, POPCNT and others | Intel Nehalem (2008) and newer |
| x86-64-v3 | AVX, AVX2, BMI, FMA, F16C, MOVBE | Intel Haswell (2013), AMD Excavator (2015) and newer |
| x86-64-v4 | AVX-512 F, BW, CD, DQ and VL | some Intel and AMD processors. Newer isn't enough: the Core Ultra 9 285K has no AVX-512, the older Core i5-1038NG7 does |

### Processors used for hako

| Processor | Family | Cores / threads | AVX | AVX2 | AVX-512 | Level | Source |
|---|---|---|---|---|---|---|---|
| Intel Core Ultra 9 285K | Arrow Lake | 24 / 24 | yes | yes | no | v3 | recorded |
| Intel Core i5-1038NG7 (Intel Mac) | Ice Lake | 4 / 8 | yes | yes | **yes** | v4 | specifications |
| Intel Core i7-8565U (Linux laptop) | Whiskey Lake | 4 / 8 | yes | yes | no | v3 | specifications |
| Intel Core i5-7300U (Windows Server) | Kaby Lake | 2 / 4 | yes | yes | no | v3 | specifications |
| Apple M1 Max | Apple silicon | 10 / 10 | – | – | – | arm64 | specifications |

"Specifications" means it hasn't been read from the machine yet: run
`scripts/test-results host ID` there.

### When a feature broke a build

- **AVX-512 on the Intel Mac.** With `-cpu host`, macOS's hypervisor (HVF) told
  the guest that the processor has AVX-512, but didn't enable the state it
  needs. The kernel ran an AVX-512 instruction at boot and panicked, on Rocky
  Linux and Gentoo. Those boxes and AlmaLinux use the `Skylake-Client` model
  there, which has AVX2 but not AVX-512. See
  [Rocky Linux's README](../rockylinux/README.md#the-vm-never-reaches-ssh-on-an-intel-mac-with-avx-512).
- **No AVX2.** Rocky Linux 10 needs x86-64-v3, on the build host and wherever
  the box runs. AlmaLinux can be built for older processors with
  `X86_LEVEL=v2`.

The files describe the host. A guest can see fewer features, as on the Intel
Mac, or see one that doesn't work. To see what a guest was given, run
`grep -m1 flags /proc/cpuinfo` in it.

## Format

JSON, because the box catalogs use it too, and `jq` is already needed for
`make test`. A host's file holds `arch`, `machine`, `memory_gb` and
`processors[]`:

| Key | Meaning |
|---|---|
| `model`, `count` | the exact name, and how many the machine has |
| `cores`, `threads` | of each processor |
| `family`, `model_number`, `stepping` | x86 only: tell apart processors sold under one name |
| `level` | x86 only: the x86-64 level |
| `features` | the enabled features, by the names Linux uses. Only those that can matter to a box are listed |

A results file holds:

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
