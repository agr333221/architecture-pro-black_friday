#!/usr/bin/env bash
#
# Проверка стенда:
#   * общее количество документов;
#   * количество документов на каждом узле каждого шарда;
#   * состав и роли (PRIMARY/SECONDARY) групп репликации.
#
set -euo pipefail

cd "$(dirname "$0")/.."

# Скрипт передаем через --eval, а не в stdin: иначе mongosh считает ввод сессией
# REPL и подмешивает в вывод свои приглашения вида "test>".
mongo_eval() {
  local service=$1 port=$2 script=$3
  docker compose exec -T "$service" mongosh --port "$port" --quiet --eval "$script"
}

echo "=== Всего документов (через mongos_router) ==="
mongo_eval mongos_router 27020 '
  const db2 = db.getSiblingDB("somedb");
  print("somedb.helloDoc: " + db2.helloDoc.countDocuments());'

count_on_node() {
  local service=$1 port=$2
  printf '  %-10s ' "$service"
  mongo_eval "$service" "$port" '
    db.getMongo().setReadPref("secondaryPreferred");
    const st = rs.status();
    const me = st.members.find(m => m.self);
    const db2 = db.getSiblingDB("somedb");
    print("replica set: " + st.set +
          ", роль: " + me.stateStr +
          ", документов: " + db2.helloDoc.countDocuments());'
}

# Ждем, пока SECONDARY догонят PRIMARY.
# Без этого счетчики документов на репликах, снятые сразу после наполнения базы,
# отличаются от счетчика на PRIMARY - не из-за ошибки, а из-за лага репликации.
wait_replicated() {
  local service=$1 port=$2 rs_name=$3
  local lag
  for _ in $(seq 1 30); do
    lag=$(mongo_eval "$service" "$port" '
      const st = rs.status();
      const p = st.members.find(m => m.stateStr === "PRIMARY");
      const lags = st.members
        .filter(m => m.stateStr === "SECONDARY")
        .map(m => (p.optimeDate - m.optimeDate) / 1000);
      print(lags.length ? Math.max(...lags).toFixed(0) : "0");' 2>/dev/null | tr -d '\r\n ' || true)
    if [ "$lag" = "0" ]; then
      return 0
    fi
    sleep 1
  done
  echo "  предупреждение: реплики $rs_name отстают на ${lag}с"
}

echo
echo "=== Группа репликации shard1 ==="
wait_replicated shard1-1 27018 shard1
count_on_node shard1-1 27018
count_on_node shard1-2 27018
count_on_node shard1-3 27018

echo
echo "=== Группа репликации shard2 ==="
wait_replicated shard2-1 27019 shard2
count_on_node shard2-1 27019
count_on_node shard2-2 27019
count_on_node shard2-3 27019

echo
echo "=== Состав шардов, как их видит роутер ==="
mongo_eval mongos_router 27020 \
  'db.adminCommand("listShards").shards.forEach(s => print("  " + s._id + " -> " + s.host))'

echo
echo "=== Redis ==="
docker compose exec -T redis redis-cli ping

echo
echo "=== Ответ приложения (http://localhost:8080/) ==="
curl --silent http://localhost:8080/ || echo "приложение недоступно"
echo
echo
echo "Проверить скорость работы кеша: ./scripts/check-cache.sh"
