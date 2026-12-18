MISP 3.0 Docker Ubuntu 24.04

Project created by Weliton Souza, lets connect " https://www.linkedin.com/in/weliton-souza/ "

This project can be used to create two Docker containers running Ubuntu 24.04 with MISP 3.0 ("Malware Information Sharing Platform").

## MISP 3.0

By default the image builds the `3.0` branch of MISP. To pin a release, set `MISP_VERSION` (e.g. `v3.0.1`) in `web/files/template_build.env` before running `2-Build_MISP_Image.sh`. `MISP_MODULES_VERSION` (e.g. `v3.1.9`) and `MARIADB_TAG` work the same way.

What changed compared to the 2.5 scripts:

| Item | 2.5 | 3.0 |
|---|---|---|
| MISP branch | `2.5` | `3.0` (or the tag in `MISP_VERSION`) |
| Database schema (new install) | `INSTALL/MYSQL.sql` | `INSTALL/MARIADB.sql` (MariaDB **>= 10.11**, collation `utf8mb4_uca1400_ai_ci`) |
| Admin initialisation | `cake userInit -q` | `cake User init` |
| Bring the instance live | `cake live 1` | `cake Admin live 1` |
| `SimpleBackgroundJobs.enabled` | set to `true` | removed (supervisor is the only worker backend) |
| `Security.advanced_authkeys` | set to `true` | removed (advanced authkeys are always on) |
| Workers | default, email, cache, prio, update | + `scheduler` (`cake scheduler_worker`) |
| misp-modules | `poetry install --with unstable`, `misp-modules -s` | `pip install .[all]`; `-s` removed (in 3.x it expects a value and the service does not start) |
| `stix2.sh` | `git pull origin 2.5` | no pull (on 3.0 it would merge the 2.5 branch); only submodules + pip |
| Minimum PHP | 8.1 | 8.3 (Ubuntu 24.04 already ships it) |
| DB versioning | `db_version` | `schema_migrations` ledger; `db_version` frozen at 159. Monitor `migrations_pending` / `migrations_failed` |

## Upgrading an existing 2.5 instance to 3.0

**Do not** run `3-Create_MISP_Containers.sh` on an existing instance (it generates new passwords and recreates everything). Use:

```
$ tmux            # or screen: the conversion can take hours on large instances
$ ./4-Upgrade_MISP_2.5_to_3.0.sh          # or ./4-Upgrade_MISP_2.5_to_3.0.sh v3.0.1
```

The script checks MariaDB (>= 10.11), backs up the database and `app/Config` + `.gnupg` to `/srv/MISP/backup-pre-3.0-*`, shows the disk space needed (~3.5x the size of the `attributes` table), updates the code inside `misp_web`, installs the `scheduler` worker and runs `cake Admin runUpgrade`, which takes the instance **offline** while it converts the attribute values into the new `attribute_values` table. Afterwards the correlations and the log history are rebuilt in the background. Details: [docs/UPGRADE.md](https://github.com/MISP/MISP/blob/3.0/docs/UPGRADE.md).

Test on staging first: in 3.0, case variants (`evil.com` / `EVIL.com`) stop being duplicates, and syncing with 2.x instances can reject them.

The MISP containers needs at least a MySQL container to store the data. By default it listen to port 443 and port 80, which is redirected to 443.

The build is based on Ubuntu 24.04 and will install all the required components, using the " INSTALL.sh " script.

Follow configurations and improvements performed:

    Optimization of the PHP environment (php.ini) to match the MISP recommended values

    Creation of the database with MariaDB (>= 10.11, required by MISP 3.0; tag configurable in `MARIADB_TAG`).

    Configure Static IPs for MISP_WEB and MISP_DB.

    Enabled new " SimpleBackGroudJobs " as default way to manage Workers

    Generation of the admin PGP key

    Enabled password complexity

    Installation and Enabled MISP Modules

    Installation and Configuration of CLAMAV

    Installation and Configuration of cron

    Installation and Configuration of rsyslog

    Installation and Tunning about all Security Audit, PHP Settings, PHP Extensions, PHP Dependencies and Attachment scan module.

    Defining default Passwords really Strong with long 65 carachters:
        GPG_PASSPHRASE
        SECURITY_ENCRYPTION_KEY
        MYSQL_PASSWORD
        MYSQL_ROOT_PASSWORD

    MISP_DB Container:
        Enable MariaDB " performance_schema "
        Include " my.cnf " tunning filed:
            It will redirect 50% of CPU to be used by " innodb_buffer_pool_instances, innodb_read_io_threads and innodb_write_io_threads "
            It will redirect 60% of POD server memory directly for Database
                If you want you can change this value directly on " misp_db " container inside file ( /etc/bash.bashrc ) and search from the lasts two variables ( " num_cpu " and " ram_total " )

Building your image and containers: Only RUN one by one of those files in the follow order and wait finish:

$ ( 1_Install_Docker.sh    x    2-Build_MISP_Image.sh    3-Create_MISP_Containers.sh )

$ 1-) If you don´t have Docker installed yeat only run " 1_Install_Docker.sh "
 
$ 2-) Once you have Docker installed propertly RUN: " 2-Build_MISP_Image.sh "

$ 3-) After complete BUILD Image RUN: " 3-Create_MISP_Containers.sh " to create MISP Containers.

$ 4-) When image below apears you can access your instance directly using your IP as example: " https://192.168.1.5 "
$ ATTENTION !!!! ---> Will be generated a file asked " password.txt " and I recommend you save this information in some Key Vault and after REMOVE the file.

# Building your image

## Fetch files
```
$ git clone https://github.com/rpontes343/misp_docker
$ cd misp_docker
$ chmod +x *.sh
$ chmod +x web/*.sh
$ chmod +x files/*.sh
```

## Install Docker
```
$ ./1_Install_Docker.sh

## Build MISP Images
```
$ ./2-Build_MISP_Image.sh

## Run containers
```
$ ./3-Create_MISP_Containers.sh
```
