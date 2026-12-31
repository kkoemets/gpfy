#!/bin/bash

echo "              ___       "
echo "             /  _|      "
echo "   __ _ _ __\| |_ _   _ "
echo "  / _\` | '_\|  _| | | |"
echo " | (_| | |_) | | | |_| |"
echo "  \__, | .__/|_|  \__, |"
echo "   __/ | |         __/ |"
echo "  |___/|_|        |___/ "
echo "                        "

# Check if Docker is installed
if ! [ -x "$(command -v docker)" ]; then
  echo "Docker is not installed."
  echo "Do you want to install it now? (y/n)"
  read -r install_docker
  if [ "$install_docker" = "y" ]; then
    curl -fsSL https://get.docker.com -o get-docker.sh
    sh get-docker.sh
    echo "Docker installed successfully."
  else
    echo "Docker installation cancelled by user. Exiting script."
    exit 1
  fi
else
  echo "Docker is already installed."
fi

# Find Docker Compose: the plugin or the standalone binary
if docker compose version >/dev/null 2>&1; then
  COMPOSE=(docker compose)
elif docker-compose version >/dev/null 2>&1; then
  COMPOSE=(docker-compose)
else
  echo "Docker Compose is not installed, see https://docs.docker.com/compose/install/. Exiting script."
  exit 1
fi

# The Docker Compose file: first argument, DOCKER_COMPOSE_FILE variable or the development file
DOCKER_COMPOSE_FILE="${1:-${DOCKER_COMPOSE_FILE:-docker-compose.dev.yaml}}"
if [ ! -f "$DOCKER_COMPOSE_FILE" ]; then
  echo "$DOCKER_COMPOSE_FILE does not exist. Exiting script."
  exit 1
fi

# Another Compose file would recreate the old containers and start a second bot with the same token
if ! grep -q '^name: gpfy-prod$' "$DOCKER_COMPOSE_FILE" &&
  [ -n "$(docker ps -aq --filter label=com.docker.compose.project=gpfy-prod)" ]; then
  echo "The production stack exists on this machine. Run: bash start.sh docker-compose.prod.yaml"
  exit 1
fi

# client/data/db8 only exists after a complete migration, see docker/migrate-mongodb.sh
if [ ! -d client/data/db8 ]; then
  if [ -d client/data/db ]; then
    echo "client/data/db holds MongoDB 4.0 data that has not been migrated yet."
    echo "Stop the old containers and run: bash docker/migrate-mongodb.sh $DOCKER_COMPOSE_FILE"
    exit 1
  fi
  mkdir -p client/data/db8 || exit 1
fi

# List of container names
container_names=(bot-database crypto-data-api telegram-client)

# Function to check if a container is running
is_container_running() {
  local container_name="$1"
  if "${COMPOSE[@]}" -f "$DOCKER_COMPOSE_FILE" ps | grep "$container_name" | grep "Up" >/dev/null; then
    return 0
  else
    return 1
  fi
}

running_containers=()
not_running_containers=()
for container_name in "${container_names[@]}"; do
  if is_container_running "$container_name"; then
    running_containers+=("$container_name")
  else
    not_running_containers+=("$container_name")
  fi
done

# Check if .env file exists
if [ ! -f .env ]; then
  echo "Creating .env file..."
  touch .env
fi
chmod 600 .env
# Check if .env file is empty
if ! grep -q TELEGRAM_BOT_TOKEN .env; then
  echo "Provide your Telegram bot token:"
  read -r token
  # Save to .env file
  echo TELEGRAM_BOT_TOKEN="$token" >>.env
  if ! grep -q DB_PASSWORD .env; then
    echo DB_USER=root >>.env
    echo DB_PASSWORD="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')" >>.env
  fi
else
  echo "Bot token is already configured, do you want update it? (y/n)"
  read -r update_token
  if [ "$update_token" = "y" ]; then
    echo "Enter the new value for Telegram bot token:"
    read -r new_value
    sed -i "s/^TELEGRAM_BOT_TOKEN=.*$/TELEGRAM_BOT_TOKEN=$new_value/" .env
    echo "Telegram bot token has been updated."
  fi
fi

# Function to update a container
update_container() {
  local container_name="$1"
  if is_container_running "$container_name"; then
    echo "Stopping $container_name container..."
    "${COMPOSE[@]}" -f "$DOCKER_COMPOSE_FILE" stop "$container_name"
  fi
  echo "Building and starting $container_name container..."
  "${COMPOSE[@]}" -f "$DOCKER_COMPOSE_FILE" --env-file .env up --build -d "$container_name"
  echo "Container $container_name started successfully 🚀"
}

echo "Current state of containers from $DOCKER_COMPOSE_FILE:"

if [ ${#running_containers[@]} -gt 0 ]; then
  echo "Do you want to update a specific container? (y/n)"
  read -r update_container_prompt
  if [ "$update_container_prompt" = "y" ]; then
    PS3="Select the container to update: "
    select container_name in "${running_containers[@]}"; do
      if [ -n "$container_name" ]; then
        update_container "$container_name"
        exit 0
      else
        echo "Invalid selection. Try again."
      fi
    done
  fi
else
  echo "Starting all containers."
  "${COMPOSE[@]}" -f "$DOCKER_COMPOSE_FILE" --env-file .env up --build -d
  echo "All containers started successfully 🚀"
  exit 0
fi

if [ ${#not_running_containers[@]} -gt 0 ]; then
  echo "Do you want to start a specific container? (y/n)"
  read -r update_container_prompt
  if [ "$update_container_prompt" = "y" ]; then
    PS3="Select the container to start: "
    select container_name in "${not_running_containers[@]}"; do
      if [ -n "$container_name" ]; then
        update_container "$container_name"
        exit 0
      else
        echo "Invalid selection. Try again."
      fi
    done
  else
    echo "Exiting script without starting any containers."
    exit 0
  fi
else
  echo "All containers are running 🚀"
fi
