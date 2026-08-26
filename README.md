# Проектная работа 4 спринта - "Мобильный мир"

Подготовка инфраструктуры онлайн-магазина к "черной пятнице": шардирование MongoDB,
репликация, кеширование в Redis, горизонтальное масштабирование приложения и CDN,
а также проектирование схем данных, работа с "горячими" шардами, политика чтения
с реплик и план миграции части данных в Cassandra.

## Состав репозитория

| Путь | Задание | Что внутри |
|---|---|---|
| [`task6-scheme5.drawio`](task6-scheme5.drawio) | **1, 5, 6** | **итоговая схема** архитектуры |
| `task1-scheme1..3`, `task5-scheme4` | 1, 5 | промежуточные схемы, по файлу на этап |
| [`mongo-sharding/`](mongo-sharding/) | 2 | шардирование MongoDB: 2 шарда, config server, `mongos` |
| [`mongo-sharding-repl/`](mongo-sharding-repl/) | 3 | то же + репликация: каждый шард - группа из 3 узлов |
| [`sharding-repl-cache/`](sharding-repl-cache/) | **2 + 3 + 4** | **итоговый стенд**: шардирование + репликация + Redis |
| [`docs/architecture-document.md`](docs/architecture-document.md) | 7-10 | архитектурный документ: схемы коллекций и шард-ключи, "горячие" шарды, консистентность, Cassandra |

Для проверки заданий 2-4 используется директория **`sharding-repl-cache`** - она включает
в себя решения всех трех заданий.

## Схемы (задания 1, 5, 6)

