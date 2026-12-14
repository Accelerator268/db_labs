-- 3. Ежемесячная статистика снятий по отделениям, обслуживающим счета.
-- Для регулярных отчётов руководства выгодно один раз сгруппировать журнал
-- операций и затем читать готовые итоги. Разные валюты учитываем отдельно.
-- Границы месяца определяем по московскому времени независимо от настроек сеанса.
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_monthly_withdrawals AS
SELECT DATE_TRUNC('month', t.created_at AT TIME ZONE 'Europe/Moscow')::date AS month_start,
       a.branch_id, a.currency_code,
       COUNT(*) AS withdrawal_count, SUM(t.amount) AS total_amount
FROM transactions t
JOIN accounts a ON a.account_id = t.from_account_id
WHERE t.transaction_type = 'withdrawal'
GROUP BY 1, 2, 3
WITH NO DATA;

-- При повторном запуске также получаем свежие данные.
REFRESH MATERIALIZED VIEW mv_monthly_withdrawals;

SELECT m.month_start, b.name, m.currency_code, m.withdrawal_count, m.total_amount
FROM mv_monthly_withdrawals m
JOIN branches b ON b.branch_id = m.branch_id
ORDER BY m.month_start, m.branch_id, m.currency_code;
