grep UID .env || echo "UID=$(id -u)" >> .env
grep GID .env || echo "GID=$(id -g)" >> .env

echo
docker-compose up -d

echo
docker ps
