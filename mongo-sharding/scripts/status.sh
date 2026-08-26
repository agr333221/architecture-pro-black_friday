#!/usr/bin/env bash
#
# Проверка: общее количество документов и количество документов на каждом шарде.
#
set -euo pipefail

cd "$(dirname "$0")/.."

# Скрипт передаем через --eval, а не в stdin: иначе mongosh считает ввод сессией
# REPL и подмешивает в вывод свои приглашения вида "test>".
mongo_eval() {
  local service=$1 port=$2 script=$3
  docker compose exec -T "$service" mongosh --port "$port" --quiet --eval "$script"
}

count_docs() {
  local service=$1 port=$2
  printf '  %-10s ' "$service"
  mongo_eval "$service" "$port" '
    const db2 = db.getSiblingDB("somedb");
    print("somedb.helloDoc: " + db2.helloDoc.countDocuments());'
}

echo "=== Всего документов (через mongos_router) ==="
count_docs mongos_router 27020

echo
echo "=== Документов на каждом шарде ==="
count_docs shard1 27018
count_docs shard2 27019

echo
echo "=== Состав шардов, как их видит роутер ==="
mongo_eval mongos_router 27020 \
  'db.adminCommand("listShards").shards.forEach(s => print("  " + s._id + " -> " + s.host))'

echo
echo "=== Ответ приложения (http://localhost:8080/) ==="
curl --silent http://localhost:8080/ || echo "приложение недоступно"
echo
