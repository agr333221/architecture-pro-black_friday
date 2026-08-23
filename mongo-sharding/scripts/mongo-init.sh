#!/usr/bin/env bash
#
# Наполнение шардированной коллекции somedb.helloDoc тестовыми данными (1000 документов).
# Запись идет через роутер mongos, он сам раскладывает документы по шардам.
#
set -euo pipefail

cd "$(dirname "$0")/.."

docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
use somedb

if (db.helloDoc.countDocuments() === 0) {
  const bulk = [];
  for (let i = 0; i < 1000; i++) {
    bulk.push({ age: i, name: "ly" + i });
  }
  db.helloDoc.insertMany(bulk);
}

print("Всего документов в somedb.helloDoc: " + db.helloDoc.countDocuments());
EOF

echo
echo "Готово. Проверить распределение по шардам: ./scripts/status.sh"
