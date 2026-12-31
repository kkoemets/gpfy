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
| `docker-compose.prod.yaml` | production | built into the images; no published ports, log size limits, project name `gpfy` |

Run in terminal from project root to get started with instructions:

* `bash start.sh` for the development stack
* `bash start.sh docker-compose.prod.yaml` for the production stack

Or start the production stack directly: `docker compose -f docker-compose.prod.yaml up --build -d`. With the standalone
binary, use `docker-compose` instead of `docker compose` in all commands.

The bot token and the database credentials are read from `.env`, which has to stay private: `chmod 600 .env`.

### 4. MongoDB migration

MongoDB 8 cannot open the data files of the MongoDB 4.0 server that older versions of this project used. MongoDB 8
therefore stores its data in a new directory, `client/data/db8`, and `docker/migrate-mongodb.sh` copies the `bot`
database into it. A new installation without `client/data/db` does not need this.

#### 4.1. Requirements

- Free disk space for two more copies of `client/data/db`
- x86-64: a CPU with AVX (`grep -c avx /proc/cpuinfo`). ARM64: ARMv8.2-A or newer (`grep -c atomics /proc/cpuinfo`)

#### 4.2. Migrate

1. Stop the old stack with the Compose file that it was started with, so that MongoDB closes its files cleanly:
   `docker compose -f <old compose file> down -t 60`
2. Back up the data, for example `sudo tar -czf ~/gpfy-db-backup.tgz -C client/data db`, and restrict the backup:
   `sudo chmod 600 ~/gpfy-db-backup.tgz`
3. Run `bash docker/migrate-mongodb.sh docker-compose.prod.yaml` (or with `docker-compose.dev.yaml`)
4. Start the new stack: `docker compose -f docker-compose.prod.yaml up --build -d`

The script mounts the old directory read-only and runs MongoDB 4.0 on a temporary copy. It refuses to run when a
container still uses either directory, when the old server was not stopped cleanly, or when `client/data/db8` already
contains data. At the end it compares the number of documents and a hash of their content for every collection. If it
fails, the old directory is unchanged: move `client/data/db8` away before the next attempt, and do not start the new
stack in between.

#### 4.3. Roll back

1. Stop the new stack: `docker compose -f docker-compose.prod.yaml down -t 60`
2. Check out the previous version and start it with the old Compose file. It uses `client/data/db`, which still has the
   state from before the migration. Everything that users changed after the migration stays in `client/data/db8` only.

Remove `client/data/db` and the backup when the new version has proven itself.

License MIT © 2021-2023 Kristjan Koemets.
