# Installation guide

This guide describes a clean installation of the PostgreSQL 1C build using
this repository. The installer performs destructive operations on the disks
you select. Do not use it on a host containing data that must be preserved.

## 1. Target host requirements

- Ubuntu Server 24.04 LTS, `amd64`.
- Root access through `sudo`.
- Network access to Ubuntu APT repositories during installation.
- The official 1C PostgreSQL distribution archive matching the pinned build.
- Exactly two or four eligible, dedicated, non-removable disks for the RAID
  layout. The OS disk and installation media must not be selected.

The installer checks the Ubuntu release and architecture. It installs the
required disk/RAID utilities itself after archive validation and confirmation.
No PostgreSQL repository or third-party installer is required: PostgreSQL
packages are taken from the supplied 1C archive, while APT resolves their
Ubuntu dependencies.

## 2. Obtain the repository

On the target Ubuntu server:

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/dimmaust/install_postgres_1C.git
cd install_postgres_1C
```

If the repository is already present, update it before starting a new test:

```bash
cd install_postgres_1C
git pull --ff-only
```

Do not run `git pull` over local modifications that you need to preserve.

## 3. Supply the official 1C PostgreSQL archive

Obtain the PostgreSQL distribution for Ubuntu 24.04 amd64 from the official
1C distribution source available to your organization. The expected filename
for the currently configured build is:

```text
postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2
```

Copy the archive either to the repository root or into `packages/`. For
example, if it was uploaded to the Ubuntu user's home directory:

```bash
mkdir -p packages
cp ~/postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2 packages/
```

Check its SHA-256:

```bash
sha256sum packages/postgresql_18.6_13_ubuntu_24.04_x86_64_package.tar.bz2
```

For the currently configured archive, the expected SHA-256 is:

```text
24e6d44805f0e01a61f17d0dec73af592e9b6daf60a3061ae7a5d86bd9c5f4a2
```

The expected filename, PostgreSQL package version and SHA-256 are pinned in
`config/target.conf`. If the archive differs, stop: do not rename another
build to make it appear compatible. Update the target definition only after
separately verifying the new vendor archive and its package metadata.

The archive and extracted `.deb` files are deliberately excluded from Git.
Do not commit or upload the licensed vendor archive to this repository.

## 4. Review the disks before running the installer

Identify every disk by device path, model, serial number and size:

```bash
lsblk -e7 -o NAME,PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,FSTYPE,MOUNTPOINTS
findmnt /
swapon --show
```

Record which devices contain Ubuntu, boot partitions, swap, USB media or any
data. The installer independently classifies disks and excludes the root
device stack, removable/USB devices, mounted or partitioned disks, active
swap, devices with holders/slaves and disks with detected signatures.

Expected RAID choices:

- **2 eligible disks:** one RAID1.
- **4 eligible disks:** one RAID10, or two independent RAID1 arrays (database
  data and `pg_wal` on the first; PostgreSQL text logs on the second).

The installer requires exactly two or four eligible disks. It displays the
candidate and excluded devices with reasons. Review the displayed paths,
models, serial numbers and sizes. The RAID creation step destroys all data on
the selected disks. Do not proceed unless every selected disk is dedicated to
this installation and the typed confirmation contains the intended device
paths.

If a previous run was interrupted during disk preparation, do not wipe
signatures or repartition disks manually. The installer intentionally stops
when it detects an incomplete storage setup without a valid saved state;
inspect `mdadm`, `lsblk`, `wipefs` and `/etc/fstab` before deciding how to
recover.

## 5. Run the installer

From the repository directory:

```bash
chmod +x install.sh
sudo ./install.sh
```

The installer is interactive. The normal flow is:

1. Validate Ubuntu 24.04 and `amd64`.
2. Find the supplied `.tar.bz2` archive. If more than one archive is present,
   select the intended one.
3. Verify the archive SHA-256, inspect its contents and check the PostgreSQL
   server/client package versions and package installation scripts. These
   checks happen before APT update, upgrade or package installation.
4. Choose whether to run `apt-get update` and `apt-get upgrade` (default Yes).
   If an update requires reboot, the installer stops; reboot manually and run
   it again.
5. Confirm installation of the required utilities (`mdadm`, `parted`,
   `gdisk`, `util-linux`, `iproute2`, `rsync`, `smartmontools`, `e2fsprogs`,
   `bzip2`, `whiptail`, `python3`, `ca-certificates` and `ssl-cert`).
6. Review disk classification and select a RAID layout when four disks are
   available. Two eligible disks are configured as RAID1.
7. Confirm the destructive RAID operation by entering the requested phrase
   containing the selected disk paths.
8. Wait for RAID creation, synchronization and verification to complete.
9. Follow the prompts for the PostgreSQL 1C starting configuration. Review
   the calculated resource values before accepting the profile.
10. Set and confirm the password for the PostgreSQL `postgres` role.
11. Optionally enable remote pgAdmin access. If enabled, enter only the
    pgAdmin workstation IP or its required CIDR subnet; broad access is not
    accepted. The installer configures TLS and SCRAM authentication and only
    adds a UFW rule when its existing policy can be safely constrained.

The installer does not install the 1C application server platform. It installs
the PostgreSQL DBMS build from the supplied archive.

## 6. Verify the installation

Run the following checks on the server:

```bash
cat /proc/mdstat
sudo mdadm --detail /dev/md0
findmnt /srv/postgresql/data
findmnt /srv/postgresql/log
pg_lsclusters
sudo systemctl is-enabled postgresql.service
sudo systemctl is-active postgresql@18-main.service
sudo -u postgres psql -p 5432 -X -c \
  "SELECT version(); SHOW data_directory; SHOW port; SHOW ssl; SHOW log_directory;"
