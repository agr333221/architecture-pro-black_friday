# mongo-sharding-repl - задание 3 (шардирование + репликация)

Стенд разворачивает шардированный кластер MongoDB из **двух шардов**, где **каждый шард -
это группа репликации из трех узлов**, и приложение `pymongo-api`, работающее через `mongos`.

## Состав стенда

| Сервис          | Тип инстанса              | Порт  | Группа репликации |
|-----------------|---------------------------|-------|-------------------|
| `pymongo_api`   | приложение (FastAPI)      | 8080  | -                 |
| `mongos_router` | роутер MongoDB (`mongos`) | 27020 | -                 |
| `configSrv`     | config server             | 27017 | `config_server`   |
| `shard1-1`      | шард 1, узел 1            | 27018 | `shard1`          |
| `shard1-2`      | шард 1, узел 2            | 27018 | `shard1`          |
| `shard1-3`      | шард 1, узел 3            | 27018 | `shard1`          |
| `shard2-1`      | шард 2, узел 1            | 27019 | `shard2`          |
| `shard2-2`      | шард 2, узел 2            | 27019 | `shard2`          |
| `shard2-3`      | шард 2, узел 3            | 27019 | `shard2`          |

Внутри группы репликации один узел становится **PRIMARY** (принимает запись),
остальные два - **SECONDARY** и асинхронно применяют oplog primary-узла.
Кворум из трех узлов позволяет автоматически выбрать нового PRIMARY при отказе текущего.

Наружу опубликованы только `8080` (приложение) и `27020` (роутер).

## Как запустить

Все команды выполняются из директории `mongo-sharding-repl`.
На Windows используйте Git Bash или WSL.

### 1. Поднять стенд

```bash
docker compose up -d
```

Стенд поднимает 8 инстансов MongoDB, первый старт может занять 1-2 минуты.

### 2. Настроить репликацию и шардирование

```bash
./scripts/init-sharding.sh
```

Скрипт выполняет:

1. `rs.initiate` для config-сервера (`config_server`);
2. `rs.initiate` для группы репликации `shard1` с тремя членами;
3. `rs.initiate` для группы репликации `shard2` с тремя членами;
4. на роутере - `sh.addShard(...)` с полным списком узлов каждой группы репликации,
   `sh.enableSharding("somedb")`, `sh.shardCollection("somedb.helloDoc", { name: "hashed" })`.

### 3. Наполнить базу данными (1000 документов)

```bash
./scripts/mongo-init.sh
```

### 4. Проверить

```bash
./scripts/status.sh
```

Ожидаемый результат:

* всего 1000 документов;
* примерно по половине на каждом шарде;
* на всех трех узлах одного шарда **одинаковое** количество документов - это и есть
  подтверждение того, что репликация работает;
* у каждого узла указана роль `PRIMARY` / `SECONDARY`.

Приложение: <http://localhost:8080>. В ответе `/` количество реплик видно в поле `shards` -
для каждого шарда перечислены все узлы его группы репликации:

```jsonc
{
  "mongo_topology_type": "Sharded",
  "mongo_is_mongos": true,
  "collections": { "helloDoc": { "documents_count": 1000 } },
  "shards": {
    "shard1": "shard1/shard1-1:27018,shard1-2:27018,shard1-3:27018",
    "shard2": "shard2/shard2-1:27019,shard2-2:27019,shard2-3:27019"
  },
  "cache_enabled": false,
  "status": "OK"
}
```

## Те же шаги вручную

Config server:

```bash
docker compose exec -T configSrv mongosh --port 27017 --quiet <<EOF
rs.initiate({_id: "config_server", configsvr: true, members: [{_id: 0, host: "configSrv:27017"}]})
EOF
```

Группа репликации первого шарда:

```bash
docker compose exec -T shard1-1 mongosh --port 27018 --quiet <<EOF
rs.initiate({
  _id: "shard1",
  members: [
    {_id: 0, host: "shard1-1:27018"},
    {_id: 1, host: "shard1-2:27018"},
    {_id: 2, host: "shard1-3:27018"}
  ]
})
EOF
```

Группа репликации второго шарда:

```bash
docker compose exec -T shard2-1 mongosh --port 27019 --quiet <<EOF
rs.initiate({
  _id: "shard2",
  members: [
    {_id: 0, host: "shard2-1:27019"},
    {_id: 1, host: "shard2-2:27019"},
    {_id: 2, host: "shard2-3:27019"}
  ]
})
EOF
```

Регистрация шардов и включение шардирования:

```bash
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<EOF
sh.addShard("shard1/shard1-1:27018,shard1-2:27018,shard1-3:27018")
sh.addShard("shard2/shard2-1:27019,shard2-2:27019,shard2-3:27019")
sh.enableSharding("somedb")
sh.shardCollection("somedb.helloDoc", { "name": "hashed" })
EOF
```

Проверка состояния группы репликации:

```bash
docker compose exec -T shard1-1 mongosh --port 27018 --quiet <<EOF
rs.status().members.forEach(m => print(m.name + " " + m.stateStr))
EOF
```

Чтение количества документов на SECONDARY-узле (по умолчанию читать с secondary нельзя,
поэтому сначала меняем read preference):

```bash
docker compose exec -T shard1-2 mongosh --port 27018 --quiet <<EOF
db.getMongo().setReadPref("secondaryPreferred")
use somedb
db.helloDoc.countDocuments()
EOF
```

## Как остановить

```bash
docker compose down -v
```
