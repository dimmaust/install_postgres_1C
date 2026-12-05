# Implementation status

## Confirmed archive facts

Archive inspected locally:

`postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2`

SHA-256:

`24e6d44805f0e01a61f17d0dec73af592e9b6daf60a3061ae7a5d86bd9c5f4a2`

The archive passed `bzip2 -t` and contains nine `.deb` packages. The server
package metadata reports `postgresql-18`, version `18.6-13.1C`, architecture
`amd64`. The archive also contains the matching PostgreSQL client package,
`libpq5`, ECPG libraries, `postgresql-common`, `postgresql-client-common`, and
`postgresql-common-dev`.

The server package uses the Debian `postgresql-common` cluster-management
mechanism. The package post-install path calls `create_main_cluster`; therefore
the installer must disable automatic main-cluster creation before installing
the server package and then create the cluster explicitly on RAID.

Additional extension files observed in the server package include
`plantuner`, `online_analyze`, `auto_dump`, `fulleq`, `mchar`, and
`pg_wait_sampling`. Their presence does not mean they should all be activated.

## Repository setup

- GitHub repository: `https://github.com/dimmaust/install_postgres_1C`
- Local working directory: `I:\it\project\postgres`
- The GitHub repository was confirmed public and empty before initialization.
- The local archive is excluded from Git; it must not be published.

## Current development milestone

The repository scaffold and the first complete implementation path are now
present locally. The entry point currently:

- checks Ubuntu release and architecture;
- finds `.tar.bz2` archives in the repository root and `packages/`;
- lets the administrator select an archive;
- asks whether to update/upgrade APT (default Yes);
- installs disk/RAID inspection prerequisites after confirmation;
- validates archive integrity, pinned SHA-256 and Debian package metadata;
- safely extracts only regular `.deb` archive members and inspects package
  control scripts, including the indirect `configure_version` →
  `create_main_cluster` path;
- displays the block-device inventory; the inventory/classification phase is
  read-only;
- classifies whole disks conservatively, excluding removable/USB/read-only
  devices, the root-device stack, devices with holders/slaves or child
  partitions, mounted/filesystem-bearing devices, and detected signatures;
- displays candidate/exclusion reasons and requires exactly two or four
  eligible disks before allowing the documented RAID layout selection;
- revalidates the selected devices immediately before partitioning and requires
  a typed phrase containing every selected device path;
- creates GPT Linux-RAID partitions, mdadm RAID1/RAID10 arrays, waits for full
  synchronization, checks `[UU]`/`[UUUU]`, array state and device counts, then
  formats ext4;
- persists mdadm configuration, UUID-based fstab entries and initramfs updates;
- records a root-owned storage state file so a later run verifies existing RAID
  instead of attempting to partition the disks again;
- installs the archive's common packages first, disables automatic cluster
  creation, then installs the remaining 1C PostgreSQL packages through APT;
- creates PostgreSQL 18/main directly on RAID, keeps `pg_wal` inside PGDATA,
  initializes it with `ru_RU.UTF-8`/UTF8, places text logs according to the
  selected RAID layout, adds systemd mount dependencies, and enables automatic
  startup after reboot;
- requests a hidden password for the PostgreSQL `postgres` role and optionally
  configures a single pgAdmin source IP/CIDR with SCRAM-SHA-256 and a restricted
  UFW rule only when UFW is active with default incoming policy `deny` and no
  conflicting TCP/5432 rules; remote access uses the system
  self-signed TLS certificate and warns that a trusted certificate should
  replace it for server identity verification.
- calculates a documented starting 1C profile from available RAM, physical CPU
  cores, reserved memory and expected concurrent 1C sessions; shows all values
  for confirmation and does not enable workload-specific extensions or risky
  durability options.
- requires a separate typed confirmation for the unverified exact platform
  build/PostgreSQL compatibility before APT changes or disk operations.
- keeps timestamped installer logs and backups of modified configuration files.

The implementation has only passed static Bash parsing and focused contract
tests in WSL (Ubuntu 26.04). It has NOT been executed end-to-end on Ubuntu Server 24.04. RAID
creation, package installation, PostgreSQL startup, reboot persistence, remote
pgAdmin connectivity and recovery from interrupted operations remain unverified
on the target OS. Do not treat this milestone as production-ready.

## Official compatibility and tuning references

- 1C's current DBMS/OS matrix lists PostgreSQL with 1C patch `18.6-13.1C` on
  Ubuntu `24.04`: <https://v8.1c.ru/tekhnologii/systemnye-trebovaniya-1s-predpriyatiya-8/subd/subd-postgresql/>.
- The public 1C description of platform branch `8.3.27` mentions PostgreSQL 16
  support: <https://v8.1c.ru/platforma/news/novoe-v-platforme-8-3-27/>.
- The exact platform build `8.3.27.2490` is not mapped to PostgreSQL `18.6-13.1C`
  in the public matrix. The installer must not claim exact-build compatibility
  until 1C confirms it; it now requires a separate typed experimental
  confirmation before APT changes or disk operations.
- The initial tuning profile follows 1C's general guidance for PostgreSQL 9.6+
  and is explicitly treated as a starting point, not a final benchmarked profile:
  <https://its.1c.ru/db/content/metod8dev/src/developers/scalability/administration/postgresql/i8105866.htm>.
- The profile deliberately does not disable `fsync`, set
  `synchronous_commit=off`, disable SSL, disable row-level security, or enable
  `enable_temp_memory_catalog`/`online_analyze` without workload evidence.
  `standard_conforming_strings=off` is shown explicitly because it changes SQL
  string-literal behavior cluster-wide and may affect non-1C applications.

## Open verification items

The exact compatibility of 1C platform `8.3.27.2490` with PostgreSQL
`18.6-13.1C` must be confirmed from official documentation for that exact
combination. Ubuntu/package compatibility alone is not sufficient evidence.

Remote access syntax is checked locally, but a real TCP connection must still
be tested from the selected pgAdmin client. A test from the database host cannot
prove that external routing and firewall policy permit the intended client.
