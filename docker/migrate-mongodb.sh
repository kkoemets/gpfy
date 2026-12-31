#!/bin/bash
# Copies the `bot` database from the MongoDB 4.0 files in client/data/db to a new MongoDB 8.0 data
# directory, client/data/db8. MongoDB 8 cannot open the 4.0 files directly.
#
# Usage, with the old stack stopped: bash docker/migrate-mongodb.sh <compose file>
#
# The old directory is only ever mounted read-only: MongoDB 4.0 runs on a temporary copy of it.
# The data is restored into client/data/db8.partial, which is renamed to client/data/db8 after it has been
# verified. An interrupted run therefore never leaves a client/data/db8 behind, and can simply be repeated.
# The new database is started from the compose file, so it gets the credentials from .env.
set -euo pipefail

OLD_IMAGE="mongo:4.0.3"
NEW_IMAGE="mongo:8.0.40"
DATABASE="bot"
PREFIX="gpfy-mongo-migration"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
DATA_DIR="$PWD/client/data"
OLD_DIR="$DATA_DIR/db"
NEW_DIR="$DATA_DIR/db8"
PARTIAL_DIR="$DATA_DIR/db8.partial"
ID="$PREFIX-$$"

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

# The data files belong to the container user, so they are handled as root in a container.
in_data_dir() {
  docker run --rm --network none --entrypoint sh -v "$DATA_DIR:/host" -v "$OLD_DIR:/host/db:ro" "$NEW_IMAGE" -c "$1"
}

for image in "$OLD_IMAGE" "$NEW_IMAGE"; do
  docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image"
done

CONTAINERS="$(docker ps -a --filter "name=$PREFIX-" --format '{{.Names}}' | tr '\n' ' ')"
VOLUMES="$(docker volume ls --filter "name=$PREFIX-" --format '{{.Name}}' | tr '\n' ' ')"
if [ -n "$CONTAINERS$VOLUMES" ]; then
  echo "Another migration is running or was killed. If none is running, remove what it left behind and retry:" >&2
  [ -z "$CONTAINERS" ] || echo "  docker rm -fv $CONTAINERS" >&2
  [ -z "$VOLUMES" ] || echo "  docker volume rm $VOLUMES" >&2
  exit 1
fi
for dir in "$OLD_DIR" "$NEW_DIR" "$PARTIAL_DIR"; do
  [ -z "$(docker ps -q --filter "volume=$dir")" ] || fail "a running container uses $dir, stop the stack first"
done
in_data_dir '[ -f /host/db/WiredTiger ]' || fail "$OLD_DIR does not contain a MongoDB database"
in_data_dir '[ ! -s /host/db/mongod.lock ]' ||
  fail "MongoDB is still running on $OLD_DIR or was not stopped cleanly. Start and stop it with the old compose file, then retry"
in_data_dir '[ ! -e /host/db8 ] || [ -z "$(ls -A /host/db8)" ]' ||
  fail "$NEW_DIR already contains data, refusing to touch it. Move it away to migrate again"
in_data_dir '[ ! -e /host/db8.partial ] || { echo "Removing the incomplete result of an earlier run..."; rm -rf /host/db8.partial; }'

