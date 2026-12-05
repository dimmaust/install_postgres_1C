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

Repository scaffold and non-destructive preflight are being prepared. No disk
partitioning, RAID creation, package installation, PostgreSQL configuration,
or remote-access changes have been performed on a server.

## Open verification item

The exact compatibility of 1C platform `8.3.27.2490` with PostgreSQL
`18.6-13.1C` must be confirmed from official documentation for that exact
combination. Ubuntu/package compatibility alone is not sufficient evidence.
