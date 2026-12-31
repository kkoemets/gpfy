# gpfy

Crypto-related Telegram bot

Live version: https://telegram.me/gpfy_bot

### 1. Prerequisites

##### 1.1. List of prerequisites to run the applications

##### 1.1.1. Just start the bot

Head to section 3. and follow the instructions.

##### 1.1.2. In Docker

1. Docker: `https://docs.docker.com/get-docker/`
2. Docker Compose: `https://docs.docker.com/compose/install/`

##### 1.1.3. Locally

1. Node.js 22.22.2 or newer: `https://nodejs.org/en/download/`
2. Python 3.13: `https://www.python.org/downloads/`

### 2. Getting started on development environment

#### 2.1. Installation

1. Clone the repository: `git clone gfpy`
2. Install dependencies:
   - In `crypto-data`: run `npm ci && npm run build`
   - In `crypto-data-api`: run `npm ci`
   `crypto-data-api` links `crypto-data` via local file dependency (`file:../crypto-data`), so no manual `npm pack` copy step is needed.
   When you change a dependency, commit the updated `package-lock.json`. After a change in `crypto-data`, run
   `npm install` in `crypto-data-api` too, because its lockfile lists the dependencies of both packages.
   For further details please refer to `docker-compose.dev.yaml`.
3. Install Python dependencies: `pip install -r requirements-dev.txt` in `client` directory. To run the client you
   need to have environment variables set up, see `configuration.py`. For further questions please refer
   to `docker-compose.dev.yaml` file.
4. Start mongoDB: `docker compose -f docker-compose.dev.yaml up -d bot-database`. For further questions please refer
   to `docker-compose.dev.yaml` file.

The development stack publishes MongoDB (27017) and the API (3001) on `127.0.0.1` only.

#### 2.2. Tests

- In `client`: `python -m unittest discover -s tests`
- In `crypto-data`: `npm test`
- In `crypto-data-api`: `npm test` and `npm run test:e2e`

Many of the Node tests call live third-party sites.

### 3. Running in Docker

There are two Compose files:

| File | Use | Code and dependencies |
| --- | --- | --- |
| `docker-compose.dev.yaml` | development | mounted from the checkout, installed when a container starts |
| `docker-compose.prod.yaml` | production | built into the images; no published ports, log size limits, project name `gpfy-prod` |

Run in terminal from project root to get started with instructions:

* `bash start.sh` for the development stack
* `bash start.sh docker-compose.prod.yaml` for the production stack

Or start the production stack directly. With the Compose plugin, use `docker compose` instead of `docker-compose` in all
commands:

```bash
mkdir -p client/data/db8   # new installations only, see section 4 if client/data/db exists
docker-compose -f docker-compose.prod.yaml up --build -d
```

MongoDB does not start when `client/data/db8` is missing ("bind source path does not exist"). This is intended: it would
otherwise start with an empty database next to data that has not been migrated.

The bot token and the database credentials are read from `.env`, which has to stay private: `chmod 600 .env`.

### 4. MongoDB migration

MongoDB 8 cannot open the data files of the MongoDB 4.0 server that older versions of this project used. MongoDB 8
therefore stores its data in a new directory, `client/data/db8`, and `docker/migrate-mongodb.sh` copies the `bot`
database into it. A new installation without `client/data/db` does not need this.

The commands assume that the old version ran with the Compose project name `gpfy` and a file that `docker-compose` finds
on its own. Otherwise add `-f <old compose file>` and use the names that `docker ps -a` shows.

#### 4.1. Requirements

- Free disk space for about three times `client/data/db` (temporary copy, new database, backup), plus the images
- ARM64: ARMv8.2-A or newer, `grep -c atomics /proc/cpuinfo` is not 0. x86-64: AVX, `grep -c avx /proc/cpuinfo` is not 0

#### 4.2. Migrate

1. Prepare while the old version is still running. Note the commit and local changes for a rollback, update and build:

   ```bash
   git rev-parse HEAD > ~/gpfy-old-commit
   git diff > ~/gpfy-local-changes.patch
   git checkout -- .
   git pull
   chmod 600 .env
   docker-compose -f docker-compose.prod.yaml build
   ```

2. Note the restart policies of the old containers, then stop the containers without removing them. They hold their
   installed packages, so a rollback only has to start them again:

   ```bash
   docker inspect -f 'docker update --restart={{or .HostConfig.RestartPolicy.Name "no"}} {{slice .Name 1}}' \
     gpfy-bot-database-1 gpfy-crypto-data-api-1 gpfy-telegram-client-1 > ~/gpfy-restore-restart-policies.sh
   docker-compose stop -t 60
   docker update --restart=no gpfy-bot-database-1 gpfy-crypto-data-api-1 gpfy-telegram-client-1
   ```

   Without the last command, Docker would start containers with the policy `always` again after a reboot, next to the new
   version.

3. Back up the data. The file is only readable by its owner:

   ```bash
   (umask 077 && sudo tar -czf ~/gpfy-db-backup.tgz -C client/data db)
   ```

4. Migrate, and continue only after "Migration complete":

   ```bash
   bash docker/migrate-mongodb.sh docker-compose.prod.yaml
   ```

5. Start the new version:

   ```bash
   docker-compose -f docker-compose.prod.yaml up -d
   ```

Always pass `-f docker-compose.prod.yaml` from now on. **Until the new version has proven itself, do not run
`docker system prune`, `docker container prune`, `docker network prune`, `git clean` or `docker-compose down` for the old
project:** they remove what a rollback needs.

The script mounts the old directory read-only and runs MongoDB 4.0 on a temporary copy. It restores into
`client/data/db8.partial`, compares the documents and index definitions of every collection, and only then renames the
directory to `client/data/db8`. After an interrupted or failed run, run it again. It refuses to run when a container still
uses one of the directories, when the old server was not stopped cleanly, or when `client/data/db8` already contains data.
It warns about databases other than `bot`, which it does not copy.

#### 4.3. Roll back

```bash
docker-compose -f docker-compose.prod.yaml down -t 60
git checkout "$(cat ~/gpfy-old-commit)"
git apply ~/gpfy-local-changes.patch   # only if the file is not empty
docker start gpfy-bot-database-1 gpfy-crypto-data-api-1 gpfy-telegram-client-1
sh ~/gpfy-restore-restart-policies.sh
```

The old version uses `client/data/db`, which still has the state from before the migration. Everything that users changed
after the migration stays in `client/data/db8` only. Do not change the database credentials in `.env` while a rollback is
still possible. To migrate again after a rollback, move `client/data/db8` away first.

#### 4.4. Clean up

When the new version has proven itself, remove the old containers with
`docker rm -v gpfy-bot-database-1 gpfy-crypto-data-api-1 gpfy-telegram-client-1`, then `client/data/db` and the files in `~`
that were created above.

License MIT © 2021-2023 Kristjan Koemets.
