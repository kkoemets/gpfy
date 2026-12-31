#!/bin/bash
# Copies the `bot` database from the MongoDB 4.0 files in client/data/db to a new MongoDB 8.0 data
# directory, client/data/db8. MongoDB 8 cannot open the 4.0 files directly.
#
# Usage, with the old stack stopped: bash docker/migrate-mongodb.sh <compose file>
#
# The old directory is only ever mounted read-only: MongoDB 4.0 runs on a temporary copy of it.
# The new database is started from the compose file, so it gets the credentials from .env.
set -euo pipefail

OLD_IMAGE="mongo:4.0.3"
NEW_IMAGE="mongo:8.0.40"
DATABASE="bot"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
OLD_DIR="$PWD/client/data/db"
NEW_DIR="$PWD/client/data/db8"
ID="gpfy-mongo-migration-$$"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

[ $# -eq 1 ] && [ -f "$1" ] || fail "usage: bash docker/migrate-mongodb.sh <compose file>"
COMPOSE_FILE_PATH="$1"
[ -f .env ] || fail ".env not found in $PWD"
[ -d "$OLD_DIR" ] || fail "$OLD_DIR does not exist, there is nothing to migrate"

if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif docker-compose version >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  fail "Docker Compose is not installed"
fi
COMPOSE+=(-f "$COMPOSE_FILE_PATH" --env-file .env)

# The data files belong to the container user, so they are inspected as root in a container.
in_old_dir() {
  docker run --rm --network none --entrypoint sh -v "$OLD_DIR:/old:ro" "$OLD_IMAGE" -c "$1"
}

for image in "$OLD_IMAGE" "$NEW_IMAGE"; do
  docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image"
done

for dir in "$OLD_DIR" "$NEW_DIR"; do
  [ -z "$(docker ps -q --filter "volume=$dir")" ] || fail "a running container uses $dir, stop the stack first"
done
in_old_dir '[ -f /old/WiredTiger ]' || fail "$OLD_DIR does not contain a MongoDB database"
in_old_dir '[ ! -s /old/mongod.lock ]' ||
  fail "MongoDB is still running on $OLD_DIR or was not stopped cleanly. Start and stop it with the old compose file, then retry"
if [ -e "$NEW_DIR" ]; then
  [ -z "$(docker run --rm --network none --entrypoint ls -v "$NEW_DIR:/new:ro" "$NEW_IMAGE" -A /new)" ] ||
    fail "$NEW_DIR already contains data, refusing to touch it. Move it away to migrate again"
fi

STARTED_NEW=""
SUCCEEDED=""
cleanup() {
  docker rm -f "$ID-old" >/dev/null 2>&1 || true
  docker volume rm "$ID-copy" >/dev/null 2>&1 || true
  if docker volume inspect "$ID-copy" >/dev/null 2>&1; then
    echo "WARNING: could not remove the temporary copy of the data. Remove it with:" >&2
    echo "  docker rm -f $ID-old; docker volume rm $ID-copy" >&2
  fi
  if [ -n "$STARTED_NEW" ]; then
    docker stop -t 60 "$ID-new" >/dev/null 2>&1 || true
    docker rm "$ID-new" >/dev/null 2>&1 || true
  fi
  if [ -z "$SUCCEEDED" ]; then
    echo "Migration did NOT complete. $OLD_DIR is unchanged." >&2
    if [ -n "$STARTED_NEW" ]; then
      echo "Do not start the new stack. Move $NEW_DIR away before the next attempt." >&2
    fi
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

wait_for() {
  local container="$1"
  shift
  for _ in $(seq 1 90); do
    if docker exec "$container" "$@" >/dev/null 2>&1; then
      return 0
    fi
    [ "$(docker inspect -f '{{.State.Running}}' "$container")" = "true" ] || break
    sleep 1
  done
  docker logs --tail 30 "$container" >&2
  fail "$container did not become ready"
}

echo "Copying the MongoDB 4.0 files to a temporary volume..."
docker volume create "$ID-copy" >/dev/null
docker run --rm --network none --entrypoint cp -v "$OLD_DIR:/old:ro" -v "$ID-copy:/copy" "$OLD_IMAGE" -a /old/. /copy/

echo "Starting MongoDB 4.0 on the copy, without a network..."
docker run -d --name "$ID-old" --network none -v "$ID-copy:/data/db" "$OLD_IMAGE" >/dev/null
wait_for "$ID-old" mongo --quiet --eval 'db.adminCommand("ping").ok || quit(1)'

# Prints one line per collection: name, number of documents and a hash of their content
SUMMARY_JS='var h = d.runCommand({ dbHash: 1 }).collections; d.getCollectionNames().filter(function (n) { return n.indexOf("system.") !== 0; }).sort().forEach(function (n) { print("  " + n + " " + d.getCollection(n).find().itcount() + " " + h[n]); });'
old_summary() {
  docker exec "$ID-old" mongo --quiet --eval "var d = db.getSiblingDB('$DATABASE'); $SUMMARY_JS"
}
# Reads the credentials from the container environment, so they never appear in a process list.
new_shell() {
  docker exec "$ID-new" mongosh --nodb --quiet --eval "
    const e = process.env;
    const user = encodeURIComponent(e.MONGO_INITDB_ROOT_USERNAME);
    const password = encodeURIComponent(e.MONGO_INITDB_ROOT_PASSWORD);
    // The container address, because the temporary server of the first start only listens on localhost.
    const d = connect('mongodb://' + user + ':' + password + '@' + os.hostname() + ':27017/$DATABASE?authSource=admin');
    $1"
}

OLD_SUMMARY="$(old_summary)"
[ -n "$OLD_SUMMARY" ] || fail "database '$DATABASE' has no collections in $OLD_DIR"

echo "Starting MongoDB 8.0 on $NEW_DIR..."
STARTED_NEW="yes"
"${COMPOSE[@]}" run -d --no-deps --name "$ID-new" bot-database >/dev/null
wait_for "$ID-new" mongosh --nodb --quiet --eval "
  const e = process.env;
  connect('mongodb://' + encodeURIComponent(e.MONGO_INITDB_ROOT_USERNAME) + ':' + encodeURIComponent(e.MONGO_INITDB_ROOT_PASSWORD) + '@' + os.hostname() + ':27017/admin').runCommand({ ping: 1 });"
[ "$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data/db"}}{{.Source}}{{end}}{{end}}' "$ID-new")" = "$NEW_DIR" ] ||
  fail "bot-database in $COMPOSE_FILE_PATH does not store its data in $NEW_DIR"
[ -z "$(new_shell "$SUMMARY_JS")" ] || fail "database '$DATABASE' already has data in $NEW_DIR"

echo "Copying database '$DATABASE'. A warning about restoring between versions is expected, the result is compared below..."
docker exec "$ID-new" bash -c 'umask 077 && mongosh --nodb --quiet --eval "print(\"password: \" + JSON.stringify(process.env.MONGO_INITDB_ROOT_PASSWORD))" > /tmp/restore.yaml'
docker exec "$ID-old" mongodump --quiet --db "$DATABASE" --archive |
  docker exec -i "$ID-new" bash -c 'mongorestore --config /tmp/restore.yaml --username "$MONGO_INITDB_ROOT_USERNAME" --authenticationDatabase admin --nsInclude "$1.*" --stopOnError --archive' _ "$DATABASE"

NEW_SUMMARY="$(new_shell "$SUMMARY_JS")"
echo "Collections in MongoDB 4.0 (name, documents, content hash):"
echo "$OLD_SUMMARY"
echo "Collections in MongoDB 8.0 (name, documents, content hash):"
echo "$NEW_SUMMARY"
[ "$OLD_SUMMARY" = "$NEW_SUMMARY" ] || fail "the document counts or contents differ"

SUCCEEDED="yes"
echo "Migration complete. The old files in $OLD_DIR are unchanged, keep them until the new stack has proven itself."
