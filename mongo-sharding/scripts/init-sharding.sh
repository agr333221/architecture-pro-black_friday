#!/usr/bin/env bash
#
# Задание 2. Инициализация шардированного кластера MongoDB.
#
#   1) replica set config-сервера;
#   2) replica set каждого шарда (по одному узлу: shard1, shard2);
#   3) регистрация шардов на роутере + шардирование somedb.helloDoc.
#
# Запускать из директории проекта: ./scripts/init-sharding.sh
#
# На медленной машине увеличьте число попыток ожидания:
#   INIT_WAIT_ATTEMPTS=180 ./scripts/init-sharding.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

ATTEMPTS=${INIT_WAIT_ATTEMPTS:-90}   # попытка раз в 2 секунды, по умолчанию до 3 минут

# Выполнить скрипт mongosh на инстансе.
# Скрипт передаем через --eval, а не построчно в stdin: иначе mongosh считает ввод
# сессией REPL и подмешивает в вывод свои приглашения вида "test>" и "| |".
mongo_eval() {
  local service=$1 port=$2 script=$3
  docker compose exec -T "$service" mongosh --port "$port" --quiet --eval "$script"
}

# Ждем, пока mongod/mongos начнет отвечать на ping.
wait_for_mongo() {
  local service=$1 port=$2
  printf '  ожидаем %s:%s ' "$service" "$port"
  for _ in $(seq 1 "$ATTEMPTS"); do
    if docker compose exec -T "$service" mongosh --port "$port" --quiet \
         --eval 'db.adminCommand("ping").ok' >/dev/null 2>&1; then
      echo " готов"
      return 0
    fi
    printf '.'
    sleep 2
  done
  echo " ТАЙМАУТ"
  docker compose ps "$service" || true
  exit 1
}

# Ждем, пока в группе репликации появится PRIMARY.
# Проверяем весь набор, а не конкретный узел: так ожидание не зависит от того,
# какой именно узел выиграл выборы.
wait_for_primary() {
  local service=$1 port=$2 rs_name=$3
  local primary
  printf '  ожидаем PRIMARY в %s ' "$rs_name"
  for _ in $(seq 1 "$ATTEMPTS"); do
    primary=$(mongo_eval "$service" "$port" '
      try {
        const p = rs.status().members.find(m => m.stateStr === "PRIMARY");
        print(p ? p.name : "");
      } catch (e) {
        print("");
      }' 2>/dev/null | tr -d '\r\n ' || true)
    if [ -n "$primary" ]; then
      echo " готов: $primary"
      return 0
    fi
    printf '.'
    sleep 2
  done
  echo " ТАЙМАУТ"
  echo "  Состояние группы репликации $rs_name:"
  mongo_eval "$service" "$port" '
    try {
      rs.status().members.forEach(m => print("    " + m.name + "  " + m.stateStr + "  health=" + m.health));
    } catch (e) {
      print("    rs.status() недоступен: " + e.message);
    }' || true
  exit 1
}

# Инициализация группы репликации. Повторный запуск безопасен.
rs_initiate() {
  local service=$1 port=$2 config=$3 rs_name=$4
  mongo_eval "$service" "$port" "
    try {
      const res = rs.initiate($config);
      print('  rs.initiate $rs_name: ok=' + res.ok);
    } catch (e) {
      if (e.codeName === 'AlreadyInitialized') {
        print('  $rs_name уже инициализирован, пропускаем');
      } else {
        print('  ОШИБКА rs.initiate $rs_name: ' + e.codeName + ' - ' + e.message);
        quit(1);
      }
    }"
}

# Предполетная проверка: все ли контейнеры стенда действительно запущены.
#
# docker compose up -d иногда возвращает управление, не запустив сервисы,
# которые ждут depends_on: condition: service_healthy - они остаются в
# состоянии "created". Если так не поднялся узел группы репликации, набор
# не соберет большинство голосов и PRIMARY не будет избран никогда:
# инициализация повиснет до таймаута. Поэтому проверяем состояние заранее.
ensure_services_running() {
  local not_running
  not_running=$(docker compose ps -a --format '{{.Service}} {{.State}}' \
                | awk '$2 != "running" { printf "%s ", $1 }')
  if [ -n "$not_running" ]; then
    echo "  не запущены: $not_running"
    echo "  поднимаем стенд повторно: docker compose up -d"
    docker compose up -d >/dev/null
    not_running=$(docker compose ps -a --format '{{.Service}} {{.State}}' \
                  | awk '$2 != "running" { printf "%s ", $1 }')
  fi
  if [ -n "$not_running" ]; then
    echo "  ОШИБКА: сервисы так и не запустились: $not_running"
    docker compose ps -a
    exit 1
  fi
  echo "  все сервисы стенда запущены"
}

echo "==> 0. Проверяем состояние контейнеров стенда"
ensure_services_running

echo "  проверяем доступность инстансов MongoDB"
wait_for_mongo configSrv 27017
wait_for_mongo shard1 27018
wait_for_mongo shard2 27019

echo "==> 1. Инициализируем replica set config-сервера (config_server)"
rs_initiate configSrv 27017 '{
  _id: "config_server",
  configsvr: true,
  members: [
    { _id: 0, host: "configSrv:27017" }
  ]
}' config_server
wait_for_primary configSrv 27017 config_server

