#!/usr/bin/env bash
#
# Наполнение шардированной коллекции somedb.helloDoc тестовыми данными (1000 документов).
# Запись идет через роутер mongos на PRIMARY соответствующего шарда,
# дальше MongoDB сама реплицирует данные на SECONDARY-узлы.
#
# Скрипт идемпотентный: догоняет коллекцию до ровно 1000 документов.
# Это важно, если предыдущий запуск оборвали посреди вставки - проверки вида
# "если коллекция пуста" в таком случае молча оставили бы неполный набор.
#
set -euo pipefail

cd "$(dirname "$0")/.."

# Скрипт передаем через --eval, а не в stdin: иначе mongosh считает ввод сессией
# REPL и подмешивает в вывод свои приглашения и результат вставки на 1000 строк.
docker compose exec -T mongos_router mongosh --port 27020 --quiet --eval '
  const db2 = db.getSiblingDB("somedb");
  const before = db2.helloDoc.countDocuments();

  if (before < 1000) {
    // upsert по полю name: name входит в шард-ключ, поэтому операция targeted,
    // а повторный запуск не создает дубликатов
    const ops = [];
    for (let i = 0; i < 1000; i++) {
      ops.push({
        updateOne: {
          filter: { name: "ly" + i },
          update: { $setOnInsert: { age: i, name: "ly" + i } },
          upsert: true
        }
      });
    }
    const res = db2.helloDoc.bulkWrite(ops, { ordered: false });
    print("Добавлено документов: " + res.upsertedCount);
  } else {
    print("Коллекция уже наполнена, вставка пропущена.");
  }

  print("Всего документов в somedb.helloDoc: " + db2.helloDoc.countDocuments());'

echo
echo "Готово. Проверить распределение и реплики: ./scripts/status.sh"
