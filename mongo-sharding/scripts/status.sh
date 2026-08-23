#!/usr/bin/env bash
#
# Проверка: общее количество документов и количество документов на каждом шарде.
#
set -euo pipefail

cd "$(dirname "$0")/.."

echo "=== Всего документов (через mongos_router) ==="
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
use somedb
print("somedb.helloDoc: " + db.helloDoc.countDocuments());
EOF

echo
echo "=== shard1 ==="
docker compose exec -T shard1 mongosh --port 27018 --quiet <<'EOF'
use somedb
print("somedb.helloDoc: " + db.helloDoc.countDocuments());
EOF

echo
echo "=== shard2 ==="
docker compose exec -T shard2 mongosh --port 27019 --quiet <<'EOF'
use somedb
print("somedb.helloDoc: " + db.helloDoc.countDocuments());
EOF

echo
echo "=== Ответ приложения (http://localhost:8080/) ==="
curl --silent http://localhost:8080/ || echo "приложение недоступно"
echo
