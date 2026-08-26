# mongo-sharding - задание 2 (шардирование)

Стенд разворачивает шардированный кластер MongoDB из двух шардов и приложение `pymongo-api`,
которое ходит в базу через роутер `mongos`.

## Состав стенда

| Сервис          | Тип инстанса               | Порт (внутри сети) | Replica set     |
|-----------------|----------------------------|--------------------|-----------------|
| `pymongo_api`   | приложение (FastAPI)       | 8080               | -               |
| `mongos_router` | роутер MongoDB (`mongos`)  | 27020              | -               |
| `configSrv`     | config server              | 27017              | `config_server` |
| `shard1`        | шард (`--shardsvr`)        | 27018              | `shard1`        |
| `shard2`        | шард (`--shardsvr`)        | 27019              | `shard2`        |

Наружу опубликованы только `8080` (приложение) и `27020` (роутер).
К остальным инстансам обращаемся через `docker compose exec`.

БД - `somedb`, коллекция - `helloDoc`, шард-ключ - `{ name: "hashed" }`.

## Как запустить

Все команды выполняются из директории `mongo-sharding`.
На Windows используйте Git Bash или WSL (скрипты - обычный `bash`).

### 1. Поднять стенд

```bash
docker compose up -d
```

### 2. Инициализировать шардирование

```bash
./scripts/init-sharding.sh
```

Скрипт последовательно выполняет три шага (их же можно выполнить руками, см. ниже):

1. `rs.initiate` для replica set config-сервера `config_server`;
2. `rs.initiate` для replica set шардов `shard1` и `shard2`;
3. на роутере: `sh.addShard(...)` для обоих шардов, `sh.enableSharding("somedb")`
   и `sh.shardCollection("somedb.helloDoc", { name: "hashed" })`.

### 3. Наполнить базу данными (1000 документов)

```bash
./scripts/mongo-init.sh
```

### 4. Проверить

```bash
./scripts/status.sh
```

Ожидаемый результат: всего 1000 документов, на каждом шарде - примерно половина
(точное разбиение зависит от хэша, например 492 / 508).

Приложение доступно на <http://localhost:8080>, документация API - <http://localhost:8080/docs>.

В JSON-ответе `/` будет:

```jsonc
{
  "mongo_topology_type": "Sharded",
  "mongo_is_mongos": true,
  "collections": { "helloDoc": { "documents_count": 1000 } },
  "shards": {
    "shard1": "shard1/shard1:27018",
    "shard2": "shard2/shard2:27019"
  },
  "cache_enabled": false,
  "status": "OK"
}
```

## Те же шаги вручную

Инициализация config-сервера:

```bash
docker compose exec -T configSrv mongosh --port 27017 --quiet <<EOF
rs.initiate({_id: "config_server", configsvr: true, members: [{_id: 0, host: "configSrv:27017"}]})
EOF
```

Инициализация шардов:

```bash
docker compose exec -T shard1 mongosh --port 27018 --quiet <<EOF
rs.initiate({_id: "shard1", members: [{_id: 0, host: "shard1:27018"}]})
EOF

docker compose exec -T shard2 mongosh --port 27019 --quiet <<EOF
rs.initiate({_id: "shard2", members: [{_id: 0, host: "shard2:27019"}]})
EOF
```

Регистрация шардов и включение шардирования:

```bash
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<EOF
sh.addShard("shard1/shard1:27018")
sh.addShard("shard2/shard2:27019")
sh.enableSharding("somedb")
sh.shardCollection("somedb.helloDoc", { "name": "hashed" })
EOF
```

Наполнение данными:

```bash
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<EOF
use somedb
for (var i = 0; i < 1000; i++) db.helloDoc.insertOne({age: i, name: "ly" + i})
db.helloDoc.countDocuments()
EOF
```

Проверка количества документов на конкретном шарде:

```bash
docker compose exec -T shard1 mongosh --port 27018 --quiet <<EOF
use somedb
db.helloDoc.countDocuments()
EOF
```

## Как остановить

```bash
docker compose down -v
```

`-v` удаляет тома с данными - это нужно, если вы хотите инициализировать кластер заново.

## Почему такой шард-ключ

`name` в тестовых данных - это `ly0 ... ly999`, то есть монотонно растущая строка.
При диапазонном (range) шардировании все новые документы попадали бы в один и тот же
последний чанк и, следовательно, на один шард - классический "горячий" шард на запись.
Хэшированный ключ `{ name: "hashed" }` размазывает документы по шардам равномерно,
что и требуется для этой коллекции: точечные запросы идут по `name`, диапазонных
запросов по `name` нет.
