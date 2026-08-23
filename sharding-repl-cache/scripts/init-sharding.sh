#!/usr/bin/env bash
#
# Задание 4 (базируется на задании 3). Инициализация шардированного кластера MongoDB с репликацией.
#
#   1) replica set config-сервера;
#   2) replica set шарда 1 из трех узлов (shard1-1, shard1-2, shard1-3);
#   3) replica set шарда 2 из трех узлов (shard2-1, shard2-2, shard2-3);
#   4) регистрация шардов на роутере + шардирование somedb.helloDoc.
#
# Запускать из директории проекта: ./scripts/init-sharding.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

wait_for_mongo() {
  local service=$1 port=$2
  printf '  ожидаем %s:%s ' "$service" "$port"
  for _ in $(seq 1 60); do
    if docker compose exec -T "$service" mongosh --port "$port" --quiet \
         --eval 'db.adminCommand("ping").ok' >/dev/null 2>&1; then
      echo " готов"
      return 0
    fi
    printf '.'
    sleep 2
  done
  echo " ТАЙМАУТ"
  exit 1
}

wait_for_primary() {
  local service=$1 port=$2
  printf '  ожидаем PRIMARY в %s ' "$service"
  for _ in $(seq 1 60); do
    state=$(docker compose exec -T "$service" mongosh --port "$port" --quiet \
              --eval 'try { rs.status().myState } catch (e) { -1 }' 2>/dev/null | tr -d '\r\n ')
    if [ "$state" = "1" ]; then
      echo " готов"
      return 0
    fi
    printf '.'
    sleep 2
  done
  echo " ТАЙМАУТ"
  exit 1
}

echo "==> 0. Проверяем доступность инстансов MongoDB"
wait_for_mongo configSrv 27017
for node in shard1-1 shard1-2 shard1-3; do wait_for_mongo "$node" 27018; done
for node in shard2-1 shard2-2 shard2-3; do wait_for_mongo "$node" 27019; done

echo "==> 1. Инициализируем replica set config-сервера (config_server)"
docker compose exec -T configSrv mongosh --port 27017 --quiet <<'EOF'
try {
  rs.initiate({
    _id: "config_server",
    configsvr: true,
    members: [
      { _id: 0, host: "configSrv:27017" }
    ]
  });
} catch (e) {
  print("config_server уже инициализирован: " + e.codeName);
}
EOF
wait_for_primary configSrv 27017

echo "==> 2. Инициализируем группу репликации shard1 (3 узла)"
docker compose exec -T shard1-1 mongosh --port 27018 --quiet <<'EOF'
try {
  rs.initiate({
    _id: "shard1",
    members: [
      { _id: 0, host: "shard1-1:27018" },
      { _id: 1, host: "shard1-2:27018" },
      { _id: 2, host: "shard1-3:27018" }
    ]
  });
} catch (e) {
  print("shard1 уже инициализирован: " + e.codeName);
}
EOF

echo "==> 3. Инициализируем группу репликации shard2 (3 узла)"
docker compose exec -T shard2-1 mongosh --port 27019 --quiet <<'EOF'
try {
  rs.initiate({
    _id: "shard2",
    members: [
      { _id: 0, host: "shard2-1:27019" },
      { _id: 1, host: "shard2-2:27019" },
      { _id: 2, host: "shard2-3:27019" }
    ]
  });
} catch (e) {
  print("shard2 уже инициализирован: " + e.codeName);
}
EOF

wait_for_primary shard1-1 27018
wait_for_primary shard2-1 27019

echo "==> 4. Регистрируем шарды на роутере и включаем шардирование somedb.helloDoc"
wait_for_mongo mongos_router 27020
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
sh.addShard("shard1/shard1-1:27018,shard1-2:27018,shard1-3:27018");
sh.addShard("shard2/shard2-1:27019,shard2-2:27019,shard2-3:27019");

sh.enableSharding("somedb");
sh.shardCollection("somedb.helloDoc", { "name": "hashed" });

printjson(sh.status());
EOF

echo
echo "Готово. Шардирование и репликация настроены."
echo "Дальше наполните базу данными: ./scripts/mongo-init.sh"
