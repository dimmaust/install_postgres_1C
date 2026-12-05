# PostgreSQL 1C Installer

Interactive installer for the official PostgreSQL build patched by 1C on
Ubuntu Server 24.04 LTS (amd64). The installer is designed to prepare storage
before PostgreSQL is installed, so the cluster is created directly on the
selected RAID filesystem rather than being moved from the system disk.

> **Safety status:** the installer contains destructive storage and system
> configuration steps. Run it only on a disposable test host after reviewing
> selected disk paths, serial numbers and the typed confirmation phrase. A
> first installation has been exercised on Ubuntu Server 24.04.4, but a complete
> clean-system reinstall and post-reboot repeatability test are still pending.

## Target configuration

- OS: Ubuntu Server 24.04 LTS, amd64.
- PostgreSQL package: `18.6-13.1C` from the official 1C distribution.
- Archive expected during initial development:
  `postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2`.
- 1C platform target: `8.3.27.2490`.

## RAID and filesystem policy

| Disks | Layout | PostgreSQL data and `pg_wal` | PostgreSQL text logs |
|---|---|---|---|
| 2 | RAID1 | Same RAID1 | Same RAID1 |
| 4 | RAID10 | Same RAID10 | Same RAID10 |
| 4 | Two independent RAID1 arrays | First RAID1 | Second RAID1 |

No data/log separation is performed for RAID10. With two RAID1 arrays, only
PostgreSQL text logs are placed on the second array; `pg_wal` stays with the
database cluster on the first array.

## Repository layout

```text
install_postgres_1C/
├── install.sh                 # Interactive entry point
├── src/lib/                   # Shell modules
├── config/                    # Supported target definitions
├── docs/                      # Architecture, safety and installation design
├── tests/                     # Non-destructive tests
└── packages/                  # Local-only vendor archive (git-ignored)
```

The archive may also be placed beside `install.sh`; both locations are scanned.
Vendor archives and extracted `.deb` files are excluded from Git.

## Installation

See **[Installation guide](docs/INSTALLATION.md)** for the complete clean-server
procedure, archive verification, disk preparation warnings, installer prompts,
and post-install checks.

Quick start on a clean Ubuntu Server 24.04 host:

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/dimmaust/install_postgres_1C.git
cd install_postgres_1C
# Copy the official 1C PostgreSQL archive into this directory or packages/.
chmod +x install.sh
sudo ./install.sh
```

The archive is not stored in Git. Its exact filename and SHA-256 must match the
values in `config/target.conf`; the installer checks both before APT changes.

The current version validates the host and archive, classifies candidate disks,
offers the supported RAID layouts, creates and verifies the selected RAID after
typed confirmation, installs the 1C PostgreSQL packages, creates the cluster
directly on RAID, configures text-log placement and offers restricted pgAdmin
remote access. A saved storage state allows the installer to resume without
repeating disk operations.

**Compatibility note:** the public 1C matrix lists PostgreSQL `18.6-13.1C` on
Ubuntu `24.04`, but does not map that database build to the exact 1C platform
build `8.3.27.2490`. This is documented as an evidence limitation, not an
interactive installation gate. The installer validates the selected archive's
SHA-256 and Debian package metadata before system changes. It does not install
the 1C server platform itself. Remote pgAdmin access is configured separately;
if the 1C application server is on another host, its source network must also be
authorized before that server can connect.

## Safety principles

1. Never infer that a disk is empty only because it is not mounted.
2. Never select the OS disk, removable media, mounted devices, active swap,
   LVM/PV, existing RAID members, or devices with holders as RAID candidates.
3. Show exact device paths, model, serial and size before destructive operations;
   require an explicit typed confirmation containing all selected device paths.
4. Do not silently overwrite an existing RAID array, filesystem, PostgreSQL
   cluster, or configuration file.
5. Disable `postgresql-common` automatic main-cluster creation before installing
   the server package; create the cluster explicitly on the target RAID.
6. Never enable broad remote access by default. `pg_hba.conf` and firewall
   rules must be restricted to the administrator-selected host or subnet.
7. RAID is not a backup.

## Development status

See [docs/IMPLEMENTATION_STATUS.md](docs/IMPLEMENTATION_STATUS.md) and
[docs/INSTALLER_SPEC.md](docs/INSTALLER_SPEC.md).