echo "==> 2. Инициализируем replica set шардов (shard1, shard2)"
rs_initiate shard1 27018 '{
  _id: "shard1",
  members: [
    { _id: 0, host: "shard1:27018" }
  ]
}' shard1

rs_initiate shard2 27019 '{
  _id: "shard2",
  members: [
    { _id: 0, host: "shard2:27019" }
  ]
}' shard2

wait_for_primary shard1 27018 shard1
wait_for_primary shard2 27019 shard2

echo "==> 3. Регистрируем шарды на роутере и включаем шардирование somedb.helloDoc"
wait_for_mongo mongos_router 27020

# Пока mongod работает сам по себе, он заводит локальную config.system.sessions.
# addShard требует, чтобы этой коллекции на шарде не было, и удаляет ее сам -
# но на загруженной машине удаление не укладывается в таймаут, и регистрация
# падает с "can't add shard with a local copy of config.system.sessions".
# Поэтому удаляем ее заранее, своими руками.
drop_local_sessions() {
  local service=$1 port=$2
  mongo_eval "$service" "$port" '
    try { db.getSiblingDB("config").system.sessions.drop(); } catch (e) { }' \
    >/dev/null 2>&1 || true
}

drop_local_sessions shard1 27018
drop_local_sessions shard2 27019

# Регистрация шардов с повторами: addShard может не пройти с первого раза
# из-за сетевых таймаутов внутри кластера.
for attempt in 1 2 3 4 5; do
  if mongo_eval mongos_router 27020 '
      const specs = [
        "shard1/shard1:27018",
        "shard2/shard2:27019"
      ];
      const cfg = db.getSiblingDB("config");
      for (const spec of specs) {
        const name = spec.split("/")[0];
        if (cfg.shards.countDocuments({ _id: name }) === 1) { continue; }
        try {
          const res = sh.addShard(spec);
        } catch (e) {
          print("  addShard " + name + ": " + e.codeName + " - " + e.message);
        }
      }
      const added = cfg.shards.countDocuments({});
      if (added < specs.length) {
        print("  зарегистрировано шардов: " + added + " из " + specs.length);
        quit(1);
      }
      // явный выход: иначе mongosh напечатает результат последней команды
      quit(0);'; then
    break
  fi
  if [ "$attempt" = "5" ]; then
    echo "  ОШИБКА: не удалось зарегистрировать шарды за 5 попыток"
    exit 1
  fi
  echo "  повторяем регистрацию шардов (попытка $((attempt + 1)) из 5)"
  drop_local_sessions shard1 27018
  drop_local_sessions shard2 27019
  sleep 5
done

mongo_eval mongos_router 27020 '
  const cfg = db.getSiblingDB("config");

  try { sh.enableSharding("somedb"); } catch (e) { print("  enableSharding: " + e.codeName); }
  // Хэшированный шард-ключ: дает равномерное распределение документов по шардам.
  try { sh.shardCollection("somedb.helloDoc", { "name": "hashed" }); }
  catch (e) { print("  shardCollection: " + e.codeName); }

  print("  шарды в кластере:");
  cfg.shards.find().forEach(s => print("    " + s._id + "  " + s.host));
  print("  шардирование somedb.helloDoc: " +
        (cfg.collections.countDocuments({ _id: "somedb.helloDoc" }) === 1
          ? "включено" : "НЕ включено"));'

echo
echo "Готово. Шардирование настроено."
echo "Дальше наполните базу данными: ./scripts/mongo-init.sh"
