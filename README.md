# PostgreSQL 1C Installer

Interactive installer for the official PostgreSQL build patched by 1C on
Ubuntu Server 24.04 LTS (amd64). The installer is designed to prepare storage
before PostgreSQL is installed, so the cluster is created directly on the
selected RAID filesystem rather than being moved from the system disk.

> **Safety status:** this repository is being developed in stages. The current
> entry point performs preflight checks and archive inspection only. It does
> not partition disks, create RAID arrays, install PostgreSQL, or change
> PostgreSQL/network configuration.

## Target configuration

- OS: Ubuntu Server 24.04 LTS, amd64.
- PostgreSQL package: `18.6-13.1C` from the official 1C distribution.
- Archive expected during initial development:
  `postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2`.
- 1C platform target: `8.3.27.2490` (exact PostgreSQL/platform compatibility
  still requires confirmation from the applicable 1C release documentation).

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

## Run

On a clean Ubuntu Server 24.04 host, after cloning the repository and copying
the licensed archive into the repository root or `packages/`:

```bash
chmod +x install.sh
sudo ./install.sh
```

The current development version validates the host, offers the configured
APT update/upgrade step, installs inspection prerequisites, inventories disks,
and inspects the selected archive. It deliberately stops before any destructive
storage or database operation.

## Safety principles

1. Never infer that a disk is empty only because it is not mounted.
2. Never select the OS disk, removable media, mounted devices, active swap,
   LVM/PV, existing RAID members, or devices with holders as RAID candidates.
3. Show exact device paths, model, serial and size before any future destructive
   operation; require an explicit typed confirmation.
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