Схемы лежат по одному файлу на этап. Каждый открывается в
[app.diagrams.net](https://app.diagrams.net) или в desktop-версии draw.io.
В имени первая цифра - номер задания, вторая - номер схемы по нумерации из задания 1.

| Файл | Задание | Содержание |
|---|---|---|
| [`task1-scheme1.drawio`](task1-scheme1.drawio) | 1 | шардирование: приложение, `configSrv`, `mongos_router`, `shard1`, `shard2` |
| [`task1-scheme2.drawio`](task1-scheme2.drawio) | 1 | + репликация: каждый шард - группа репликации из трех узлов |
| [`task1-scheme3.drawio`](task1-scheme3.drawio) | 1 | + кеширование: добавлен `redis` для запросов приложения к MongoDB |
| [`task5-scheme4.drawio`](task5-scheme4.drawio) | 5 | + горизонтальное масштабирование: несколько инстансов `pymongo-api`, API Gateway, кластер Consul |
| **[`task6-scheme5.drawio`](task6-scheme5.drawio)** | **6** | **итоговая схема**: + CDN в нескольких регионах и источник статики |

Каждая следующая схема - доработка предыдущей, поэтому **`task6-scheme5.drawio`
содержит все изменения проектной работы** и является итоговой.

## Быстрый старт итогового стенда

Требуется Docker с Docker Compose v2, минимум 2 CPU и 4 ГБ ОЗУ.
На Windows команды выполняются в Git Bash или WSL (скрипты - обычный `bash`).

Все команды - из директории `sharding-repl-cache`:

```bash
cd sharding-repl-cache
```

### 1. Поднять стенд

```bash
docker compose up -d
```

### 2. Настроить репликацию и шардирование

```bash
./scripts/init-sharding.sh
```

Скрипт проверяет, что все контейнеры стенда запущены, инициализирует replica set
config-сервера, обе группы репликации (`shard1`, `shard2`), регистрирует шарды
в кластере через `mongos` и включает шардирование БД `somedb` и коллекции `helloDoc`.
Повторный запуск безопасен. На медленной машине можно увеличить время ожидания:
`INIT_WAIT_ATTEMPTS=180 ./scripts/init-sharding.sh`.

![Запуск стенда и инициализация шардирования](screenshots/task04-screen01.png)

### 3. Наполнить базу данными

```bash
./scripts/mongo-init.sh
```

Записывает 1000 документов в `somedb.helloDoc`. Скрипт идемпотентный: он догоняет
коллекцию до ровно 1000 документов, поэтому безопасен и после прерванного запуска.

### 4. Проверить кластер

```bash
./scripts/status.sh
```

Выводит роли узлов в каждой группе репликации, список шардов и количество
документов на каждом из них. Перед подсчетом дожидается, пока SECONDARY
догонят PRIMARY, иначе счетчики на репликах отличались бы из-за лага репликации.

![Наполнение базы и состояние кластера](screenshots/task04-screen02.png)

На скриншоте видно требуемое ревьюером: всего 1000 документов, распределение
по шардам (492 и 508) и по три реплики в каждой группе.

### 5. Проверить кеширование

```bash
./scripts/check-cache.sh
```

Очищает Redis и пять раз подряд вызывает `http://localhost:8080/helloDoc/users`,
печатая время каждого запроса. Первый запрос - промах кеша, последующие
отрабатывают за единицы миллисекунд.

![Проверка кеширования](screenshots/task04-screen03.png)

Первый запрос 1.03 с, последующие около 0.010 с - требование "меньше 100 мс"
выполняется с запасом.

### 6. Открыть приложение

* <http://localhost:8080> - JSON с информацией о MongoDB и статусом кеша;
* <http://localhost:8080/docs> - документация API.

Ожидаемый ответ на корневом эндпоинте:

```jsonc
{
  "mongo_topology_type": "Sharded",
  "mongo_replicaset_name": null,
  "mongo_db": "somedb",
  "read_preference": "Primary()",
  "mongo_nodes": [["mongos_router", 27020]],
  "mongo_primary_host": null,
  "mongo_secondary_hosts": [],
  "mongo_address": ["mongos_router", 27020],
  "mongo_is_primary": true,
  "mongo_is_mongos": true,
  "collections": { "helloDoc": { "documents_count": 1000 } },
  "shards": {
    "shard1": "shard1/shard1-1:27018,shard1-2:27018,shard1-3:27018",
    "shard2": "shard2/shard2-1:27019,shard2-2:27019,shard2-3:27019"
  },
  "cache_enabled": true,
  "status": "OK"
}
```

Здесь видно: общее количество документов (`collections.helloDoc.documents_count`),
состав каждой группы репликации (`shards`) и включенный кеш (`cache_enabled`).
Количество документов по шардам показывает `./scripts/status.sh`.

![Приложение в браузере](screenshots/task04-screen04.png)

### 7. Остановить стенд

```bash
docker compose down -v
```

## Итоговая топология стенда `sharding-repl-cache`

| Сервис | Тип инстанса | Порт | Группа репликации |
|---|---|---|---|
| `pymongo_api` | приложение, образ `kazhem/pymongo_api:1.0.0` | 8080 | - |
| `redis` | кеш (`redis:7.2`) | 6379 | - |
| `mongos_router` | роутер MongoDB (`mongos`) | 27020 | - |
| `configSrv` | config server | 27017 | `config_server` |
| `shard1-1` | шард 1, узел 1 | 27018 | `shard1` |
| `shard1-2` | шард 1, узел 2 | 27018 | `shard1` |
| `shard1-3` | шард 1, узел 3 | 27018 | `shard1` |
| `shard2-1` | шард 2, узел 1 | 27019 | `shard2` |
| `shard2-2` | шард 2, узел 2 | 27019 | `shard2` |
| `shard2-3` | шард 2, узел 3 | 27019 | `shard2` |

Наружу опубликованы только порты `8080` (приложение) и `27020` (роутер).
Кеширование включается переменной окружения `REDIS_URL: "redis://redis:6379"`
у сервиса `pymongo_api`.

## Результаты запуска

Все три стенда прогнаны с нуля: `docker compose down -v` -> `up -d` -> скрипты
инициализации. Скриншоты сделаны на этих прогонах, файлы лежат в
[`screenshots/`](screenshots/).

| Задание | Стенд | Что на скриншоте | Файл |
|---|---|---|---|
| 2 | `mongo-sharding` | запуск и инициализация шардирования | [task02-screen01.png](screenshots/task02-screen01.png) |
| 2 | `mongo-sharding` | 1000 документов, распределение 492 / 508 по шардам | [task02-screen02.png](screenshots/task02-screen02.png) |
| 3 | `mongo-sharding-repl` | инициализация двух групп репликации по три узла | [task03-screen01.png](screenshots/task03-screen01.png) |
| 3 | `mongo-sharding-repl` | документы по шардам и роли PRIMARY / SECONDARY на всех репликах | [task03-screen02.png](screenshots/task03-screen02.png) |
| 4 | `sharding-repl-cache` | запуск стенда, `docker compose ps`, инициализация | [task04-screen01.png](screenshots/task04-screen01.png) |
| 4 | `sharding-repl-cache` | документы, реплики, Redis, ответ приложения | [task04-screen02.png](screenshots/task04-screen02.png) |
| 4 | `sharding-repl-cache` | замер кеша: 1.03 с -> 0.010 с | [task04-screen03.png](screenshots/task04-screen03.png) |
| 4 | `sharding-repl-cache` | приложение в браузере на `localhost:8080` | [task04-screen04.png](screenshots/task04-screen04.png) |

## Промежуточные стенды

Каталоги `mongo-sharding` и `mongo-sharding-repl` сохранены как этапы решения
и запускаются точно так же (`docker compose up -d` -> `./scripts/init-sharding.sh`
-> `./scripts/mongo-init.sh` -> `./scripts/status.sh`). У каждого свой `README.md`
и свое имя проекта Compose, поэтому стенды не конфликтуют между собой.
Одновременно запускать их не стоит: все три публикуют порты `8080` и `27020`.

**Задание 2, `mongo-sharding`** - два шарда по одному узлу:

![mongo-sharding: инициализация](screenshots/task02-screen01.png)

![mongo-sharding: документы по шардам](screenshots/task02-screen02.png)

**Задание 3, `mongo-sharding-repl`** - те же два шарда, но каждый из трех узлов:

![mongo-sharding-repl: инициализация](screenshots/task03-screen01.png)

![mongo-sharding-repl: документы и роли реплик](screenshots/task03-screen02.png)

## Архитектурный документ (задания 7-10)

[`docs/architecture-document.md`](docs/architecture-document.md) содержит:

* **Задание 7** - схемы коллекций `orders`, `products`, `carts` с типами полей,
  разбор кандидатов в шард-ключи, выбранные стратегии и команды `sh.shardCollection`;
* **Задание 8** - метрики перекоса данных и перекоса нагрузки, формальный критерий
  "горячего" шарда и четыре уровня устранения дисбаланса
  (от кеша до `reshardCollection` и zone sharding);
* **Задание 9** - таблицы операций чтения по трем коллекциям с указанием
  primary/secondary, допустимой задержки репликации и обоснованием;
* **Задание 10** - что переносить в Cassandra и что оставить в MongoDB,
  модель данных с partition и clustering key, защита от "горячих" партиций,
  выбор стратегий Hinted Handoff / Read Repair / Anti-Entropy Repair.
