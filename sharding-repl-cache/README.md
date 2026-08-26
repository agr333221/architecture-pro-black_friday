# sharding-repl-cache - задания 2 + 3 + 4 (итоговый стенд)

Это **итоговая реализация** проектной работы. Стенд включает:

* шардирование MongoDB (задание 2) - два шарда;
* репликацию (задание 3) - каждый шард представляет собой группу репликации из трех узлов;
* кеширование (задание 4) - Redis для кеша запросов приложения к MongoDB.

## Состав стенда

| Сервис          | Тип инстанса              | Порт  | Группа репликации |
|-----------------|---------------------------|-------|-------------------|
| `pymongo_api`   | приложение (FastAPI)      | 8080  | -                 |
| `redis`         | кеш                       | 6379  | -                 |
| `mongos_router` | роутер MongoDB (`mongos`) | 27020 | -                 |
| `configSrv`     | config server             | 27017 | `config_server`   |
| `shard1-1`      | шард 1, узел 1            | 27018 | `shard1`          |
| `shard1-2`      | шард 1, узел 2            | 27018 | `shard1`          |
| `shard1-3`      | шард 1, узел 3            | 27018 | `shard1`          |
| `shard2-1`      | шард 2, узел 1            | 27019 | `shard2`          |
| `shard2-2`      | шард 2, узел 2            | 27019 | `shard2`          |
| `shard2-3`      | шард 2, узел 3            | 27019 | `shard2`          |

Наружу опубликованы только `8080` (приложение) и `27020` (роутер).
Кеширование включается переменной окружения `REDIS_URL: "redis://redis:6379"` у `pymongo_api`.

## Как запустить

Все команды выполняются из директории `sharding-repl-cache`.
На Windows используйте Git Bash или WSL.

### 1. Поднять стенд

```bash
docker compose up -d
```

### 2. Настроить репликацию и шардирование

```bash
./scripts/init-sharding.sh
```

### 3. Наполнить базу данными (1000 документов)

```bash
./scripts/mongo-init.sh
```

### 4. Проверить кластер

```bash
./scripts/status.sh
```

### 5. Проверить кеширование

```bash
./scripts/check-cache.sh
```

Скрипт очищает Redis и пять раз подряд дергает `http://localhost:8080/helloDoc/users`,
печатая время каждого запроса. Ожидаемый результат:

```
запрос 1: 1.0xx c     <- промах кеша, идем в MongoDB
запрос 2: 0.00x c     <- попадание в кеш Redis
запрос 3: 0.00x c
...
```

## Что должно быть видно в приложении

<http://localhost:8080> - JSON с информацией о MongoDB и статусом кеша:

```jsonc
{
  "mongo_topology_type": "Sharded",
  "mongo_is_mongos": true,
  "mongo_db": "somedb",
  "collections": { "helloDoc": { "documents_count": 1000 } },
  "shards": {
    "shard1": "shard1/shard1-1:27018,shard1-2:27018,shard1-3:27018",
    "shard2": "shard2/shard2-1:27019,shard2-2:27019,shard2-3:27019"
  },
  "cache_enabled": true,
  "status": "OK"
}
```

* общее количество документов - поле `collections.helloDoc.documents_count` (1000);
* количество реплик - поле `shards`, где для каждого шарда перечислены все узлы группы репликации;
* статус кеша - поле `cache_enabled: true`;
* количество документов на каждом шарде показывает `./scripts/status.sh`.

Документация API - <http://localhost:8080/docs>.

## Полезные команды

Количество документов на конкретном узле шарда:

```bash
docker compose exec -T shard1-1 mongosh --port 27018 --quiet <<EOF
db.getMongo().setReadPref("secondaryPreferred")
use somedb
db.helloDoc.countDocuments()
EOF
```

Роли узлов в группе репликации:

```bash
docker compose exec -T shard1-1 mongosh --port 27018 --quiet <<EOF
rs.status().members.forEach(m => print(m.name + " " + m.stateStr))
EOF
```

Ключи в кеше:

```bash
docker compose exec -T redis redis-cli --scan --pattern 'api:cache*'
```

Проверка отказоустойчивости - гасим PRIMARY первого шарда и смотрим,
как выбирается новый (приложение при этом продолжает работать):

```bash
docker compose stop shard1-1
sleep 20
docker compose exec -T shard1-2 mongosh --port 27018 --quiet <<EOF
rs.status().members.forEach(m => print(m.name + " " + m.stateStr))
EOF
docker compose start shard1-1
```

## Как остановить

```bash
docker compose down -v
```

## Результат запуска

Скриншоты реального прогона стенда с нуля лежат в корне репозитория,
в каталоге [`../screenshots/`](../screenshots/):

* [task04-screen01.png](../screenshots/task04-screen01.png) - `docker compose up -d`,
  `docker compose ps` и `init-sharding.sh`;
* [task04-screen02.png](../screenshots/task04-screen02.png) - `mongo-init.sh` и
  `status.sh`: 1000 документов, распределение 492 / 508 по шардам, по три реплики
  в каждой группе;
* [task04-screen03.png](../screenshots/task04-screen03.png) - `check-cache.sh`:
  первый запрос 1.03 с, последующие около 0.010 с;
* [task04-screen04.png](../screenshots/task04-screen04.png) - ответ приложения
  в браузере на `http://localhost:8080`.