OVERRIDE_FILE="$(mktemp)"
SUCCEEDED=""
cleanup() {
  rm -f "$OVERRIDE_FILE"
  docker rm -fv "$ID-old" "$ID-new" >/dev/null 2>&1 || true
  docker volume rm "$ID-copy" >/dev/null 2>&1 || true
  if docker volume inspect "$ID-copy" >/dev/null 2>&1; then
    echo "WARNING: could not remove the temporary copy of the data. Remove it with:" >&2
    echo "  docker rm -fv $ID-old; docker volume rm $ID-copy" >&2
  fi
  if [ -z "$SUCCEEDED" ]; then
    echo "Migration did NOT complete. $OLD_DIR is unchanged and $NEW_DIR was not created. Run the script again." >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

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

# Prints the name, the number of documents and a content hash of every collection, and its index definitions.
# The index version, namespace and "background" are left out, because MongoDB 8 stores them differently or not at all.
read -r -d '' SUMMARY_JS <<'E_JS' || true
function plain(x) {
  if (x === null || typeof x !== "object") return x;
  if (typeof x.toNumber === "function") return x.toNumber();
  if (Array.isArray(x)) return x.map(plain);
  var copy = {};
  Object.keys(x).forEach(function (k) { copy[k] = plain(x[k]); });
  return copy;
}
function describeIndex(index) {
  var sorted = {};
  Object.keys(index).sort().forEach(function (k) {
    if (["v", "ns", "background"].indexOf(k) < 0) sorted[k] = plain(index[k]);
  });
  return JSON.stringify(sorted);
}
var hashes = d.runCommand({ dbHash: 1 }).collections;
d.getCollectionNames().filter(function (n) { return n.indexOf("system.") !== 0; }).sort().forEach(function (n) {
  print("  " + n + " " + d.getCollection(n).find().itcount() + " " + hashes[n]);
  d.getCollection(n).getIndexes().map(describeIndex).sort().forEach(function (i) { print("    index " + i); });
});
E_JS

old_shell() {
  docker exec "$ID-old" mongo --quiet --eval "var d = db.getSiblingDB('$DATABASE'); $1"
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
warn_other_databases() {
  [ -z "$OTHER_DATABASES" ] || echo "WARNING: these other databases are NOT copied: $OTHER_DATABASES" >&2
}

echo "Copying the MongoDB 4.0 files to a temporary volume..."
docker volume create "$ID-copy" >/dev/null
docker run --rm --network none --entrypoint cp -v "$OLD_DIR:/old:ro" -v "$ID-copy:/copy" "$OLD_IMAGE" -a /old/. /copy/

echo "Starting MongoDB 4.0 on the copy, without a network..."
docker run -d --name "$ID-old" --network none -v "$ID-copy:/data/db" "$OLD_IMAGE" >/dev/null
wait_for "$ID-old" mongo --quiet --eval 'db.adminCommand("ping").ok || quit(1)'

OTHER_DATABASES="$(old_shell "print(db.adminCommand({ listDatabases: 1 }).databases.map(function (x) { return x.name; }).filter(function (n) { return ['admin', 'config', 'local', '$DATABASE'].indexOf(n) < 0; }).join(', '));")"
warn_other_databases
OLD_SUMMARY="$(old_shell "$SUMMARY_JS")"
[ -n "$OLD_SUMMARY" ] || fail "database '$DATABASE' has no collections in $OLD_DIR"

echo "Starting MongoDB 8.0 on $PARTIAL_DIR..."
in_data_dir 'mkdir /host/db8.partial'
cat >"$OVERRIDE_FILE" <<E_YAML
services:
  bot-database:
    volumes:
      - type: bind
        source: "$PARTIAL_DIR"
        target: /data/db
E_YAML
"${COMPOSE[@]}" -f "$COMPOSE_FILE_PATH" -f "$OVERRIDE_FILE" --env-file .env \
  run -d --no-deps --name "$ID-new" bot-database >/dev/null
[ "$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data/db"}}{{.Source}}{{end}}{{end}}' "$ID-new")" = "$PARTIAL_DIR" ] ||
  fail "bot-database does not store its data in $PARTIAL_DIR"
wait_for "$ID-new" mongosh --nodb --quiet --eval "
  const e = process.env;
  connect('mongodb://' + encodeURIComponent(e.MONGO_INITDB_ROOT_USERNAME) + ':' + encodeURIComponent(e.MONGO_INITDB_ROOT_PASSWORD) + '@' + os.hostname() + ':27017/admin').runCommand({ ping: 1 });"

echo "Copying database '$DATABASE'. A warning about restoring between versions is expected, the result is compared below..."
docker exec "$ID-new" bash -c 'umask 077 && mongosh --nodb --quiet --eval "print(\"password: \" + JSON.stringify(process.env.MONGO_INITDB_ROOT_PASSWORD))" > /tmp/restore.yaml'
docker exec "$ID-old" mongodump --quiet --db "$DATABASE" --archive |
  docker exec -i "$ID-new" bash -c 'mongorestore --config /tmp/restore.yaml --username "$MONGO_INITDB_ROOT_USERNAME" --authenticationDatabase admin --nsInclude "$1.*" --stopOnError --archive' _ "$DATABASE"

NEW_SUMMARY="$(new_shell "$SUMMARY_JS")"
echo "Collections in MongoDB 4.0 (name, documents, content hash, indexes):"
echo "$OLD_SUMMARY"
echo "Collections in MongoDB 8.0 (name, documents, content hash, indexes):"
echo "$NEW_SUMMARY"
[ "$OLD_SUMMARY" = "$NEW_SUMMARY" ] || fail "the documents or indexes differ"

docker stop -t 60 "$ID-new" >/dev/null
[ "$(docker inspect -f '{{.State.ExitCode}}' "$ID-new")" = "0" ] || fail "MongoDB 8.0 did not stop cleanly"
docker rm -v "$ID-new" >/dev/null
in_data_dir '[ ! -e /host/db8 ] || rmdir /host/db8; mv -T /host/db8.partial /host/db8'

SUCCEEDED="yes"
warn_other_databases
echo "Migration complete. The old files in $OLD_DIR are unchanged, keep them until the new stack has proven itself."
