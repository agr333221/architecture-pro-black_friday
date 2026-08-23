#!/usr/bin/env bash
#
# Задание 2. Инициализация шардированного кластера MongoDB.
#
#   1) поднимаем replica set config-сервера;
#   2) поднимаем replica set'ы шардов;
#   3) регистрируем шарды на роутере, включаем шардирование БД somedb
#      и шардируем коллекцию helloDoc по хэшу поля name.
#
# Запускать из директории проекта: ./scripts/init-sharding.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

# Ждем, пока mongod/mongos начнет отвечать на ping.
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

# Ждем, пока в replica set будет избран PRIMARY (myState == 1).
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
wait_for_mongo shard1 27018
wait_for_mongo shard2 27019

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

echo "==> 2. Инициализируем replica set шардов (shard1, shard2)"
docker compose exec -T shard1 mongosh --port 27018 --quiet <<'EOF'
try {
  rs.initiate({
    _id: "shard1",
    members: [
      { _id: 0, host: "shard1:27018" }
    ]
  });
} catch (e) {
  print("shard1 уже инициализирован: " + e.codeName);
}
EOF

docker compose exec -T shard2 mongosh --port 27019 --quiet <<'EOF'
try {
  rs.initiate({
    _id: "shard2",
    members: [
      { _id: 0, host: "shard2:27019" }
    ]
  });
} catch (e) {
  print("shard2 уже инициализирован: " + e.codeName);
}
EOF

wait_for_primary shard1 27018
wait_for_primary shard2 27019

echo "==> 3. Регистрируем шарды на роутере и включаем шардирование somedb.helloDoc"
wait_for_mongo mongos_router 27020
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
sh.addShard("shard1/shard1:27018");
sh.addShard("shard2/shard2:27019");

sh.enableSharding("somedb");
// Хэшированный шард-ключ: дает равномерное распределение документов по шардам.
sh.shardCollection("somedb.helloDoc", { "name": "hashed" });

printjson(sh.status());
EOF

echo
echo "Готово. Шардирование настроено."
echo "Дальше наполните базу данными: ./scripts/mongo-init.sh"
