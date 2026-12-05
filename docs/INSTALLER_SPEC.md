# Installer specification

## 1. Purpose and scope

Install the official 1C-patched PostgreSQL distribution on a clean Ubuntu
Server 24.04 LTS amd64 system. The installer is interactive and must explain
each operation in Russian. It must not make irreversible changes without an
explicit confirmation that identifies the affected disks.

## 2. Fixed target inputs

| Setting | Value |
|---|---|
| Ubuntu | Server 24.04 LTS |
| Architecture | amd64 / x86_64 |
| PostgreSQL | 18.6-13.1C |
| Archive | `postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2` |
| 1C platform target | 8.3.27.2490 |
| Data filesystem | ext4 |
| RAID manager | mdadm |
| PostgreSQL port | 5432 |
| Cluster locale | ru_RU.UTF-8 |
| Database encoding | UTF8 |
| Authentication | SCRAM-SHA-256 |

The archive filename is not proof of package identity. The installer must read
the Debian package control metadata and verify package name, version and
architecture before installation.

## 3. Startup and archive selection

1. Require root privileges (re-exec through sudo only after informing the user).
2. Verify Ubuntu 24.04 and amd64. Stop on unsupported systems.
3. Search the repository root and `packages/` for `.tar.bz2` archives.
4. Show every discovered archive with size and modification time. Automatically
   select only when exactly one candidate exists; ask when there are multiple.
5. Verify archive integrity and the pinned SHA-256 before extracting.
6. Safely extract regular `.deb` files to a private temporary directory and
   inspect every package using `dpkg-deb -f` and control scripts using
   `dpkg-deb -e`.
7. Require a server package named `postgresql-18`, version matching
   `18.6-13.1C`, architecture `amd64`. Also verify the matching client package.
8. Show the package inventory and dependency requirements before continuing.

## 4. System update and prerequisite packages

Validate the selected archive (integrity, pinned SHA-256, package metadata and
maintainer-script assumptions) before any APT update, upgrade or package
installation. Then ask whether to run `apt-get update` and `apt-get upgrade`;
default answer is Yes. Never reboot automatically. If a reboot is required,
stop cleanly and explain how to resume.

Install only the required tools after confirmation. Expected utility set:
`mdadm`, `parted`, `gdisk`, `util-linux`, `rsync`, `smartmontools`,
`e2fsprogs`, `bzip2`, `whiptail`, `python3`, `ca-certificates`, `iproute2`,
`ssl-cert`.
Package dependencies for PostgreSQL must be derived from the selected `.deb`
metadata and resolved through APT, not guessed.

## 5. Disk discovery and classification

Use `lsblk` structured output, `findmnt`, `blkid`, `swapon --show`,
`/sys/class/block`, and `mdadm --examine`. Disk candidates must be whole block
devices and must be excluded if any child or ancestor is used by the OS, mounted,
used for swap, held by device-mapper/LVM, part of an existing RAID, removable,
USB-attached, or contains an existing filesystem/partition table/signature.

Do not treat an unmounted disk as empty. Any ambiguous disk is excluded and
reported for manual review. Display path, model, serial, transport, size and
reason for inclusion/exclusion.

## 6. Supported RAID layouts

| Available eligible disks | Choices |
|---|---|
| 2 | One RAID1 |
| 4 | One RAID10, or two independent RAID1 arrays |
| Any other count | Stop and request a separately designed layout |

### Placement policy

- One RAID1: data, `pg_wal`, and text logs on that array.
- RAID10: data, `pg_wal`, and text logs on that array. Do not split directories.
- Two RAID1 arrays: data and `pg_wal` on array 1; PostgreSQL text logs on array 2.

Default mount points are `/srv/postgresql/data` for the PGDATA filesystem and
`/srv/postgresql/log` for the separate log array. With one array, text logs are
stored in `/srv/postgresql/data/log` on the same filesystem.

RAID arrays use GPT partitions with Linux RAID type, mdadm metadata 1.2 and ext4.
Array UUIDs are used for persistent assembly/mount configuration. Add mdadm
configuration, `/etc/fstab` entries and initramfs updates idempotently. Wait for
initial synchronization and require `[UU]`/healthy state before proceeding.