```

For a two-disk RAID1 layout, the expected array is normally `/dev/md0` and
should show both members active (`[2/2] [UU]`). Confirm the actual array name
and mountpoints from the installer's output rather than assuming a device
number on systems with pre-existing arrays.

If remote access was enabled, connect from the allowed client using:

- Host: server IP address
- Port: `5432`
- Maintenance database: `postgres`
- Username: `postgres`
- SSL mode: `require`

The default system snakeoil certificate encrypts the connection but does not
provide trusted server identity validation. Install a certificate from a
trusted CA and configure client verification before production use.

## 7. Reboot validation

After the initial checks, reboot the test server:

```bash
sudo reboot
```

After it returns, verify that RAID is assembled, both storage filesystems are
mounted and PostgreSQL starts only after its storage dependencies are ready:

```bash
cat /proc/mdstat
findmnt /srv/postgresql/data
findmnt /srv/postgresql/log
sudo systemctl is-active postgresql@18-main.service
pg_lsclusters
sudo -u postgres psql -p 5432 -X -c "SELECT version();"
```

Do not consider the host validated until these checks pass after reboot.

## 8. Logs and recovery information

The installer writes timestamped logs under its runtime `logs/` directory
and saves a root-owned storage state file so a later run can verify the
existing RAID configuration instead of repartitioning disks. Keep the logs
and state file when troubleshooting. Do not delete the state file to force a
fresh run against disks that may already contain RAID metadata or data.

If the installer stops, read the final error and inspect the corresponding
log before retrying. Do not rerun destructive storage steps or manually clear
disk signatures without first establishing the current RAID, filesystem and
mount state.

## 9. Current verification limits

The repository's implementation status records the checks completed so far.
The previously tested installation and remote TLS connection do not replace
a clean installation from the published repository followed by reboot
validation. Exact compatibility between 1C platform build `8.3.27.2490` and
PostgreSQL `18.6-13.1C` is not established by the public compatibility matrix;
the installer does not install the 1C platform itself.
