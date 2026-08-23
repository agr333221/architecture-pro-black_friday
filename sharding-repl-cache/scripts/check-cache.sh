#!/usr/bin/env bash
#
# Проверка кеширования (задание 4).
#
# Эндпоинт /<collection_name>/users закеширован в приложении на 60 секунд.
# Первый вызов идет в MongoDB (в самом обработчике есть искусственная задержка 1 с),
# второй и последующие - забираются из Redis и должны выполняться быстрее 100 мс.
#
set -euo pipefail

cd "$(dirname "$0")/.."

URL="http://localhost:8080/helloDoc/users"

echo "=== Статус кеша в приложении ==="
curl --silent http://localhost:8080/ | grep -o '"cache_enabled":[^,]*' || true
echo

echo "=== Сбрасываем кеш, чтобы замер был честным ==="
docker compose exec -T redis redis-cli FLUSHALL

echo
echo "=== Замер времени ответа $URL ==="
for i in 1 2 3 4 5; do
  t=$(curl --silent --output /dev/null --write-out '%{time_total}' "$URL")
  printf 'запрос %d: %s c\n' "$i" "$t"
done

echo
echo "=== Ключи в Redis ==="
docker compose exec -T redis redis-cli --scan --pattern 'api:cache*'

echo
echo "Ожидаемый результат: первый запрос ~1 с (промах кеша),"
echo "второй и последующие - менее 0.100 с (попадание в кеш)."