Before wiping anything, display the exact disks, serials, sizes, resulting
arrays, filesystem and mount points. Require the user to type a confirmation
phrase. Never use `--force` to override existing signatures automatically.

## 7. PostgreSQL package installation and cluster creation

The inspected archive uses Debian packages and `postgresql-common`. Its server
package post-installation path can create a default `18/main` cluster. Before
installing `postgresql-18`, set `create_main_cluster = false` in
`/etc/postgresql-common/createcluster.conf` (preserving and backing up any
existing file). Then create the cluster explicitly with `pg_createcluster`,
using the target RAID data directory and an explicit log file location where
the selected layout requires it. Generate `ru_RU.UTF-8` before initialization
and explicitly pass the locale and UTF8 encoding to `pg_createcluster`.

Do not install a default cluster on `/var/lib/postgresql` and then move it.
Verify the actual cluster version, service name, data directory and log
directory from the installed system before continuing.

The exact package list and maintainer scripts must be revalidated against the
archive selected at runtime; do not hardcode assumptions based only on its name.

## 8. PostgreSQL configuration and remote access

Ask for a database administration role password using hidden input and
confirmation; enforce a minimum of 8 characters and recommend a unique,
stronger password. Do not put passwords in command-line arguments, logs, shell
history, or Git. Keep the local `postgres` OS/database administration path
available for recovery.

Ask whether remote access is needed and request either one client IP (/32) or
one explicit CIDR subnet. Configure `listen_addresses`, a narrowly scoped
`hostssl` SCRAM rule and TLS. Configure UFW only if it is active, has default
incoming policy `deny`, and has no conflicting rules for TCP/5432. Do not open
5432 to `0.0.0.0/0` or `::/0` by default. Provide connection test instructions
for the selected client.

## 9. 1C profile and tuning

Do not apply arbitrary tuning values. Collect RAM, physical CPU core count,
reserved memory, storage layout and expected concurrent 1C sessions. Default
the RAM reserve prompt to 2 GiB, while allowing an explicit 0 or another
operator-entered value after showing the implications. Explain
that the RAM reserve is deducted from the amount used to calculate the
PostgreSQL profile, give a practical starting reference for a minimal Ubuntu
Server host, and tell the operator to include peak memory use of other services.
Explain that concurrent sessions means the peak number of simultaneously open
1C sessions across the cluster's information bases, not the number of registered
users; point to the cluster session list in the 1C administration console and
recommend measuring during peak hours. The
installer may offer the official general 1C PostgreSQL starting profile, but it
must show the calculations and obtain confirmation. Clearly distinguish this
general guidance from settings validated for the exact PostgreSQL 1C build and
platform. Keep a record of every changed setting and its source/rationale. Do
not enable every packaged extension automatically.

Target platform is 8.3.27.2490. Record compatibility evidence accurately in the
documentation, but do not require a separate experimental-installation prompt.
The operator explicitly selects and runs this installer; archive integrity,
SHA-256 and package metadata validation remain mandatory and independent of
platform compatibility documentation.

## 10. Verification and recovery

Verify after installation and after reboot:

- mdadm arrays assemble automatically and are healthy;
- all required filesystems mount by UUID;
- PostgreSQL cluster is online;
- `SHOW data_directory` matches the selected RAID path;
- text logs are written to the selected log filesystem;
- `pg_wal` remains under the data directory;
- service dependencies ensure mounts exist before PostgreSQL starts;
- local authentication works;
- only the selected remote source can reach TCP/5432;
- no unexpected cluster exists under `/var/lib/postgresql`.

Maintain a timestamped log and backups of changed configuration files. A
verified `storage.state` allows an idempotent resume after storage creation. If
the process is interrupted before that state is written, detect existing md
arrays, mount/fstab entries or non-empty target mount directories and stop with
manual recovery instructions. If interruption occurs after disk partitioning
but before array creation, classify the affected disks as ineligible and explain
that the installer will not wipe or resume partially partitioned disks
automatically. Never repeat destructive disk operations blindly.

## 11. Explicit non-goals

- No Docker deployment.
- No automatic creation of 1C information databases.
- No installation of the 1C server platform itself.
- No automatic deletion of old data or existing PostgreSQL clusters.
- No automatic reboot.
- No claim that RAID replaces backups.
