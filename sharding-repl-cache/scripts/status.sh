#!/usr/bin/env bash
#
# Проверка стенда:
#   * общее количество документов;
#   * количество документов на каждом узле каждого шарда;
#   * состав и роли (PRIMARY/SECONDARY) групп репликации.
#
set -euo pipefail

cd "$(dirname "$0")/.."

echo "=== Всего документов (через mongos_router) ==="
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
use somedb
print("somedb.helloDoc: " + db.helloDoc.countDocuments());
EOF

count_on_node() {
  local service=$1 port=$2
  echo
  echo "--- $service ---"
  docker compose exec -T "$service" mongosh --port "$port" --quiet <<'EOF'
db.getMongo().setReadPref("secondaryPreferred");
const st = rs.status();
const me = st.members.find(m => m.self);
use somedb
print("replica set: " + st.set + ", роль: " + me.stateStr + ", документов: " + db.helloDoc.countDocuments());
EOF
}

echo
echo "=== Группа репликации shard1 ==="
count_on_node shard1-1 27018
count_on_node shard1-2 27018
count_on_node shard1-3 27018

echo
echo "=== Группа репликации shard2 ==="
count_on_node shard2-1 27019
count_on_node shard2-2 27019
count_on_node shard2-3 27019

echo
echo "=== Состав шардов, как их видит роутер ==="
docker compose exec -T mongos_router mongosh --port 27020 --quiet \
  --eval 'db.adminCommand("listShards").shards.forEach(s => print(s._id + " -> " + s.host))'

echo
echo "=== Redis ==="
docker compose exec -T redis redis-cli ping

echo
echo "=== Ответ приложения (http://localhost:8080/) ==="
curl --silent http://localhost:8080/ || echo "приложение недоступно"
echo
echo
echo "Проверить скорость работы кеша: ./scripts/check-cache.sh"
