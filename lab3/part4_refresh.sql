-- 4. Руководители смотрят динамику снятий каждое утро перед началом работы.
-- Допустимая давность данных на момент просмотра — до 24 часов.
-- Обновлять ежедневно в 06:00 по Москве после ночной загрузки операций.
-- При поздней загрузке или исправлении истории повторить обновление до отчёта.
-- Вне часов чтения достаточно обычного REFRESH. Для проверки остатка
-- при выдаче наличных нужна актуальная таблица accounts.
REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

-- Демонстрация: исправим сумму снятия со счёта 12 за июнь на 500 рублей.
BEGIN;

-- До изменения: 5 000 RUB.
SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

UPDATE transactions SET amount = amount + 500
WHERE from_account_id = 12 AND transaction_type = 'withdrawal'
  AND created_at = TIMESTAMPTZ '2025-06-10 10:00:00+03'
RETURNING transaction_id, amount;

-- В журнале уже 5 500 RUB, в сохранённом отчёте ещё 5 000 RUB.
SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

-- После обновления: 5 500 RUB.
SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';

-- Отменяются и исправление операции, и пересчёт отчёта.
ROLLBACK;

SELECT * FROM mv_monthly_withdrawals
WHERE month_start = DATE '2025-06-01' AND branch_id = 2 AND currency_code = 'RUB';
